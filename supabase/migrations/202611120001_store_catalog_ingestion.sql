alter table public.chains
  add column website_url text check (
    website_url is null or (
      length(website_url) <= 2048
      and website_url ~ '^https://[^[:space:]]+$'
    )
  ),
  add column website_verified_at timestamptz;

alter table public.stores
  add column website_url text check (
    website_url is null or (
      length(website_url) <= 2048
      and website_url ~ '^https://[^[:space:]]+$'
    )
  ),
  add column website_verified_at timestamptz,
  add column osm_type text check (
    osm_type is null or osm_type in ('node', 'way', 'relation')
  ),
  add column osm_id bigint check (osm_id is null or osm_id > 0),
  add column location_source text,
  add column source_attribution text,
  add column source_updated_at timestamptz,
  add column source_key text,
  add constraint stores_osm_identity_check
    check ((osm_type is null) = (osm_id is null));

create unique index stores_osm_identity_idx
  on public.stores (osm_type, osm_id)
  where osm_type is not null and osm_id is not null;

create table public.retailer_offer_sources (
  id uuid primary key default gen_random_uuid(),
  chain_id uuid not null references public.chains(id) on delete cascade,
  store_id uuid references public.stores(id) on delete cascade,
  website_url text not null check (
    length(website_url) <= 2048
    and website_url ~ '^https://[^[:space:]]+$'
  ),
  page_url text not null unique check (
    length(page_url) <= 2048
    and page_url ~ '^https://[^[:space:]]+$'
  ),
  website_verified_at timestamptz not null,
  enabled boolean not null default true,
  last_ingested_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.retailer_offer_candidates (
  id uuid primary key default gen_random_uuid(),
  source_id uuid not null references public.retailer_offer_sources(id)
    on delete cascade,
  chain_id uuid not null references public.chains(id) on delete cascade,
  store_id uuid references public.stores(id) on delete set null,
  title text not null check (length(trim(title)) between 1 and 300),
  product_name text not null check (length(trim(product_name)) between 1 and 300),
  brand text check (brand is null or length(brand) <= 200),
  description text check (description is null or length(description) <= 4000),
  category text not null check (
    category in ('groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other')
  ),
  promo_price numeric(12, 2) not null check (promo_price >= 0),
  regular_price numeric(12, 2) check (
    regular_price is null or regular_price >= promo_price
  ),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  discount_pct numeric(5, 2) check (
    discount_pct is null or discount_pct between 0 and 100
  ),
  valid_from date,
  valid_to date,
  source_url text not null check (
    length(source_url) <= 2048
    and source_url ~ '^https://[^[:space:]]+$'
  ),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  promotion_id uuid unique references public.promotions(id) on delete set null,
  review_note text check (review_note is null or length(review_note) <= 1000),
  imported_at timestamptz not null default now(),
  reviewed_at timestamptz,
  unique (source_id, source_url, product_name),
  check (valid_from is null or valid_to is null or valid_from <= valid_to),
  check ((status = 'approved') = (promotion_id is not null))
);
create index retailer_offer_candidates_review_idx
  on public.retailer_offer_candidates (imported_at)
  where status = 'pending';

create table public.catalog_import_runs (
  id uuid primary key default gen_random_uuid(),
  status text not null default 'running'
    check (status in ('running', 'succeeded', 'failed')),
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  attempts integer not null default 0 check (attempts >= 0),
  stores_imported integer not null default 0 check (stores_imported >= 0),
  offers_queued integer not null default 0 check (offers_queued >= 0),
  error_code text check (
    error_code is null or error_code ~ '^CATALOG-[0-9]{3}$'
  ),
  error_message text check (
    error_message is null or length(error_message) <= 2000
  ),
  check ((status = 'running') = (completed_at is null)),
  check ((status = 'failed') = (error_code is not null))
);

alter table public.retailer_offer_sources enable row level security;
alter table public.retailer_offer_candidates enable row level security;
alter table public.catalog_import_runs enable row level security;

grant select on public.retailer_offer_sources,
  public.retailer_offer_candidates,
  public.catalog_import_runs to authenticated;
grant all on public.retailer_offer_sources,
  public.retailer_offer_candidates,
  public.catalog_import_runs to service_role;

create policy retailer_offer_sources_admin_read
  on public.retailer_offer_sources for select to authenticated
  using (coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin');
create policy retailer_offer_candidates_admin_read
  on public.retailer_offer_candidates for select to authenticated
  using (coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin');
create policy catalog_import_runs_admin_read
  on public.catalog_import_runs for select to authenticated
  using (coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin');

create or replace function public.upsert_osm_store_catalog(p_stores jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  item_count integer;
  saved_count integer := 0;
  chain_label text;
  chain_uuid uuid;
  store_latitude double precision;
  store_longitude double precision;
  website text;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role' then
    raise exception 'CATALOG-403: service role required';
  end if;
  if jsonb_typeof(p_stores) <> 'array' then
    raise exception 'CATALOG-400: store payload must be an array';
  end if;
  item_count := jsonb_array_length(p_stores);
  if item_count > 500 then
    raise exception 'CATALOG-413: import at most 500 stores per batch';
  end if;

  for item in select value from jsonb_array_elements(p_stores)
  loop
    if jsonb_typeof(item) <> 'object'
       or item->>'osm_type' not in ('node', 'way', 'relation')
       or coalesce(item->>'osm_id', '') !~ '^[1-9][0-9]{0,18}$'
       or length(trim(coalesce(item->>'name', ''))) not between 1 and 200 then
      raise exception 'CATALOG-400: invalid OpenStreetMap store identity';
    end if;

    store_latitude := (item->>'latitude')::double precision;
    store_longitude := (item->>'longitude')::double precision;
    if store_latitude is null or store_latitude not between -90 and 90
       or store_longitude is null or store_longitude not between -180 and 180 then
      raise exception 'CATALOG-400: invalid store coordinates';
    end if;

    if item->>'category' not in (
      'groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other'
    ) then
      raise exception 'CATALOG-400: invalid store category';
    end if;

    website := nullif(trim(item->>'website_url'), '');
    if website is not null and (
      length(website) > 2048
      or website !~ '^https://[^[:space:]]+$'
      or website ~* '^https://[^/]*@'
    ) then
      website := null;
    end if;
    chain_label := left(
      coalesce(nullif(trim(item->>'brand'), ''), trim(item->>'name')), 200
    );

    select id into chain_uuid
    from public.chains
    where lower(name) = lower(chain_label)
    order by id
    limit 1;
    if chain_uuid is null then
      insert into public.chains (name, website_url)
      values (chain_label, website)
      returning id into chain_uuid;
    elsif website is not null then
      update public.chains
      set website_url = coalesce(website_url, website)
      where id = chain_uuid;
    end if;

    insert into public.stores (
      chain_id, name, address, location, opening_hours, category, website_url,
      osm_type, osm_id, location_source, source_attribution, source_updated_at
    ) values (
      chain_uuid,
      trim(item->>'name'),
      nullif(trim(item->>'address'), ''),
      extensions.st_setsrid(
        extensions.st_makepoint(store_longitude, store_latitude), 4326
      )::extensions.geography,
      case
        when nullif(trim(item->>'opening_hours'), '') is null then '{}'::jsonb
        else jsonb_build_object('openstreetmap', item->>'opening_hours')
      end,
      item->>'category',
      website,
      item->>'osm_type',
      (item->>'osm_id')::bigint,
      'openstreetmap',
      '© OpenStreetMap contributors · ODbL',
      now()
    )
    on conflict (osm_type, osm_id)
      where osm_type is not null and osm_id is not null
    do update set
      chain_id = excluded.chain_id,
      name = excluded.name,
      address = excluded.address,
      location = excluded.location,
      opening_hours = case
        when excluded.opening_hours = '{}'::jsonb
          then public.stores.opening_hours
        else excluded.opening_hours
      end,
      category = excluded.category,
      website_url = coalesce(public.stores.website_url, excluded.website_url),
      location_source = excluded.location_source,
      source_attribution = excluded.source_attribution,
      source_updated_at = excluded.source_updated_at;
    saved_count := saved_count + 1;
  end loop;

  return saved_count;
end;
$$;
revoke all on function public.upsert_osm_store_catalog(jsonb)
  from public, anon, authenticated;
grant execute on function public.upsert_osm_store_catalog(jsonb) to service_role;

create or replace function public.review_retailer_offer_candidate(
  p_candidate_id uuid,
  p_decision text,
  p_review_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  candidate public.retailer_offer_candidates%rowtype;
  published_id uuid;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
    and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'MERCHANT-403: administrator role required';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception 'MERCHANT-400: invalid candidate decision';
  end if;
  if p_review_note is not null and length(p_review_note) > 1000 then
    raise exception 'MERCHANT-400: review note is too long';
  end if;

  select * into candidate
  from public.retailer_offer_candidates
  where id = p_candidate_id and status = 'pending'
  for update;
  if not found then
    raise exception 'MERCHANT-404: pending retailer offer not found';
  end if;

  if p_decision = 'approved' then
    if candidate.valid_to is not null and candidate.valid_to < current_date then
      raise exception 'MERCHANT-409: retailer offer has expired';
    end if;

    insert into public.promotions (
      title, description, product, product_name, brand, category,
      promo_price, regular_price, currency, discount_pct,
      valid_from, valid_to, source_type, source_url, confidence,
      chain_id, store_id, status, last_verified_at
    ) values (
      candidate.title, candidate.description, candidate.product_name,
      candidate.product_name, candidate.brand, candidate.category,
      candidate.promo_price, candidate.regular_price, candidate.currency,
      candidate.discount_pct, candidate.valid_from, candidate.valid_to,
      'website', candidate.source_url, 0.9, candidate.chain_id,
      candidate.store_id, 'active', now()
    )
    returning id into published_id;
  end if;

  update public.retailer_offer_candidates
  set status = p_decision,
      promotion_id = published_id,
      review_note = p_review_note,
      reviewed_at = now()
  where id = p_candidate_id;
  return published_id;
end;
$$;
revoke all on function public.review_retailer_offer_candidate(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.review_retailer_offer_candidate(uuid, text, text)
  to authenticated, service_role;

create or replace function public.review_merchant_application(
  p_application_id uuid,
  p_decision text,
  p_review_note text default null,
  p_website_verified boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  application public.merchant_applications%rowtype;
  resulting_store_id uuid;
  resulting_chain_id uuid;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
    and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'MERCHANT-403: administrator role required';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception 'MERCHANT-400: invalid application decision';
  end if;
  if p_review_note is not null and length(p_review_note) > 1000 then
    raise exception 'MERCHANT-400: review note is too long';
  end if;

  select * into application
  from public.merchant_applications
  where id = p_application_id and status = 'pending'
  for update;
  if not found then
    raise exception 'MERCHANT-404: pending application not found';
  end if;

  if p_decision = 'approved' then
    select id into resulting_chain_id
    from public.chains
    where lower(name) = lower(trim(application.chain_name))
    order by id
    limit 1;
    if resulting_chain_id is null then
      insert into public.chains (
        name, website_url, website_verified_at
      ) values (
        trim(application.chain_name),
        application.website_url,
        case when p_website_verified then now() else null end
      )
      returning id into resulting_chain_id;
    elsif application.website_url is not null then
      update public.chains
      set website_url = case
            when p_website_verified and website_verified_at is null
              then application.website_url
            else coalesce(website_url, application.website_url)
          end,
          website_verified_at = case
            when p_website_verified and website_verified_at is null then now()
            else website_verified_at
          end
      where id = resulting_chain_id;
    end if;

    insert into public.stores (
      chain_id, name, address, location, category, website_url,
      website_verified_at
    ) values (
      resulting_chain_id,
      application.store_name,
      application.store_address,
      application.location,
      application.category,
      application.website_url,
      case when p_website_verified then now() else null end
    )
    returning id into resulting_store_id;
  end if;

  update public.merchant_applications
  set status = p_decision,
      store_id = resulting_store_id,
      website_verified_at = case
        when p_decision = 'approved'
          and p_website_verified
          and website_url is not null then now()
        else null
      end,
      review_note = p_review_note,
      reviewed_at = now()
  where id = p_application_id;

  return resulting_store_id;
end;
$$;
