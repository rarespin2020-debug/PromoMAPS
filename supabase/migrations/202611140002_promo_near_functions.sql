-- Conformance functions: promotions_near (adaptive radius, snapping, ranking,
-- keyset pagination, demand areas), best_price_near, report auto-hide,
-- guarded review RPCs, 200-row ingestion upsert, kill-switch-aware bbox.
-- Adaptive-radius search: snaps the center to a 500 m grid (the raw position
-- is never stored), widens through the configured radius ladder until enough
-- results exist, ranks by distance, discount, time left, watchword match and
-- chain reliability with a per-chain diversity cap, and records uncovered
-- areas in demand_areas so the scheduler - not user requests - decide next.
create or replace function public.promotions_near(
  p_center_lat double precision,
  p_center_lng double precision,
  p_radius_m double precision default 1000,
  p_filters jsonb default '{}'::jsonb,
  p_cursor text default null
)
returns table (
  id uuid,
  chain_id uuid,
  chain_name text,
  store_id uuid,
  store_name text,
  store_address text,
  latitude double precision,
  longitude double precision,
  title text,
  product_name text,
  promo_price numeric,
  regular_price numeric,
  currency text,
  discount_pct numeric,
  valid_from date,
  valid_to date,
  source_type text,
  source_url text,
  last_verified_at timestamptz,
  image_url text,
  channel text,
  scope text,
  check_store_availability boolean,
  distance_m double precision,
  score double precision,
  coverage boolean,
  radius_used_m double precision,
  widened boolean,
  total_in_range integer,
  next_cursor text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_max_radius double precision;
  v_min_results integer;
  v_ladder double precision[];
  v_lat double precision;
  v_lng double precision;
  v_lat_step double precision;
  v_lng_step double precision;
  v_center extensions.geography;
  v_bbox extensions.geometry;
  v_min_lng double precision;
  v_min_lat double precision;
  v_max_lng double precision;
  v_max_lat double precision;
  v_cursor_score double precision;
  v_cursor_id uuid;
  v_page_size integer;
  v_channels text[];
  v_categories text[];
  v_chain_id text;
  v_query text;
  v_watchwords text[];
  v_min_discount double precision;
  v_ending_48h boolean;
  v_counted integer;
  v_diversity_cap integer;
begin
  set local statement_timeout = '2s';

  select value::text::double precision into v_max_radius
  from public.app_config where key = 'max_search_radius_m' limit 1;
  if v_max_radius is null then v_max_radius := 50000; end if;
  select value::text::integer into v_min_results
  from public.app_config where key = 'min_results_for_widen' limit 1;
  if v_min_results is null then v_min_results := 20; end if;
  select array_agg(x::double precision order by x::double precision) into v_ladder
  from jsonb_array_elements_text(
    coalesce(
      (select value from public.app_config where key = 'radius_ladder_m' limit 1),
      '[]'::jsonb
    )
  ) as x;
  if v_ladder is null then
    v_ladder := array[1000.0, 3000.0, 10000.0, 25000.0, 50000.0];
  end if;

  v_lat_step := 0.0045;
  v_lng_step := greatest(0.001, v_lat_step / greatest(0.1, cos(radians(p_center_lat))));
  v_lat := round(p_center_lat / v_lat_step) * v_lat_step;
  v_lng := round(p_center_lng / v_lng_step) * v_lng_step;
  v_center := extensions.st_setsrid(
    extensions.st_makepoint(v_lng, v_lat), 4326
  )::extensions.geography;

  if exists (
    select 1 from public.active_promotions_state where dirty_at is not null
  ) then
    perform public.refresh_active_promotions();
    update public.active_promotions_state set dirty_at = null;
  end if;

  v_channels := coalesce(
    (select array_agg(x)
     from jsonb_array_elements_text(
       coalesce(p_filters->'channels', '[]'::jsonb)
     ) as x
    ),
    array['in_store', 'both']
  );
  v_categories := (
    select array_agg(x)
    from jsonb_array_elements_text(
      coalesce(p_filters->'categories', '[]'::jsonb)
    ) as x
  );
  v_chain_id := nullif(p_filters->>'chain_id', '');
  v_query := nullif(trim(p_filters->>'query'), '');
  v_watchwords := (
    select array_agg(x)
    from jsonb_array_elements_text(
      coalesce(p_filters->'watchwords', '[]'::jsonb)
    ) as x
  );
  v_min_discount := coalesce(
    nullif(p_filters->>'min_discount_pct', '')::double precision, 0
  );
  v_ending_48h := coalesce((p_filters->>'ending_within_48h')::boolean, false);

  if p_filters ? 'min_lng' and p_filters ? 'min_lat'
     and p_filters ? 'max_lng' and p_filters ? 'max_lat' then
    v_min_lng := (p_filters->>'min_lng')::double precision;
    v_min_lat := (p_filters->>'min_lat')::double precision;
    v_max_lng := (p_filters->>'max_lng')::double precision;
    v_max_lat := (p_filters->>'max_lat')::double precision;
    if v_min_lng < v_max_lng and v_min_lat < v_max_lat then
      v_bbox := extensions.st_makeenvelope(v_min_lng, v_min_lat, v_max_lng, v_max_lat, 4326);
    end if;
  end if;

  radius_used_m := least(greatest(coalesce(p_radius_m, 1000), 0), v_max_radius);
  widened := false;
  loop
    select count(*) into v_counted
    from (
      (
        select 1
        from public.active_promotions ap
        where ap.location is not null
          and ap.channel = any(v_channels)
          and (v_categories is null or ap.category = any(v_categories))
          and (v_chain_id is null or ap.chain_id::text = v_chain_id)
          and coalesce(ap.discount_pct, 0) >= v_min_discount
          and (
            not v_ending_48h
            or (ap.valid_to >= current_date and ap.valid_to <= current_date + 2)
          )
          and (
            v_query is null
            or concat_ws(' ', ap.title, ap.product_name, ap.brand, ap.chain_name)
              ilike '%' || v_query || '%'
          )
          and (ap.valid_from is null or ap.valid_from <= current_date)
          and extensions.st_dwithin(ap.location, v_center, radius_used_m)
        limit v_min_results
      )
      union all
      (
        select 1
        from public.active_promotions ap
        where ap.location is null
          and ap.channel = any(v_channels)
          and ap.scope in ('chain_wide', 'region')
          and (v_categories is null or ap.category = any(v_categories))
          and (v_chain_id is null or ap.chain_id::text = v_chain_id)
          and coalesce(ap.discount_pct, 0) >= v_min_discount
          and (
            not v_ending_48h
            or (ap.valid_to >= current_date and ap.valid_to <= current_date + 2)
          )
          and (
            v_query is null
            or concat_ws(' ', ap.title, ap.product_name, ap.brand, ap.chain_name)
              ilike '%' || v_query || '%'
          )
          and (ap.valid_from is null or ap.valid_from <= current_date)
          and exists (
            select 1 from public.stores s
            where s.chain_id = ap.chain_id
              and (ap.scope = 'chain_wide' or s.id = any(ap.scope_store_ids))
              and extensions.st_dwithin(s.location, v_center, radius_used_m)
          )
        limit v_min_results
      )
      limit v_min_results
    ) counted_sub;
    total_in_range := v_counted;
    exit when v_counted >= v_min_results or radius_used_m >= v_max_radius;
    select min(step_m) into radius_used_m
    from unnest(v_ladder) as step_m
    where step_m > radius_used_m;
    if radius_used_m is null then
      radius_used_m := v_max_radius;
    else
      widened := true;
    end if;
  end loop;

  coverage := total_in_range > 0 or exists (
    select 1
    from public.stores s
    join public.chains c on c.id = s.chain_id and c.enabled
    where s.location is not null
      and extensions.st_dwithin(s.location, v_center, v_max_radius)
  ) or exists (
    select 1
    from public.active_promotions ap
    where ap.location is not null
      and extensions.st_dwithin(ap.location, v_center, v_max_radius)
  );
  if not coverage then
    insert into public.demand_areas (cell_id, latitude, longitude)
    values (
      floor(v_lng / 0.02)::text || ':' || floor(v_lat / 0.02)::text,
      v_lat,
      v_lng
    )
    on conflict (cell_id) do update
      set hits = public.demand_areas.hits + 1,
          last_seen = now();
    total_in_range := 0;
    next_cursor := null;
    return query
      select
        null::uuid, null::uuid, null::text, null::uuid, null::text, null::text,
        null::double precision, null::double precision, null::text, null::text,
        null::numeric, null::numeric, null::text, null::numeric,
        null::date, null::date, null::text, null::text, null::timestamptz,
        null::text, null::text, null::text, false,
        null::double precision, null::double precision,
        false as coverage,
        radius_used_m,
        widened,
        0 as total_in_range,
        null::text as next_cursor;
    return;
  end if;

  v_page_size := coalesce((p_filters->>'page_size')::integer, 20);
  v_page_size := least(greatest(v_page_size, 1), 50);

  if p_cursor is not null then
    v_cursor_score := split_part(p_cursor, '|', 1)::double precision;
    v_cursor_id := split_part(p_cursor, '|', 2)::uuid;
  end if;

  -- One chain must not fill the first page; later pages relax the cap so
  -- keyset pagination stays consistent across pages.
  v_diversity_cap := case when p_cursor is null then 4 else 1000 end;

  return query
    with direct_instances as (
      select
        ap.id,
        ap.chain_id,
        ap.chain_name,
        ap.store_id,
        ap.store_name,
        ap.store_address,
        ap.location,
        ap.title,
        ap.product_name,
        ap.promo_price,
        ap.regular_price,
        ap.currency,
        ap.discount_pct,
        ap.valid_from,
        ap.valid_to,
        ap.source_type,
        ap.source_url,
        ap.last_verified_at,
        ap.image_url,
        ap.channel,
        ap.scope,
        coalesce(ap.chain_reliability, 1.0) as chain_reliability,
        extensions.st_distance(ap.location, v_center) as distance_m
      from public.active_promotions ap
      where ap.location is not null
        and ap.channel = any(v_channels)
        and (v_categories is null or ap.category = any(v_categories))
        and (v_chain_id is null or ap.chain_id::text = v_chain_id)
        and coalesce(ap.discount_pct, 0) >= v_min_discount
        and (
          not v_ending_48h
          or (ap.valid_to >= current_date and ap.valid_to <= current_date + 2)
        )
        and (
          v_query is null
          or concat_ws(' ', ap.title, ap.product_name, ap.brand, ap.chain_name)
            ilike '%' || v_query || '%'
        )
        and (ap.valid_from is null or ap.valid_from <= current_date)
        and (
          v_bbox is null
          or widened
          or extensions.st_intersects(ap.location::extensions.geometry, v_bbox)
        )
        and extensions.st_dwithin(ap.location, v_center, radius_used_m)
      order by ap.location operator(extensions.<->) v_center
      limit 300
    ),
    expanded_instances as (
      select
        ap.id,
        ap.chain_id,
        ap.chain_name,
        si.id as store_id,
        si.name as store_name,
        si.address as store_address,
        si.location as location,
        ap.title,
        ap.product_name,
        ap.promo_price,
        ap.regular_price,
        ap.currency,
        ap.discount_pct,
        ap.valid_from,
        ap.valid_to,
        ap.source_type,
        ap.source_url,
        ap.last_verified_at,
        ap.image_url,
        ap.channel,
        ap.scope,
        coalesce(ap.chain_reliability, 1.0) as chain_reliability,
        extensions.st_distance(si.location, v_center) as distance_m
      from public.active_promotions ap
      join lateral (
        select s.id, s.name, s.address, s.location
        from public.stores s
        where s.chain_id = ap.chain_id
          and (
            ap.scope = 'chain_wide'
            or (ap.scope = 'region' and s.id = any(ap.scope_store_ids))
          )
          and extensions.st_dwithin(s.location, v_center, radius_used_m)
        order by s.location operator(extensions.<->) v_center
        limit 3
      ) si on true
      where ap.location is null
        and ap.scope in ('chain_wide', 'region')
        and ap.channel = any(v_channels)
        and (v_categories is null or ap.category = any(v_categories))
        and (v_chain_id is null or ap.chain_id::text = v_chain_id)
        and coalesce(ap.discount_pct, 0) >= v_min_discount
        and (
          not v_ending_48h
          or (ap.valid_to >= current_date and ap.valid_to <= current_date + 2)
        )
        and (
          v_query is null
          or concat_ws(' ', ap.title, ap.product_name, ap.brand, ap.chain_name)
            ilike '%' || v_query || '%'
        )
        and (ap.valid_from is null or ap.valid_from <= current_date)
        and (
          v_bbox is null
          or widened
          or extensions.st_intersects(si.location::extensions.geometry, v_bbox)
        )
      limit 100
    ),
    instances as (
      select * from direct_instances
      union all
      select * from expanded_instances
    ),
    scored as (
      select
        instances.*,
        (
          0.35 * (1.0 - least(1.0, instances.distance_m / greatest(radius_used_m, 1.0)))
          + 0.25 * coalesce(instances.discount_pct, 0) / 100.0
          + 0.15 * case
            when instances.valid_to is null then 0.5
            else greatest(
              0.0,
              least(
                1.0,
                1.0 - ((instances.valid_to - current_date)::double precision / 30.0)
              )
            )
          end
          + 0.15 * case
            when v_watchwords is not null and exists (
              select 1 from unnest(v_watchwords) as w
              where concat_ws(' ', instances.title, instances.product_name)
                ilike '%' || w || '%'
            ) then 1.0
            else 0.0
          end
          + 0.10 * coalesce(instances.chain_reliability, 1.0)
        ) as computed_score
      from instances
    ),
    ranked as (
      select
        scored.*,
        row_number() over (
          partition by scored.chain_id
          order by scored.computed_score desc, scored.id
        ) as chain_rank
      from scored
    ),
    matched as (
      select
        r.*,
        row_number() over (order by r.computed_score desc, r.id) as rn
      from ranked r
      where r.chain_rank <= v_diversity_cap
        and (
          v_cursor_score is null
          or r.computed_score < v_cursor_score
          or (r.computed_score = v_cursor_score and r.id < v_cursor_id)
        )
    ),
    totals as (
      select count(*) as total from matched
    )
    select
      m.id, m.chain_id, m.chain_name, m.store_id, m.store_name,
      m.store_address,
      extensions.st_y(m.location::extensions.geometry) as latitude,
      extensions.st_x(m.location::extensions.geometry) as longitude,
      m.title, m.product_name, m.promo_price, m.regular_price, m.currency,
      m.discount_pct, m.valid_from, m.valid_to, m.source_type, m.source_url,
      m.last_verified_at, m.image_url, m.channel, m.scope,
      (m.scope = 'chain_wide') as check_store_availability,
      round(m.distance_m)::double precision as distance_m,
      round(m.computed_score::numeric, 4)::double precision as score,
      coverage,
      radius_used_m,
      widened,
      total_in_range,
      case
        when t.total > v_page_size and m.rn = v_page_size
        then round(m.computed_score::numeric, 4)::text || '|' || m.id::text
        else null
      end as next_cursor
    from matched m
    cross join totals t
    where m.rn <= v_page_size
    order by m.computed_score desc, m.id;
end;
$$;

revoke all on function public.promotions_near(
  double precision, double precision, double precision, jsonb, text
) from public, anon, authenticated;
grant execute on function public.promotions_near(
  double precision, double precision, double precision, jsonb, text
) to anon, authenticated;

-- Cheapest active promotion for one product within range.
create or replace function public.best_price_near(
  p_product text,
  p_center_lat double precision,
  p_center_lng double precision,
  p_radius_m double precision default 10000
)
returns table (
  id uuid,
  chain_name text,
  store_name text,
  promo_price numeric,
  currency text,
  distance_m double precision,
  valid_to date,
  source_url text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lat_step double precision := 0.0045;
  v_lng_step double precision;
  v_center extensions.geography;
begin
  if exists (
    select 1 from public.active_promotions_state where dirty_at is not null
  ) then
    perform public.refresh_active_promotions();
    update public.active_promotions_state set dirty_at = null;
  end if;

  v_lng_step := greatest(0.001, v_lat_step / greatest(0.1, cos(radians(p_center_lat))));
  v_center := extensions.st_setsrid(
    extensions.st_makepoint(
      round(p_center_lng / v_lng_step) * v_lng_step,
      round(p_center_lat / v_lat_step) * v_lat_step
    ),
    4326
  )::extensions.geography;

  return query
    select
      ap.id,
      ap.chain_name,
      coalesce(si.name, ap.store_name, 'Chain-wide offer') as store_name,
      ap.promo_price,
      ap.currency,
      round(extensions.st_distance(
        coalesce(si.location, ap.location)::extensions.geography,
        v_center
      ))::double precision as distance_m,
      ap.valid_to,
      ap.source_url
    from public.active_promotions ap
    left join lateral (
      select s.name, s.location
      from public.stores s
      where s.chain_id = ap.chain_id
        and (
          (ap.store_id is not null and s.id = ap.store_id)
          or ap.scope = 'chain_wide'
          or (ap.scope = 'region' and s.id = any(ap.scope_store_ids))
        )
        and extensions.st_dwithin(s.location, v_center, p_radius_m)
      order by s.location operator(extensions.<->) v_center
      limit 1
    ) si on ap.store_id is not null or ap.scope in ('chain_wide', 'region')
    where p_product is not null
      and trim(p_product) <> ''
      and ap.promo_price is not null
      and (ap.product_name ilike '%' || trim(p_product) || '%'
           or ap.title ilike '%' || trim(p_product) || '%')
      and (ap.channel = 'in_store' or ap.channel = 'both')
      and coalesce(si.location, ap.location) is not null
      and extensions.st_dwithin(
        coalesce(si.location, ap.location)::extensions.geography,
        v_center,
        p_radius_m
      )
    order by ap.promo_price asc,
             extensions.st_distance(coalesce(si.location, ap.location)::extensions.geography, v_center) asc,
             ap.valid_to desc nulls last
    limit 1;
end;
$$;
revoke all on function public.best_price_near(
  text, double precision, double precision, double precision
) from public, anon, authenticated;
grant execute on function public.best_price_near(
  text, double precision, double precision, double precision
) to anon, authenticated;

-- Three independent user reports auto-hide a promotion pending review.
create or replace function public.auto_hide_reported_promotion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (
    select count(distinct user_id)
    from public.reports
    where promotion_id = new.promotion_id
  ) >= 3 then
    update public.promotions
    set status = 'review'
    where id = new.promotion_id
      and status = 'active';
  end if;
  return new;
end;
$$;

create trigger reports_auto_hide_after_insert
after insert on public.reports
for each row
execute function public.auto_hide_reported_promotion();

-- Review queue for ingested promotions. Never revives a rejected row.
create or replace function public.review_ingested_promotion(
  p_promotion_id uuid,
  p_decision text,
  p_edits jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  promo public.promotions%rowtype;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
     and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'INGEST-403: administrator role required';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception 'INGEST-400: decision must be approved or rejected';
  end if;

  select * into promo
  from public.promotions
  where id = p_promotion_id
  for update;
  if not found then
    raise exception 'INGEST-404: promotion not found';
  end if;
  if promo.status = 'rejected' then
    raise exception 'INGEST-409: rejected promotions cannot be revived';
  end if;
  if promo.status = 'active' and p_decision = 'rejected' then
    raise exception 'INGEST-409: active promotions cannot be rejected here';
  end if;

  if p_decision = 'rejected' then
    update public.promotions
    set status = 'rejected', last_verified_at = now()
    where id = p_promotion_id;
    return p_promotion_id;
  end if;

  update public.promotions
  set title = coalesce(nullif(trim(p_edits->>'title'), ''), title),
      product_name = coalesce(nullif(trim(p_edits->>'product_name'), ''), product_name),
      promo_price = coalesce((p_edits->>'promo_price')::numeric, promo_price),
      regular_price = coalesce(nullif(p_edits->>'regular_price', '')::numeric, regular_price),
      valid_from = coalesce((p_edits->>'valid_from')::date, valid_from),
      valid_to = coalesce((p_edits->>'valid_to')::date, valid_to),
      discount_pct = coalesce(nullif(p_edits->>'discount_pct', '')::numeric, discount_pct),
      status = 'active',
      last_verified_at = now()
  where id = p_promotion_id;
  return p_promotion_id;
end;
$$;

revoke all on function public.review_ingested_promotion(uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.review_ingested_promotion(uuid, text, jsonb)
  to authenticated, service_role;

create or replace function public.list_review_promotions(
  p_limit integer default 50
)
returns table (
  id uuid,
  title text,
  product_name text,
  chain_id uuid,
  chain_name text,
  promo_price numeric,
  regular_price numeric,
  currency text,
  discount_pct numeric,
  valid_from date,
  valid_to date,
  confidence double precision,
  source_type text,
  source_url text,
  image_url text,
  status text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
     and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'INGEST-403: administrator role required';
  end if;

  return query
    select
      p.id, p.title, p.product_name, p.chain_id, c.name,
      p.promo_price, p.regular_price, p.currency, p.discount_pct,
      p.valid_from, p.valid_to, p.confidence, p.source_type,
      p.source_url, p.image_url, p.status
    from public.promotions p
    join public.chains c on c.id = p.chain_id
    where p.status = 'review'
    order by p.created_at asc
    limit greatest(coalesce(p_limit, 50), 1);
end;
$$;
revoke all on function public.list_review_promotions(integer)
  from public, anon, authenticated;
grant execute on function public.list_review_promotions(integer)
  to authenticated, service_role;

-- Replaces the 0001 upsert: 200-row batches (per ingestion spec) and
-- carry-through of scope/channel/image fields. All other guards are kept.
create or replace function public.upsert_ingested_promotions(
  p_chain_id uuid,
  p_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  existing public.promotions%rowtype;
  store_row_id uuid;
  store_chain uuid;
  store_latitude double precision;
  store_longitude double precision;
  written_count integer := 0;
  updated_count integer := 0;
  rejected_count integer := 0;
  expired_count integer := 0;
  unknown_store_count integer := 0;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role' then
    raise exception 'INGEST-403: service role required';
  end if;
  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'INGEST-400: promotion payload must be an array';
  end if;
  if jsonb_array_length(p_rows) > 200 then
    raise exception 'INGEST-413: write at most 200 promotions per batch';
  end if;

  for item in select value from jsonb_array_elements(p_rows)
  loop
    if jsonb_typeof(item) <> 'object'
       or coalesce(item->>'dedupe_key', '') !~ '^[a-f0-9]{64}$'
       or length(trim(coalesce(item->>'title', ''))) not between 1 and 300
       or length(trim(coalesce(item->>'product_name', ''))) not between 1 and 300
       or coalesce(item->>'category', '') not in (
         'groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other'
       )
       or coalesce(item->>'currency', '') !~ '^[A-Z]{3}$'
       or coalesce(item->>'promo_price', '') !~ '^[0-9]{1,10}(\.[0-9]{1,2})?$'
       or (nullif(item->>'regular_price', '') is not null
           and item->>'regular_price' !~ '^[0-9]{1,10}(\.[0-9]{1,2})?$')
       or coalesce(item->>'status', '') not in ('active', 'review')
       or coalesce(item->>'source_type', '') not in ('website', 'flyer')
       or coalesce(item->>'scope', 'store') not in ('chain_wide', 'region', 'store')
       or coalesce(item->>'channel', 'in_store') not in ('in_store', 'online', 'both')
       or coalesce(item->>'confidence', '') !~ '^(0(\.[0-9]+)?|1(\.0+)?)$' then
      raise exception 'INGEST-400: invalid promotion row';
    end if;

    store_row_id := null;
    store_chain := null;
    store_latitude := null;
    store_longitude := null;
    if nullif(item->>'store_id', '') is not null then
      select s.id, s.chain_id,
             extensions.st_y(s.location::extensions.geometry),
             extensions.st_x(s.location::extensions.geometry)
        into store_row_id, store_chain, store_latitude, store_longitude
      from public.stores s
      where s.id::text = lower(coalesce(item->>'store_id', ''));
    end if;

    if coalesce(item->>'scope', 'store') = 'store'
       and (store_row_id is null or store_chain is distinct from p_chain_id) then
      unknown_store_count := unknown_store_count + 1;
      continue;
    end if;
    if nullif(item->>'store_id', '') is not null
       and (store_row_id is null or store_chain is distinct from p_chain_id) then
      unknown_store_count := unknown_store_count + 1;
      continue;
    end if;

    select * into existing
    from public.promotions
    where dedupe_key = item->>'dedupe_key'
    for update;

    if found then
      if existing.status = 'rejected' then
        rejected_count := rejected_count + 1;
      elsif existing.status = 'expired' then
        expired_count := expired_count + 1;
      else
        update public.promotions
        set last_seen_at = now(),
            last_verified_at = now(),
            source_url = nullif(item->>'source_url', ''),
            source_hash = nullif(item->>'source_hash', '')
        where id = existing.id;
        updated_count := updated_count + 1;
      end if;
      continue;
    end if;

    insert into public.promotions (
      title, description, product, product_name, brand, category,
      promo_price, regular_price, currency, discount_pct,
      valid_from, valid_to, terms, latitude, longitude, confidence,
      source_type, source_url, chain_id, store_id, status,
      last_verified_at, last_seen_at, dedupe_key, source_hash,
      image_url, scope, channel
    ) values (
      trim(item->>'title'),
      nullif(item->>'description', ''),
      trim(item->>'product_name'),
      trim(item->>'product_name'),
      nullif(item->>'brand', ''),
      item->>'category',
      (item->>'promo_price')::numeric,
      nullif(item->>'regular_price', '')::numeric,
      item->>'currency',
      nullif(item->>'discount_pct', '')::numeric,
      nullif(item->>'valid_from', '')::date,
      nullif(item->>'valid_to', '')::date,
      nullif(item->>'terms', ''),
      store_latitude,
      store_longitude,
      (item->>'confidence')::numeric,
      item->>'source_type',
      nullif(item->>'source_url', ''),
      p_chain_id,
      store_row_id,
      item->>'status',
      now(),
      now(),
      item->>'dedupe_key',
      nullif(item->>'source_hash', ''),
      nullif(item->>'image_url', ''),
      coalesce(item->>'scope', 'store'),
      coalesce(item->>'channel', 'in_store')
    );
    written_count := written_count + 1;
  end loop;

  return jsonb_build_object(
    'written', written_count,
    'updated', updated_count,
    'skipped_rejected', rejected_count,
    'skipped_expired', expired_count,
    'skipped_unknown_store', unknown_store_count
  );
end;
$$;

revoke all on function public.upsert_ingested_promotions(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.upsert_ingested_promotions(uuid, jsonb)
  to service_role;

-- Viewport read path now honours the chain kill switch and the channel
-- default (in_store/both only), matching promotions_near.
create or replace function public.promotions_in_bbox(
  min_lng double precision,
  min_lat double precision,
  max_lng double precision,
  max_lat double precision,
  filters jsonb default '{}'::jsonb
)
returns table (
  id uuid,
  title text,
  description text,
  product text,
  brand text,
  discount text,
  created_at timestamptz,
  valid_from date,
  valid_to date,
  terms text,
  latitude double precision,
  longitude double precision,
  source_url text,
  source_type text,
  last_verified_at timestamptz,
  category text,
  image_url text,
  promo_price numeric,
  regular_price numeric,
  currency text,
  discount_pct numeric,
  chain_id uuid,
  chain_name text,
  store_id uuid,
  store_name text,
  store_address text,
  opening_hours jsonb
)
language sql
stable
security invoker
set search_path = ''
as $$
  with bounds as (
    select extensions.st_makeenvelope(min_lng, min_lat, max_lng, max_lat, 4326)
      as box,
      filters as value
    where min_lng between -180 and 180
      and max_lng between -180 and 180
      and min_lat between -90 and 90
      and max_lat between -90 and 90
      and min_lng < max_lng
      and min_lat < max_lat
  )
  select p.id, p.title, p.description,
         coalesce(p.product_name, p.product) as product,
         p.brand, p.discount, p.created_at, p.valid_from, p.valid_to, p.terms,
         extensions.st_y(coalesce(s.location, p.location)::extensions.geometry)
           as latitude,
         extensions.st_x(coalesce(s.location, p.location)::extensions.geometry)
           as longitude,
         p.source_url, p.source_type, p.last_verified_at, p.category,
         p.image_url, p.promo_price, p.regular_price, p.currency,
         p.discount_pct, c.id, c.name, s.id, s.name, s.address,
         s.opening_hours
  from bounds b
  join public.promotions p on p.status = 'active'
  join public.chains c on c.id = p.chain_id and c.enabled
  left join public.stores s
    on s.id = p.store_id
    or (p.store_id is null and s.chain_id = p.chain_id)
  where coalesce(s.location, p.location) is not null
    and (p.valid_from is null or p.valid_from <= current_date)
    and (p.valid_to is null or p.valid_to >= current_date)
    and coalesce(p.last_verified_at, p.created_at) >= now() - interval '7 days'
    and (p.promo_price is null or p.promo_price > 0)
    and (
      p.promo_price is null
      or p.regular_price is null
      or p.promo_price < p.regular_price
    )
    and (p.channel = 'in_store' or p.channel = 'both'
         or p.channel = any(
           coalesce(
             (select array_agg(x)
              from jsonb_array_elements_text(
                coalesce(b.value->'channels', '[]'::jsonb)
              ) as x
             ),
             array[]::text[]
           )
         ))
    and extensions.st_intersects(
      coalesce(s.location, p.location)::extensions.geometry, b.box
    )
    and (
      not (b.value ? 'categories')
      or jsonb_array_length(b.value->'categories') = 0
      or p.category in (
        select jsonb_array_elements_text(b.value->'categories')
      )
    )
    and (
      not (b.value ? 'chain_id')
      or b.value->>'chain_id' = ''
      or p.chain_id::text = b.value->>'chain_id'
    )
    and (
      not coalesce((b.value->>'ending_within_48h')::boolean, false)
      or (p.valid_to >= current_date and p.valid_to <= current_date + 2)
    )
    and coalesce(p.discount_pct, 0) >= coalesce(
      nullif(b.value->>'min_discount_pct', '')::numeric, 0
    )
    and (
      nullif(trim(b.value->>'query'), '') is null
      or concat_ws(' ', p.title, p.product_name, p.product, p.brand, p.description)
        ilike '%' || trim(b.value->>'query') || '%'
    )
    and (
      not (b.value ? 'radius_meters')
      or extensions.st_dwithin(
        coalesce(s.location, p.location),
        extensions.st_setsrid(
          extensions.st_makepoint(
            (b.value->>'center_lng')::double precision,
            (b.value->>'center_lat')::double precision
          ), 4326
        )::extensions.geography,
        (b.value->>'radius_meters')::double precision
      )
    )
  order by p.created_at desc
  limit 1000;
$$;
revoke all on function public.promotions_in_bbox(
  double precision, double precision, double precision, double precision, jsonb
) from public;
grant execute on function public.promotions_in_bbox(
  double precision, double precision, double precision, double precision, jsonb
) to anon, authenticated;

-- Per-chain kill switch and takedown procedure: disables the chain, expires
-- its active/review promotions immediately, and refreshes materialized views.
create or replace function public.takedown_chain(
  p_chain_id uuid,
  p_reason text default 'chain_requested_takedown'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expired integer := 0;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
     and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'INGEST-403: administrator or service role required';
  end if;

  update public.chains
  set enabled = false,
      onboarding = coalesce(onboarding, '{}'::jsonb) || jsonb_build_object(
        'takedown_at', now(),
        'takedown_reason', coalesce(nullif(trim(p_reason), ''), 'chain_requested_takedown')
      )
  where id = p_chain_id;

  update public.promotions
  set status = 'expired'
  where chain_id = p_chain_id
    and status in ('active', 'review');
  get diagnostics v_expired = row_count;

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;

  return jsonb_build_object(
    'chain_id', p_chain_id,
    'enabled', false,
    'expired_promotions', v_expired
  );
end;
$$;
revoke all on function public.takedown_chain(uuid, text)
  from public, anon, authenticated;
grant execute on function public.takedown_chain(uuid, text)
  to authenticated, service_role;

-- Records shopper interest in an uncovered area using a coarse grid cell.
create or replace function public.notify_demand_area(
  p_lat double precision,
  p_lng double precision
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lat double precision;
  v_lng double precision;
  v_cell text;
  v_hits integer;
begin
  if p_lat is null or p_lng is null
     or p_lat not between -90 and 90
     or p_lng not between -180 and 180 then
    raise exception 'APP-400: invalid coordinates';
  end if;
  v_lat := round((p_lat / 0.02)::numeric, 0)::double precision * 0.02;
  v_lng := round((p_lng / 0.02)::numeric, 0)::double precision * 0.02;
  v_cell := floor(p_lng / 0.02)::text || ':' || floor(p_lat / 0.02)::text;

  insert into public.demand_areas (cell_id, latitude, longitude)
  values (v_cell, v_lat, v_lng)
  on conflict (cell_id) do update
    set hits = public.demand_areas.hits + 1,
        last_seen = now()
  returning hits into v_hits;

  return jsonb_build_object('cell_id', v_cell, 'hits', v_hits);
end;
$$;
revoke all on function public.notify_demand_area(double precision, double precision)
  from public;
grant execute on function public.notify_demand_area(double precision, double precision)
  to anon, authenticated;

-- Observability freshness dashboard: newest promotion per chain, share of
-- promotions expiring in 48 hours, active count, and reliability score.
create or replace function public.freshness_dashboard()
returns table (
  chain_id uuid,
  chain_name text,
  enabled boolean,
  active_count bigint,
  newest_promotion_at timestamptz,
  expiring_48h_share double precision,
  reliability double precision
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    c.id as chain_id,
    c.name as chain_name,
    c.enabled,
    count(p.id) filter (where p.status = 'active') as active_count,
    max(coalesce(p.last_verified_at, p.created_at)) filter (where p.status = 'active') as newest_promotion_at,
    case
      when count(p.id) filter (where p.status = 'active') = 0 then 0.0
      else (
        count(p.id) filter (
          where p.status = 'active'
            and p.valid_to is not null
            and p.valid_to >= current_date
            and p.valid_to <= current_date + 2
        )::double precision
        / (count(p.id) filter (where p.status = 'active'))::double precision
      )
    end as expiring_48h_share,
    case
      when count(p.id) filter (where p.status = 'active') = 0 then 1.0
      else 1.0 - (
        count(p.id) filter (
          where p.status = 'active'
            and exists (
              select 1 from public.reports r where r.promotion_id = p.id
            )
        )::double precision
        / (count(p.id) filter (where p.status = 'active'))::double precision
      )
    end as reliability
  from public.chains c
  left join public.promotions p on p.chain_id = c.id
  group by c.id, c.name, c.enabled
  order by c.name;
$$;
revoke all on function public.freshness_dashboard()
  from public, anon, authenticated;
grant execute on function public.freshness_dashboard()
  to service_role;

-- Server-side store/promotion clustering using precomputed store_promo_counts.
create or replace function public.promotion_clusters_in_bbox(
  min_lng double precision,
  min_lat double precision,
  max_lng double precision,
  max_lat double precision,
  p_zoom double precision default 10
)
returns table (
  cluster_key text,
  latitude double precision,
  longitude double precision,
  promotion_count integer,
  store_count integer,
  sample_store_id uuid,
  sample_store_name text,
  category text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1 from public.active_promotions_state where dirty_at is not null
  ) then
    perform public.refresh_active_promotions();
    update public.active_promotions_state set dirty_at = null;
  end if;

  return query
    with params as (
      select
        extensions.st_makeenvelope(min_lng, min_lat, max_lng, max_lat, 4326) as box,
        case
          when coalesce(p_zoom, 10) < 6 then 1.0
          when coalesce(p_zoom, 10) < 8 then 0.25
          when coalesce(p_zoom, 10) < 10 then 0.05
          when coalesce(p_zoom, 10) < 12 then 0.01
          else 0.002
        end as step
      where min_lng between -180 and 180
        and max_lng between -180 and 180
        and min_lat between -90 and 90
        and max_lat between -90 and 90
        and min_lng < max_lng
        and min_lat < max_lat
    ),
    stores_in_box as (
      select
        s.id as store_id,
        s.name as store_name,
        coalesce(s.category, 'other') as category,
        extensions.st_y(s.location::extensions.geometry) as lat,
        extensions.st_x(s.location::extensions.geometry) as lng,
        spc.active_count,
        p.step
      from params p
      join public.stores s on extensions.st_intersects(s.location::extensions.geometry, p.box)
      join public.chains c on c.id = s.chain_id and c.enabled
      join public.store_promo_counts spc on spc.store_id = s.id
      where spc.active_count > 0
    )
    select
      floor(sib.lat / sib.step)::bigint::text || ',' || floor(sib.lng / sib.step)::bigint::text as cluster_key,
      avg(sib.lat)::double precision as latitude,
      avg(sib.lng)::double precision as longitude,
      sum(sib.active_count)::integer as promotion_count,
      count(*)::integer as store_count,
      (array_agg(sib.store_id order by sib.active_count desc, sib.store_id))[1] as sample_store_id,
      (array_agg(sib.store_name order by sib.active_count desc, sib.store_id))[1] as sample_store_name,
      (array_agg(sib.category order by sib.active_count desc, sib.store_id))[1] as category
    from stores_in_box sib
    group by floor(sib.lat / sib.step), floor(sib.lng / sib.step)
    order by sum(sib.active_count) desc
    limit 200;
end;
$$;
revoke all on function public.promotion_clusters_in_bbox(
  double precision, double precision, double precision, double precision, double precision
) from public;
grant execute on function public.promotion_clusters_in_bbox(
  double precision, double precision, double precision, double precision, double precision
) to anon, authenticated, service_role;

-- Demand areas ordered by shopper interest so ingestion scheduler prioritizes next coverage.
create or replace function public.top_demand_areas(
  p_limit integer default 10
)
returns table (
  cell_id text,
  latitude double precision,
  longitude double precision,
  hits integer,
  last_seen timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select cell_id, latitude, longitude, hits, last_seen
  from public.demand_areas
  order by hits desc, last_seen desc
  limit greatest(coalesce(p_limit, 10), 1);
$$;
revoke all on function public.top_demand_areas(integer)
  from public, anon, authenticated;
grant execute on function public.top_demand_areas(integer)
  to service_role;

-- Auto-actualisation procedure: expires any promotion past valid_to or older
-- than p_max_age_days (default 7 days), rejects fake sales (promo >= regular
-- or dishonest discount math), and refreshes active_promotions.
create or replace function public.auto_actualise_promotions(
  p_max_age_days integer default 7
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_days integer := greatest(coalesce(p_max_age_days, 7), 1);
  v_expired_date integer := 0;
  v_expired_stale integer := 0;
  v_rejected_fake integer := 0;
  v_active_remaining integer := 0;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
     and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'INGEST-403: administrator or service role required';
  end if;

  -- 1. Reject fake sales (non-positive price, promo >= regular, end < start, or fake discount math)
  update public.promotions p
  set status = 'rejected',
      last_verified_at = now()
  where p.status in ('active', 'review')
    and (
      (p.promo_price is not null and p.promo_price <= 0)
      or (
        p.promo_price is not null
        and p.regular_price is not null
        and p.promo_price >= p.regular_price
      )
      or (
        p.valid_from is not null
        and p.valid_to is not null
        and p.valid_to < p.valid_from
      )
      or (
        p.promo_price is not null
        and p.regular_price is not null
        and p.regular_price > 0
        and p.discount_pct is not null
        and abs(
          p.discount_pct::double precision
          - (((p.regular_price - p.promo_price) / p.regular_price) * 100.0)::double precision
        ) > 5.0
      )
    );
  get diagnostics v_rejected_fake = row_count;

  -- 2. Expire promotions past valid_to
  update public.promotions p
  set status = 'expired'
  where p.status in ('active', 'review')
    and p.valid_to is not null
    and p.valid_to < current_date;
  get diagnostics v_expired_date = row_count;

  -- 3. Expire promotions older than p_max_age_days (7 days)
  update public.promotions p
  set status = 'expired'
  where p.status in ('active', 'review')
    and (
      coalesce(p.last_verified_at, p.created_at) < now() - make_interval(days => v_days)
      or (p.valid_from is not null and p.valid_from < current_date - v_days)
    );
  get diagnostics v_expired_stale = row_count;

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;

  select count(*)::integer into v_active_remaining
  from public.promotions
  where status = 'active';

  return jsonb_build_object(
    'max_age_days', v_days,
    'expired_past_valid_to', v_expired_date,
    'expired_older_than_max_age', v_expired_stale,
    'rejected_fake', v_rejected_fake,
    'active_remaining', v_active_remaining,
    'actualised_at', now()
  );
end;
$$;
revoke all on function public.auto_actualise_promotions(integer)
  from public, anon, authenticated;
grant execute on function public.auto_actualise_promotions(integer)
  to authenticated, service_role;





