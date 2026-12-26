-- Email-based Admin Access Control, Affiliate Link Management, Item Visibility,
-- Chain Kill-Switch Controls, and Admin Audit Logging.

create table if not exists public.admin_users (
  email text primary key
    check (email = lower(trim(email)) and position('@' in email) > 1 and length(email) <= 254),
  role text not null default 'admin'
    check (role in ('primary_admin', 'admin')),
  added_by text,
  created_at timestamptz not null default now()
);

alter table public.admin_users enable row level security;
revoke all on public.admin_users from public, anon, authenticated;
grant all on public.admin_users to service_role;

-- Bootstrap primary administrator email.
insert into public.admin_users (email, role, added_by)
values ('rarespin2020@gmail.com', 'primary_admin', 'bootstrap')
on conflict (email) do update set role = 'primary_admin';

create table if not exists public.admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_email text not null,
  action text not null check (length(trim(action)) between 1 and 80),
  target_type text not null check (length(trim(target_type)) between 1 and 40),
  target_id text,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now()
);

create index if not exists admin_audit_log_created_at_idx
  on public.admin_audit_log (created_at desc);

alter table public.admin_audit_log enable row level security;
revoke all on public.admin_audit_log from public, anon, authenticated;
grant all on public.admin_audit_log to service_role;

-- Helper: resolves the caller's normalized email from JWT claims.
create or replace function public.current_actor_email()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select nullif(lower(trim(coalesce(
    auth.jwt()->>'email',
    auth.jwt()->'user_metadata'->>'email',
    ''
  ))), '');
$$;

-- Helper: true when caller is service_role, JWT app_metadata.role = 'admin',
-- or authenticated with an email listed in public.admin_users.
create or replace function public.is_admin_user()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(auth.jwt()->>'role', '') = 'service_role'
      or coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin'
      or exists (
        select 1
        from public.admin_users a
        where a.email = public.current_actor_email()
      );
$$;

create or replace function public.is_primary_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(auth.jwt()->>'role', '') = 'service_role'
      or exists (
        select 1
        from public.admin_users a
        where a.email = public.current_actor_email()
          and a.role = 'primary_admin'
      );
$$;

-- Public-safe RPC so the app can check whether the signed-in user is an admin.
create or replace function public.my_admin_status()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'is_admin', public.is_admin_user(),
    'is_primary_admin', public.is_primary_admin(),
    'email', public.current_actor_email()
  );
$$;

revoke all on function public.my_admin_status() from public;
grant execute on function public.my_admin_status() to anon, authenticated, service_role;

-- Affiliate links and admin visibility / featuring controls.
alter table public.promotions
  add column if not exists affiliate_url text
    check (affiliate_url is null or affiliate_url ~ '^https://'),
  add column if not exists affiliate_network text
    check (affiliate_network is null or length(trim(affiliate_network)) between 1 and 80),
  add column if not exists is_featured boolean not null default false,
  add column if not exists is_hidden boolean not null default false,
  add column if not exists admin_note text
    check (admin_note is null or length(admin_note) <= 500);

alter table public.chains
  add column if not exists affiliate_url_template text
    check (affiliate_url_template is null or affiliate_url_template ~ '^https://'),
  add column if not exists affiliate_network text
    check (affiliate_network is null or length(trim(affiliate_network)) between 1 and 80);

-- Rebuild active_promotions & store_promo_counts to exclude hidden items and
-- surface effective affiliate links + featured status.
drop materialized view if exists public.store_promo_counts;
drop materialized view if exists public.active_promotions;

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
  coalesce(
    p.affiliate_url,
    case
      when c.affiliate_url_template is not null and p.source_url is not null
      then replace(c.affiliate_url_template, '{url}', p.source_url)
      else null
    end
  ) as affiliate_url,
  coalesce(p.affiliate_network, c.affiliate_network) as affiliate_network,
  p.is_featured,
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
  and not p.is_hidden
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

-- Helper to append an audit log record.
create or replace function public.log_admin_action(
  p_action text,
  p_target_type text,
  p_target_id text,
  p_details jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.admin_audit_log (
    actor_email, action, target_type, target_id, details
  ) values (
    coalesce(public.current_actor_email(), 'service_role'),
    p_action,
    p_target_type,
    p_target_id,
    coalesce(p_details, '{}'::jsonb)
  );
end;
$$;

-- Admin-only: manage admin emails (Primary Admin only for add/remove).
create or replace function public.admin_list_admins()
returns table (
  email text,
  role text,
  added_by text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  return query
    select a.email, a.role, a.added_by, a.created_at
    from public.admin_users a
    order by (a.role = 'primary_admin') desc, a.created_at asc;
end;
$$;

create or replace function public.admin_add_admin(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
begin
  if not public.is_primary_admin() then
    raise exception 'ADMIN-403: primary administrator access required';
  end if;
  if v_email = '' or position('@' in v_email) <= 1 or length(v_email) > 254 then
    raise exception 'ADMIN-400: enter a valid email address';
  end if;

  insert into public.admin_users (email, role, added_by)
  values (v_email, 'admin', coalesce(public.current_actor_email(), 'service_role'))
  on conflict (email) do nothing;

  perform public.log_admin_action('add_admin', 'admin_user', v_email, '{}'::jsonb);
  return jsonb_build_object('email', v_email, 'role', 'admin');
end;
$$;

create or replace function public.admin_remove_admin(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_role text;
begin
  if not public.is_primary_admin() then
    raise exception 'ADMIN-403: primary administrator access required';
  end if;
  select role into v_role from public.admin_users where email = v_email;
  if v_role is null then
    raise exception 'ADMIN-404: admin email not found';
  end if;
  if v_role = 'primary_admin' then
    raise exception 'ADMIN-409: primary administrator cannot be removed';
  end if;

  delete from public.admin_users where email = v_email;
  perform public.log_admin_action('remove_admin', 'admin_user', v_email, '{}'::jsonb);
  return jsonb_build_object('removed', v_email);
end;
$$;

-- Admin-only: KPI dashboard stats.
create or replace function public.admin_get_dashboard_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  return jsonb_build_object(
    'active_promotions', (select count(*) from public.promotions where status = 'active' and not is_hidden),
    'hidden_promotions', (select count(*) from public.promotions where is_hidden),
    'featured_promotions', (select count(*) from public.promotions where is_featured and status = 'active' and not is_hidden),
    'review_queue', (select count(*) from public.promotions where status = 'review'),
    'affiliate_promotions', (select count(*) from public.promotions where affiliate_url is not null),
    'enabled_chains', (select count(*) from public.chains where enabled),
    'disabled_chains', (select count(*) from public.chains where not enabled),
    'open_reports', (select count(*) from public.reports),
    'demand_areas', (select count(*) from public.demand_areas),
    'admin_count', (select count(*) from public.admin_users)
  );
end;
$$;

-- Admin-only: list all promotions across statuses & visibility states.
create or replace function public.admin_list_promotions(
  p_search text default null,
  p_status text default null,
  p_limit integer default 60
)
returns table (
  id uuid,
  title text,
  product_name text,
  chain_id uuid,
  chain_name text,
  store_name text,
  promo_price numeric,
  regular_price numeric,
  currency text,
  discount_pct numeric,
  status text,
  is_hidden boolean,
  is_featured boolean,
  source_url text,
  affiliate_url text,
  affiliate_network text,
  admin_note text,
  valid_to date,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_search text := nullif(trim(coalesce(p_search, '')), '');
  v_status text := nullif(trim(coalesce(p_status, '')), '');
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  return query
    select
      p.id,
      p.title,
      coalesce(p.product_name, p.product) as product_name,
      p.chain_id,
      c.name as chain_name,
      s.name as store_name,
      p.promo_price,
      p.regular_price,
      p.currency,
      p.discount_pct,
      p.status,
      p.is_hidden,
      p.is_featured,
      p.source_url,
      p.affiliate_url,
      p.affiliate_network,
      p.admin_note,
      p.valid_to,
      p.created_at
    from public.promotions p
    left join public.chains c on c.id = p.chain_id
    left join public.stores s on s.id = p.store_id
    where (
      v_status is null
      or (v_status = 'hidden' and p.is_hidden)
      or (v_status = 'featured' and p.is_featured)
      or (v_status = 'affiliate' and p.affiliate_url is not null)
      or (v_status in ('active', 'review', 'expired', 'rejected') and p.status = v_status)
    )
      and (
        v_search is null
        or concat_ws(' ', p.title, p.product_name, p.product, c.name, s.name)
           ilike '%' || v_search || '%'
      )
    order by p.is_featured desc, p.created_at desc
    limit least(greatest(coalesce(p_limit, 60), 1), 200);
end;
$$;

-- Admin-only: modify visibility, status, featured flag, and internal note.
create or replace function public.admin_set_promotion_visibility(
  p_promotion_id uuid,
  p_is_hidden boolean default null,
  p_status text default null,
  p_is_featured boolean default null,
  p_admin_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_promo public.promotions%rowtype;
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  if p_status is not null and p_status not in ('active', 'review', 'expired', 'rejected') then
    raise exception 'ADMIN-400: invalid promotion status';
  end if;

  update public.promotions
  set is_hidden = coalesce(p_is_hidden, is_hidden),
      status = coalesce(p_status, status),
      is_featured = coalesce(p_is_featured, is_featured),
      admin_note = case
        when p_admin_note is null then admin_note
        else nullif(trim(p_admin_note), '')
      end,
      last_verified_at = now()
  where id = p_promotion_id
  returning * into v_promo;

  if not found then
    raise exception 'ADMIN-404: promotion not found';
  end if;

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;
  perform public.log_admin_action(
    'set_promotion_visibility',
    'promotion',
    p_promotion_id::text,
    jsonb_build_object(
      'is_hidden', v_promo.is_hidden,
      'status', v_promo.status,
      'is_featured', v_promo.is_featured
    )
  );

  return jsonb_build_object(
    'id', v_promo.id,
    'is_hidden', v_promo.is_hidden,
    'status', v_promo.status,
    'is_featured', v_promo.is_featured
  );
end;
$$;

-- Admin-only: set or clear an affiliate link on a promotion.
create or replace function public.admin_set_promotion_affiliate(
  p_promotion_id uuid,
  p_affiliate_url text default null,
  p_affiliate_network text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url text := nullif(trim(coalesce(p_affiliate_url, '')), '');
  v_network text := nullif(trim(coalesce(p_affiliate_network, '')), '');
  v_promo public.promotions%rowtype;
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  if v_url is not null and v_url !~ '^https://' then
    raise exception 'ADMIN-400: affiliate_url must start with https://';
  end if;

  update public.promotions
  set affiliate_url = v_url,
      affiliate_network = v_network
  where id = p_promotion_id
  returning * into v_promo;

  if not found then
    raise exception 'ADMIN-404: promotion not found';
  end if;

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;
  perform public.log_admin_action(
    'set_promotion_affiliate',
    'promotion',
    p_promotion_id::text,
    jsonb_build_object('affiliate_url', v_url, 'affiliate_network', v_network)
  );

  return jsonb_build_object(
    'id', v_promo.id,
    'affiliate_url', v_promo.affiliate_url,
    'affiliate_network', v_promo.affiliate_network
  );
end;
$$;

-- Admin-only: list all chains (enabled + disabled) with affiliate templates.
create or replace function public.admin_list_chains()
returns table (
  id uuid,
  name text,
  enabled boolean,
  affiliate_url_template text,
  affiliate_network text,
  store_count bigint,
  active_promo_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  return query
    select
      c.id,
      c.name,
      c.enabled,
      c.affiliate_url_template,
      c.affiliate_network,
      (select count(*) from public.stores s where s.chain_id = c.id) as store_count,
      (select count(*) from public.promotions p
       where p.chain_id = c.id and p.status = 'active' and not p.is_hidden) as active_promo_count
    from public.chains c
    order by c.enabled desc, c.name asc;
end;
$$;

-- Admin-only: toggle chain visibility (kill switch) and affiliate template.
create or replace function public.admin_update_chain(
  p_chain_id uuid,
  p_enabled boolean default null,
  p_affiliate_url_template text default null,
  p_affiliate_network text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tpl text := case
    when p_affiliate_url_template is null then null
    else nullif(trim(p_affiliate_url_template), '')
  end;
  v_net text := case
    when p_affiliate_network is null then null
    else nullif(trim(p_affiliate_network), '')
  end;
  v_chain public.chains%rowtype;
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  if v_tpl is not null and v_tpl !~ '^https://' then
    raise exception 'ADMIN-400: affiliate_url_template must start with https://';
  end if;

  update public.chains
  set enabled = coalesce(p_enabled, enabled),
      affiliate_url_template = case
        when p_affiliate_url_template is null then affiliate_url_template
        else v_tpl
      end,
      affiliate_network = case
        when p_affiliate_network is null then affiliate_network
        else v_net
      end
  where id = p_chain_id
  returning * into v_chain;

  if not found then
    raise exception 'ADMIN-404: chain not found';
  end if;

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;
  perform public.log_admin_action(
    'update_chain',
    'chain',
    p_chain_id::text,
    jsonb_build_object(
      'enabled', v_chain.enabled,
      'affiliate_url_template', v_chain.affiliate_url_template,
      'affiliate_network', v_chain.affiliate_network
    )
  );

  return jsonb_build_object(
    'id', v_chain.id,
    'name', v_chain.name,
    'enabled', v_chain.enabled,
    'affiliate_url_template', v_chain.affiliate_url_template,
    'affiliate_network', v_chain.affiliate_network
  );
end;
$$;

-- Admin-only: read recent audit log entries.
create or replace function public.admin_list_audit_log(p_limit integer default 50)
returns table (
  id uuid,
  actor_email text,
  action text,
  target_type text,
  target_id text,
  details jsonb,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  return query
    select l.id, l.actor_email, l.action, l.target_type, l.target_id, l.details, l.created_at
    from public.admin_audit_log l
    order by l.created_at desc
    limit least(greatest(coalesce(p_limit, 50), 1), 200);
end;
$$;

-- Grant execute on admin RPCs to authenticated & service_role (each enforces is_admin_user()).
revoke all on function public.admin_list_admins() from public, anon;
grant execute on function public.admin_list_admins() to authenticated, service_role;

revoke all on function public.admin_add_admin(text) from public, anon;
grant execute on function public.admin_add_admin(text) to authenticated, service_role;

revoke all on function public.admin_remove_admin(text) from public, anon;
grant execute on function public.admin_remove_admin(text) to authenticated, service_role;

revoke all on function public.admin_get_dashboard_stats() from public, anon;
grant execute on function public.admin_get_dashboard_stats() to authenticated, service_role;

revoke all on function public.admin_list_promotions(text, text, integer) from public, anon;
grant execute on function public.admin_list_promotions(text, text, integer) to authenticated, service_role;

revoke all on function public.admin_set_promotion_visibility(uuid, boolean, text, boolean, text) from public, anon;
grant execute on function public.admin_set_promotion_visibility(uuid, boolean, text, boolean, text) to authenticated, service_role;

revoke all on function public.admin_set_promotion_affiliate(uuid, text, text) from public, anon;
grant execute on function public.admin_set_promotion_affiliate(uuid, text, text) to authenticated, service_role;

revoke all on function public.admin_list_chains() from public, anon;
grant execute on function public.admin_list_chains() to authenticated, service_role;

revoke all on function public.admin_update_chain(uuid, boolean, text, text) from public, anon;
grant execute on function public.admin_update_chain(uuid, boolean, text, text) to authenticated, service_role;

revoke all on function public.admin_list_audit_log(integer) from public, anon;
grant execute on function public.admin_list_audit_log(integer) to authenticated, service_role;

-- Allow email-based admins to also call takedown_chain and review_ingested_promotion.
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
  if not public.is_admin_user() then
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
  perform public.log_admin_action(
    'takedown_chain',
    'chain',
    p_chain_id::text,
    jsonb_build_object('reason', p_reason, 'expired_promotions', v_expired)
  );

  return jsonb_build_object(
    'chain_id', p_chain_id,
    'enabled', false,
    'expired_promotions', v_expired
  );
end;
$$;
