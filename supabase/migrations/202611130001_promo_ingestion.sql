-- PromoMap ingestion worker support.
-- Ingested promotions carry a deterministic dedupe_key and may wait in a
-- 'review' state. The app only reads status = 'active' (RLS), so review rows
-- stay hidden until a reviewer changes their status.

alter table public.promotions
  add column dedupe_key text check (
    dedupe_key is null or dedupe_key ~ '^[a-f0-9]{64}$'
  ),
  add column last_seen_at timestamptz,
  add column source_hash text check (
    source_hash is null or source_hash ~ '^[a-f0-9]{64}$'
  );

alter table public.promotions
  drop constraint promotions_status_check,
  add constraint promotions_status_check check (
    status in ('active', 'review', 'expired', 'rejected')
  );

create unique index promotions_dedupe_key_idx
  on public.promotions (dedupe_key)
  where dedupe_key is not null;

create index promotions_review_queue_idx
  on public.promotions (created_at)
  where status = 'review';

create table public.ingestion_state (
  state_key text primary key check (length(state_key) between 1 and 2048),
  etag text check (etag is null or length(etag) <= 512),
  content_sha256 text check (
    content_sha256 is null or content_sha256 ~ '^[a-f0-9]{64}$'
  ),
  last_status integer check (last_status is null or last_status between 100 and 599),
  last_fetched_at timestamptz,
  updated_at timestamptz not null default now()
);

create table public.ingestion_runs (
  id uuid primary key default gen_random_uuid(),
  chain_slug text not null check (length(trim(chain_slug)) between 1 and 100),
  status text not null default 'running'
    check (status in ('running', 'succeeded', 'partial', 'failed')),
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  report jsonb not null default '{}'::jsonb
    check (jsonb_typeof(report) = 'object'),
  check ((status = 'running') = (completed_at is null))
);

alter table public.ingestion_state enable row level security;
alter table public.ingestion_runs enable row level security;

revoke all on public.ingestion_state, public.ingestion_runs
  from public, anon, authenticated;
grant all on public.ingestion_state, public.ingestion_runs to service_role;


create unique index stores_source_key_idx
  on public.stores (chain_id, source_key)
  where source_key is not null;

create or replace function public.upsert_ingested_stores(
  p_chain_id uuid,
  p_stores jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  saved_count integer := 0;
  store_uuid uuid;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role' then
    raise exception 'INGEST-403: service role required';
  end if;
  if jsonb_typeof(p_stores) <> 'array' then
    raise exception 'INGEST-400: store payload must be an array';
  end if;
  if jsonb_array_length(p_stores) > 500 then
    raise exception 'INGEST-413: write at most 500 stores per batch';
  end if;

  for item in select value from jsonb_array_elements(p_stores)
  loop
    if jsonb_typeof(item) <> 'object'
       or length(trim(coalesce(item->>'name', ''))) not between 1 and 200
       or length(trim(coalesce(item->>'source_key', ''))) not between 1 and 2048
       or coalesce(item->>'category', '') not in (
         'groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other'
       )
       or item->>'location' is null
       or length(item->>'location') > 100 then
      raise exception 'INGEST-400: invalid store row';
    end if;

    insert into public.stores (
      chain_id, name, address, location, opening_hours, category,
      website_url, osm_type, osm_id, location_source, source_attribution,
      source_key, source_updated_at
    ) values (
      p_chain_id,
      trim(item->>'name'),
      nullif(item->>'address', ''),
      (item->>'location')::extensions.geography,
      coalesce((item->>'opening_hours')::jsonb, '{}'::jsonb),
      item->>'category',
      nullif(item->>'website_url', ''),
      nullif(item->>'osm_type', ''),
      nullif(item->>'osm_id', '')::bigint,
      nullif(item->>'location_source', ''),
      nullif(item->>'source_attribution', ''),
      item->>'source_key',
      now()
    )
    on conflict (chain_id, source_key) where source_key is not null
    do update set
      name = excluded.name,
      address = excluded.address,
      location = excluded.location,
      opening_hours = excluded.opening_hours,
      category = excluded.category,
      website_url = coalesce(excluded.website_url, public.stores.website_url),
      source_updated_at = now()
    returning id into store_uuid;
    saved_count := saved_count + 1;
  end loop;

  return jsonb_build_object('written', saved_count);
end;
$$;

revoke all on function public.upsert_ingested_stores(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.upsert_ingested_stores(uuid, jsonb) to service_role;

create or replace function public.ingested_store_ids(
  p_chain_id uuid,
  p_source_keys text[]
)
returns table (source_key text, id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select s.source_key, s.id
  from public.stores s
  where s.chain_id = p_chain_id
    and s.source_key = any(p_source_keys);
$$;

revoke all on function public.ingested_store_ids(uuid, text[])
  from public, anon, authenticated;
grant execute on function public.ingested_store_ids(uuid, text[]) to service_role;

create or replace function public.expire_stale_ingested_promotions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  expired_total integer;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role' then
    raise exception 'INGEST-403: service role required';
  end if;

  update public.promotions p
  set status = 'expired'
  where p.dedupe_key is not null
    and p.status in ('active', 'review')
    and (
      (p.valid_to is not null and p.valid_to < current_date)
      or (
        p.valid_to is null
        and coalesce(p.last_verified_at, p.created_at) < now() - interval '7 days'
      )
    );
  get diagnostics expired_total = row_count;
  return expired_total;
end;
$$;

revoke all on function public.expire_stale_ingested_promotions()
  from public, anon, authenticated;
grant execute on function public.expire_stale_ingested_promotions()
  to service_role;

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
  if jsonb_array_length(p_rows) > 500 then
    raise exception 'INGEST-413: write at most 500 promotions per batch';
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
       or coalesce(item->>'confidence', '') !~ '^(0(\.[0-9]+)?|1(\.0+)?)$' then
      raise exception 'INGEST-400: invalid promotion row';
    end if;




    select s.id, s.chain_id,
           extensions.st_y(s.location::extensions.geometry),
           extensions.st_x(s.location::extensions.geometry)
      into store_row_id, store_chain, store_latitude, store_longitude
    from public.stores s
    where s.id::text = lower(coalesce(item->>'store_id', ''));

    if store_row_id is null or store_chain is distinct from p_chain_id then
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
      last_verified_at, last_seen_at, dedupe_key, source_hash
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
      nullif(item->>'source_hash', '')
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

