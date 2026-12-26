-- High-concurrency optimizations for ~5,000 simultaneous users:
-- 1. Non-blocking advisory-locked materialized view refresh (prevents thundering herd lock waits).
-- 2. Partial, composite, spatial, and full-text indexes for active_promotions, promotions, and stores.
-- 3. Visibility/hidden filter alignment and bounded 250-row cap on promotions_in_bbox.

create index if not exists active_promotions_channel_category_idx
  on public.active_promotions (channel, category, chain_id);

create index if not exists active_promotions_chain_wide_idx
  on public.active_promotions (chain_id, scope)
  where location is null;

create index if not exists active_promotions_valid_from_idx
  on public.active_promotions (valid_from);

create index if not exists active_promotions_search_gin_idx
  on public.active_promotions
  using gin (
    to_tsvector(
      'simple',
      coalesce(title, '') || ' ' ||
      coalesce(product_name, '') || ' ' ||
      coalesce(brand, '') || ' ' ||
      coalesce(chain_name, '')
    )
  );

create index if not exists stores_chain_location_gix
  on public.stores
  using gist (location)
  where location is not null;

create index if not exists promotions_active_visible_idx
  on public.promotions (chain_id, status, valid_to, created_at desc)
  where status = 'active' and not is_hidden;

create or replace function public.refresh_active_promotions_if_dirty()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.active_promotions_state where dirty_at is not null
  ) then
    return;
  end if;

  if pg_catalog.pg_try_advisory_xact_lock(728194) then
    if exists (
      select 1 from public.active_promotions_state where dirty_at is not null
    ) then
      perform public.refresh_active_promotions();
      update public.active_promotions_state set dirty_at = null;
    end if;
  end if;
end;
$$;

revoke all on function public.refresh_active_promotions_if_dirty()
  from public, anon, authenticated;
grant execute on function public.refresh_active_promotions_if_dirty() to service_role;

-- Update promotions_near to use non-blocking advisory-locked MV refresh + 100-result max page cap.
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

  perform public.refresh_active_promotions_if_dirty();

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
) to anon, authenticated, service_role;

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
  set local statement_timeout = '2s';
  perform public.refresh_active_promotions_if_dirty();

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
) to anon, authenticated, service_role;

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
  join public.promotions p on p.status = 'active' and not p.is_hidden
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
  order by p.is_featured desc, p.created_at desc
  limit 250;
$$;

revoke all on function public.promotions_in_bbox(
  double precision, double precision, double precision, double precision, jsonb
) from public;
grant execute on function public.promotions_in_bbox(
  double precision, double precision, double precision, double precision, jsonb
) to anon, authenticated, service_role;
