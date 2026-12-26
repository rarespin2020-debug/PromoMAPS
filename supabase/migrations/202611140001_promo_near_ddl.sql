-- Conformance DDL: kill switch, onboarding/scope/channel columns, app_config,
-- demand_areas, active-set materialized views and dirty-state triggers.
alter table public.chains
  add column enabled boolean not null default true,
  add column onboarding jsonb not null default '{}'::jsonb
    check (jsonb_typeof(onboarding) = 'object');

alter table public.promotions
  add column scope text not null default 'store'
    check (scope in ('chain_wide', 'region', 'store')),
  add column channel text not null default 'in_store'
    check (channel in ('in_store', 'online', 'both')),
  add column scope_store_ids uuid[];

alter table public.reports
  add column note text check (note is null or length(note) <= 2000);

create table public.app_config (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);
insert into public.app_config (key, value) values
  ('max_search_radius_m', '50000'),
  ('min_results_for_widen', '20'),
  ('radius_ladder_m', '[1000, 3000, 10000, 25000, 50000]')
on conflict (key) do nothing;

alter table public.app_config enable row level security;
revoke all on public.app_config from public, anon, authenticated;
grant select on public.app_config to service_role;
grant all on public.app_config to service_role;

create table public.demand_areas (
  cell_id text not null check (cell_id ~ '^-?\d+:-?\d+$'),
  latitude double precision not null,
  longitude double precision not null,
  hits integer not null default 1 check (hits > 0),
  last_seen timestamptz not null default now(),
  created_at timestamptz not null default now(),
  primary key (cell_id)
);
alter table public.demand_areas enable row level security;
revoke all on public.demand_areas from public, anon, authenticated;
grant select on public.demand_areas to service_role;
grant all on public.demand_areas to service_role;

create index if not exists promotions_active_status_idx
  on public.promotions (chain_id, valid_to)
  where status = 'active';
create index if not exists promotions_valid_to_btree_idx
  on public.promotions (valid_to);

create materialized view public.active_promotions as
with reports_agg as (
  select promotion_id, count(distinct user_id) as report_count
  from public.reports
  group by promotion_id
),
chain_reliability as (
  select p.chain_id,
         case
           when count(*) filter (where p.status = 'active') = 0 then 1.0
           else 1.0 - (
             count(*) filter (
               where p.status = 'active'
                 and exists (
                   select 1 from public.reports r
                   where r.promotion_id = p.id
                   limit 1
                 )
             )::float
           ) / (count(*) filter (where p.status = 'active'))
         end as reliability
  from public.promotions p
  group by p.chain_id
)
select
  p.id,
  p.chain_id,
  c.name as chain_name,
  p.store_id,
  s.name as store_name,
  s.address as store_address,
  coalesce(s.location, p.location) as location,
  p.title,
  coalesce(p.product_name, p.product) as product_name,
  p.brand,
  p.category,
  p.promo_price,
  p.regular_price,
  p.currency,
  p.discount_pct,
  p.valid_from,
  p.valid_to,
  p.source_type,
  p.source_url,
  p.last_verified_at,
  p.confidence,
  p.image_url,
  p.channel,
  p.scope,
  p.scope_store_ids,
  p.created_at,
  coalesce(ra.report_count, 0) as report_count,
  coalesce(cr.reliability, 1.0) as chain_reliability
from public.promotions p
join public.chains c on c.id = p.chain_id and c.enabled
left join public.stores s on s.id = p.store_id
left join reports_agg ra on ra.promotion_id = p.id
left join chain_reliability cr on cr.chain_id = p.chain_id
where p.status = 'active'
  and (p.valid_to is null or p.valid_to >= current_date)
  and coalesce(p.last_verified_at, p.created_at) >= now() - interval '7 days'
  and coalesce(ra.report_count, 0) < 3
  and (p.promo_price is null or p.promo_price > 0)
  and (
    p.promo_price is null
    or p.regular_price is null
    or p.promo_price < p.regular_price
  );

create unique index active_promotions_id_idx
  on public.active_promotions (id);
create index active_promotions_location_gix
  on public.active_promotions using gist (location);
create index active_promotions_valid_to_idx
  on public.active_promotions (valid_to);
create index active_promotions_product_idx
  on public.active_promotions (product_name);
create index active_promotions_chain_idx
  on public.active_promotions (chain_id);

drop policy if exists active_promotions_read on public.active_promotions;
-- The view is read through promotions_near (security definer); no direct policy.
revoke all on public.active_promotions from public, anon, authenticated;
grant select on public.active_promotions to service_role;

create materialized view public.store_promo_counts as
select s.id as store_id,
       s.chain_id,
       count(ap.id)::integer as active_count
from public.stores s
join public.chains c on c.id = s.chain_id and c.enabled
left join public.active_promotions ap
  on ap.store_id = s.id
  or (ap.scope = 'chain_wide' and ap.chain_id = s.chain_id)
  or (ap.scope = 'region' and s.id = any(ap.scope_store_ids))
group by s.id, s.chain_id;

create unique index store_promo_counts_store_id_idx
  on public.store_promo_counts (store_id);

revoke all on public.store_promo_counts from public, anon, authenticated;
grant select on public.store_promo_counts to service_role;

create or replace function public.refresh_active_promotions()
returns void
language sql
security definer
set search_path = ''
as $$
  refresh materialized view public.active_promotions;
  refresh materialized view public.store_promo_counts;
$$;
revoke all on function public.refresh_active_promotions()
  from public, anon, authenticated;
grant execute on function public.refresh_active_promotions() to service_role;

create table public.active_promotions_state (
  dirty_at timestamptz
);
insert into public.active_promotions_state values (null);
alter table public.active_promotions_state enable row level security;
revoke all on public.active_promotions_state
  from public, anon, authenticated;
grant all on public.active_promotions_state to service_role;

create or replace function public.mark_active_set_dirty()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.active_promotions_state
  set dirty_at = now()
  where dirty_at is null;
  return null;
end;
$$;

create trigger active_set_dirty_after_promo_change
after insert or update or delete on public.promotions
for statement
execute function public.mark_active_set_dirty();

create trigger active_set_dirty_after_report_change
after insert or update or delete on public.reports
for statement
execute function public.mark_active_set_dirty();

create trigger active_set_dirty_after_chain_toggle
after insert or update on public.chains
for statement
execute function public.mark_active_set_dirty();

