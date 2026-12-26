create table public.chains (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 1 and 200),
  logo_url text
);

insert into public.chains (id, name)
values ('00000000-0000-0000-0000-000000000001', 'Independent')
on conflict (id) do nothing;

create table public.stores (
  id uuid primary key default gen_random_uuid(),
  chain_id uuid not null references public.chains(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 200),
  address text,
  location extensions.geography(point, 4326) not null,
  opening_hours jsonb not null default '{}'::jsonb,
  category text check (
    category is null or category in (
      'groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other'
    )
  ),
  created_at timestamptz not null default now()
);
create index stores_location_gix on public.stores using gist (location);
create index stores_chain_idx on public.stores (chain_id);

alter table public.promotions
  add column chain_id uuid references public.chains(id),
  add column store_id uuid references public.stores(id) on delete set null,
  add column product_name text,
  add column brand text,
  add column category text,
  add column image_url text,
  add column promo_price numeric(12, 2),
  add column regular_price numeric(12, 2),
  add column currency text not null default 'GBP',
  add column discount_pct numeric(5, 2),
  add column source_type text not null default 'flyer',
  add column status text not null default 'active',
  add column last_verified_at timestamptz;

update public.promotions
set chain_id = '00000000-0000-0000-0000-000000000001',
    product_name = coalesce(product, title),
    category = case
      when lower(concat_ws(' ', title, product)) ~
        '(food|grocery|coffee|tea|milk|bread|fruit|vegetable)' then 'groceries'
      when lower(concat_ws(' ', title, product)) ~
        '(pharmacy|medicine|vitamin|health)' then 'pharmacy'
      when lower(concat_ws(' ', title, product)) ~
        '(phone|laptop|computer|electronics)' then 'electronics'
      when lower(concat_ws(' ', title, product)) ~
        '(home|diy|tool|paint|furniture)' then 'home_diy'
      when lower(concat_ws(' ', title, product)) ~
        '(clothing|shirt|shoe|fashion)' then 'clothing'
      else 'other'
    end,
    last_verified_at = created_at;

alter table public.promotions
  alter column chain_id set not null,
  alter column chain_id set default '00000000-0000-0000-0000-000000000001',
  alter column product_name set not null,
  alter column category set not null,
  add constraint promotions_category_check check (
    category in (
      'groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other'
    )
  ),
  add constraint promotions_source_type_check check (
    source_type in ('flyer', 'website', 'user_report')
  ),
  add constraint promotions_status_check check (
    status in ('active', 'expired', 'rejected')
  ),
  add constraint promotions_discount_pct_check check (
    discount_pct is null or discount_pct between 0 and 100
  ),
  add constraint promotions_prices_check check (
    (promo_price is null or promo_price >= 0)
    and (regular_price is null or regular_price >= 0)
  );
create index promotions_chain_idx on public.promotions (chain_id);
create index promotions_store_idx on public.promotions (store_id);
create index promotions_active_validity_idx
  on public.promotions (status, valid_to);

create table public.saved_promotions (
  user_id uuid not null references auth.users(id) on delete cascade,
  promotion_id uuid not null references public.promotions(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, promotion_id)
);

create table public.saved_stores (
  user_id uuid not null references auth.users(id) on delete cascade,
  store_id uuid not null references public.stores(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, store_id)
);

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  promotion_id uuid not null references public.promotions(id) on delete cascade,
  user_id uuid not null default auth.uid()
    references auth.users(id) on delete cascade,
  reason text not null check (
    reason in ('wrong_price', 'expired', 'wrong_store', 'other')
  ),
  created_at timestamptz not null default now()
);
create index reports_promotion_idx on public.reports (promotion_id, created_at desc);

alter table public.chains enable row level security;
alter table public.stores enable row level security;
alter table public.saved_promotions enable row level security;
alter table public.saved_stores enable row level security;
alter table public.reports enable row level security;

drop policy if exists promotions_read_authenticated on public.promotions;
create policy promotions_public_read on public.promotions
  for select to anon, authenticated using (status = 'active');
create policy chains_public_read on public.chains
  for select to anon, authenticated using (true);
create policy stores_public_read on public.stores
  for select to anon, authenticated using (true);
create policy saved_promotions_owner on public.saved_promotions
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create policy saved_stores_owner on public.saved_stores
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
create policy reports_owner on public.reports
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

grant select on public.chains, public.stores, public.promotions to anon, authenticated;
grant select, insert, delete on public.saved_promotions, public.saved_stores
  to authenticated;
grant select, insert on public.reports to authenticated;
grant all on public.chains, public.stores, public.saved_promotions,
  public.saved_stores, public.reports to service_role;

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
  join public.chains c on c.id = p.chain_id
  left join public.stores s
    on s.id = p.store_id
    or (p.store_id is null and s.chain_id = p.chain_id)
  where coalesce(s.location, p.location) is not null
    and (p.valid_from is null or p.valid_from <= current_date)
    and (p.valid_to is null or p.valid_to >= current_date)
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

create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'AUTH-001: authenticated session required';
  end if;
  delete from auth.users where id = auth.uid();
end;
$$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

create or replace function public.normalize_promotion_core_fields()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.chain_id := coalesce(
    new.chain_id, '00000000-0000-0000-0000-000000000001'::uuid
  );
  new.product_name := coalesce(nullif(trim(new.product_name), ''), new.product, new.title);
  new.category := coalesce(
    nullif(new.category, ''),
    case
      when lower(concat_ws(' ', new.title, new.product)) ~
        '(food|grocery|coffee|tea|milk|bread|fruit|vegetable)' then 'groceries'
      when lower(concat_ws(' ', new.title, new.product)) ~
        '(pharmacy|medicine|vitamin|health)' then 'pharmacy'
      when lower(concat_ws(' ', new.title, new.product)) ~
        '(phone|laptop|computer|electronics)' then 'electronics'
      when lower(concat_ws(' ', new.title, new.product)) ~
        '(home|diy|tool|paint|furniture)' then 'home_diy'
      when lower(concat_ws(' ', new.title, new.product)) ~
        '(clothing|shirt|shoe|fashion)' then 'clothing'
      else 'other'
    end
  );
  new.last_verified_at := coalesce(new.last_verified_at, now());
  return new;
end;
$$;
create trigger promotions_normalize_core_fields
before insert or update on public.promotions
for each row execute function public.normalize_promotion_core_fields();

create or replace function public.queue_promotion_watchlist_pushes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.push_notifications(
    user_id, promotion_id, notification_date, status
  )
  select distinct w.user_id, new.id, (now() at time zone 'UTC')::date, 'queued'
  from public.watchlists w
  join public.watchlist_terms t on t.user_id = w.user_id
  join public.device_tokens d on d.user_id = w.user_id
  where exists (
    select 1
    from public.stores s
    where (
      s.id = new.store_id
      or (new.store_id is null and s.chain_id = new.chain_id)
    )
      and extensions.st_dwithin(s.location, w.location, w.radius_km * 1000)
    union all
    select 1
    where new.location is not null
      and extensions.st_dwithin(new.location, w.location, w.radius_km * 1000)
  )
    and new.status = 'active'
    and (new.valid_from is null or new.valid_from <= current_date)
    and (new.valid_to is null or new.valid_to >= current_date)
    and strpos(
      lower(concat_ws(
        ' ', new.title, new.description, new.product_name, new.product,
        new.brand, new.discount, new.terms
      )),
      t.term
    ) > 0
  on conflict (user_id, notification_date) do nothing;

  return new;
end;
$$;

grant update, delete on public.reports to authenticated;
