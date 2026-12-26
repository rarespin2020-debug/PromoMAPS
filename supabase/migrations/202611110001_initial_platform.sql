create schema if not exists extensions;
create extension if not exists postgis with schema extensions;

create table public.promotions (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 1 and 300),
  description text check (description is null or length(description) <= 4000),
  product text check (product is null or length(product) <= 1000),
  discount text check (discount is null or length(discount) <= 500),
  valid_from date,
  valid_to date,
  terms text check (terms is null or length(terms) <= 4000),
  latitude double precision check (latitude between -90 and 90),
  longitude double precision check (longitude between -180 and 180),
  location extensions.geography(point, 4326)
    generated always as (
      case
        when latitude is null or longitude is null then null
        else extensions.st_setsrid(
          extensions.st_makepoint(longitude, latitude), 4326
        )::extensions.geography
      end
    ) stored,
  confidence double precision not null default 1
    check (confidence between 0 and 1),
  source_url text,
  created_at timestamptz not null default now(),
  check ((latitude is null) = (longitude is null)),
  check (valid_from is null or valid_to is null or valid_from <= valid_to)
);

create index promotions_location_gix
  on public.promotions using gist (location);
create index promotions_created_at_idx on public.promotions (created_at desc);

create table public.watchlists (
  user_id uuid primary key references auth.users(id) on delete cascade,
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  radius_km double precision not null check (radius_km >= 0 and radius_km <= 500),
  location extensions.geography(point, 4326)
    generated always as (
      extensions.st_setsrid(
        extensions.st_makepoint(longitude, latitude), 4326
      )::extensions.geography
    ) stored,
  updated_at timestamptz not null default now()
);
create index watchlists_location_gix
  on public.watchlists using gist (location);

create table public.watchlist_terms (
  user_id uuid not null references public.watchlists(user_id) on delete cascade,
  term text not null check (length(trim(term)) between 1 and 100),
  primary key (user_id, term)
);

create table public.device_tokens (
  user_id uuid not null references auth.users(id) on delete cascade,
  platform text not null check (platform in ('android', 'ios')),
  token text not null check (length(trim(token)) between 1 and 4096),
  updated_at timestamptz not null default now(),
  primary key (user_id, platform),
  unique (token)
);

create table public.push_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  promotion_id uuid not null references public.promotions(id) on delete cascade,
  notification_date date not null,
  status text not null default 'queued'
    check (status in ('queued', 'sending', 'sent', 'failed')),
  created_at timestamptz not null default now(),
  attempted_at timestamptz,
  sent_at timestamptz,
  error_code text,
  unique (user_id, notification_date)
);
create index push_notifications_dispatch_idx
  on public.push_notifications (created_at)
  where status = 'queued';
create index push_notifications_user_attempt_idx
  on public.push_notifications (user_id, attempted_at)
  where attempted_at is not null;

create table public.telemetry_consents (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled_at timestamptz not null default now()
);

create table public.analytics_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  event_name text not null check (
    event_name in ('map_open', 'filter_use', 'promotion_view', 'navigate_tap')
  ),
  occurred_at timestamptz not null default now()
);
create index analytics_events_occurred_at_idx
  on public.analytics_events (occurred_at);

create table public.crash_reports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  error_code text not null check (length(error_code) between 1 and 64),
  error_type text not null check (length(error_type) between 1 and 100),
  app_version text not null check (length(app_version) between 1 and 32),
  occurred_at timestamptz not null default now()
);

create table public.product_feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  message text not null check (length(trim(message)) between 1 and 2000),
  submitted_at timestamptz not null default now()
);

alter table public.promotions enable row level security;
alter table public.watchlists enable row level security;
alter table public.watchlist_terms enable row level security;
alter table public.device_tokens enable row level security;
alter table public.push_notifications enable row level security;
alter table public.telemetry_consents enable row level security;
alter table public.analytics_events enable row level security;
alter table public.crash_reports enable row level security;
alter table public.product_feedback enable row level security;

grant select on public.promotions to authenticated;
grant select, insert, update, delete on public.watchlists to authenticated;
grant select, insert, delete on public.watchlist_terms to authenticated;
grant select, insert, update, delete on public.device_tokens to authenticated;
grant select on public.push_notifications to authenticated;
grant select on public.telemetry_consents to authenticated;
grant insert on public.analytics_events to authenticated;
grant insert on public.crash_reports to authenticated;
grant insert on public.product_feedback to authenticated;
grant all on public.promotions, public.watchlists, public.watchlist_terms,
  public.device_tokens, public.push_notifications, public.telemetry_consents,
  public.analytics_events, public.crash_reports, public.product_feedback
  to service_role;

create policy promotions_read_authenticated
  on public.promotions for select to authenticated using (true);

create policy watchlists_owner_all
  on public.watchlists for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy watchlist_terms_owner_all
  on public.watchlist_terms for all to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.watchlists w where w.user_id = watchlist_terms.user_id
    )
  );

create policy device_tokens_owner_all
  on public.device_tokens for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy push_notifications_owner_read
  on public.push_notifications for select to authenticated
  using (user_id = (select auth.uid()));

create policy telemetry_consents_owner_read
  on public.telemetry_consents for select to authenticated
  using (user_id = (select auth.uid()));

create policy analytics_events_owner_insert_with_consent
  on public.analytics_events for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.telemetry_consents c
      where c.user_id = (select auth.uid())
    )
  );

create policy crash_reports_owner_insert_with_consent
  on public.crash_reports for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.telemetry_consents c
      where c.user_id = (select auth.uid())
    )
  );

create policy product_feedback_owner_insert_with_consent
  on public.product_feedback for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.telemetry_consents c
      where c.user_id = (select auth.uid())
    )
  );

create or replace function public.set_telemetry_consent(p_enabled boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'AUTH-001: authenticated anonymous session required';
  end if;

  if p_enabled then
    insert into public.telemetry_consents(user_id)
    values (v_user_id)
    on conflict (user_id) do nothing;
  else
    delete from public.analytics_events where user_id = v_user_id;
    delete from public.crash_reports where user_id = v_user_id;
    delete from public.product_feedback where user_id = v_user_id;
    delete from public.telemetry_consents where user_id = v_user_id;
  end if;
end;
$$;
revoke all on function public.set_telemetry_consent(boolean) from public;
grant execute on function public.set_telemetry_consent(boolean) to authenticated;

create or replace function public.save_watchlist(
  p_watchwords text[],
  p_latitude double precision,
  p_longitude double precision,
  p_radius_km double precision
)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_term text;
begin
  if v_user_id is null then
    raise exception 'AUTH-001: authenticated anonymous session required';
  end if;
  if p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null or p_longitude not between -180 and 180
     or p_radius_km is null or p_radius_km not between 0 and 500
     or coalesce(array_length(p_watchwords, 1), 0) = 0 then
    raise exception 'WATCH-004: invalid watchlist values';
  end if;

  insert into public.watchlists(user_id, latitude, longitude, radius_km, updated_at)
  values (v_user_id, p_latitude, p_longitude, p_radius_km, now())
  on conflict (user_id) do update set
    latitude = excluded.latitude,
    longitude = excluded.longitude,
    radius_km = excluded.radius_km,
    updated_at = excluded.updated_at;

  delete from public.watchlist_terms where user_id = v_user_id;
  foreach v_term in array p_watchwords loop
    v_term := lower(trim(v_term));
    if length(v_term) not between 1 and 100 then
      raise exception 'WATCH-004: watchwords must have 1-100 characters';
    end if;
    insert into public.watchlist_terms(user_id, term)
    values (v_user_id, v_term)
    on conflict do nothing;
  end loop;
end;
$$;
revoke all on function public.save_watchlist(text[], double precision, double precision, double precision) from public;
grant execute on function public.save_watchlist(text[], double precision, double precision, double precision) to authenticated;

create or replace function public.nearby_promotions(
  center_latitude double precision,
  center_longitude double precision,
  radius_meters double precision
)
returns table (
  id uuid,
  title text,
  description text,
  product text,
  discount text,
  created_at timestamptz,
  valid_to date,
  latitude double precision,
  longitude double precision
)
language sql
stable
security invoker
set search_path = ''
as $$
  select p.id, p.title, p.description, p.product, p.discount, p.created_at,
         p.valid_to, p.latitude, p.longitude
  from public.promotions p
  where radius_meters between 0 and 100000
    and extensions.st_dwithin(
      p.location,
      extensions.st_setsrid(
        extensions.st_makepoint(center_longitude, center_latitude), 4326
      )::extensions.geography,
      radius_meters
    )
  order by p.created_at desc
  limit 500;
$$;
revoke all on function public.nearby_promotions(double precision, double precision, double precision) from public;
grant execute on function public.nearby_promotions(double precision, double precision, double precision) to authenticated;

create or replace function public.queue_promotion_watchlist_pushes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.location is null then
    return new;
  end if;

  insert into public.push_notifications(
    user_id, promotion_id, notification_date, status
  )
  select distinct w.user_id, new.id, (now() at time zone 'UTC')::date, 'queued'
  from public.watchlists w
  join public.watchlist_terms t on t.user_id = w.user_id
  join public.device_tokens d on d.user_id = w.user_id
  where extensions.st_dwithin(new.location, w.location, w.radius_km * 1000)
    and strpos(
      lower(concat_ws(' ', new.title, new.description, new.product,
                      new.discount, new.terms)),
      t.term
    ) > 0
  on conflict (user_id, notification_date) do nothing;

  return new;
end;
$$;

create trigger promotions_queue_watchlist_pushes
after insert on public.promotions
for each row execute function public.queue_promotion_watchlist_pushes();

create or replace function public.claim_push_notifications(p_limit integer default 50)
returns table (
  notification_id uuid,
  user_id uuid,
  device_token text,
  promotion_id uuid,
  title text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_day_start timestamptz :=
    date_trunc('day', now() at time zone 'UTC') at time zone 'UTC';
  v_day_end timestamptz := v_day_start + interval '24 hours';
begin
  update public.push_notifications n
  set status = 'failed', error_code = 'PUSH-007'
  where n.status = 'queued'
    and exists (
      select 1
      from public.push_notifications attempted
      where attempted.user_id = n.user_id
        and attempted.status in ('sending', 'sent', 'failed')
        and attempted.attempted_at >= v_day_start
        and attempted.attempted_at < v_day_end
    );

  return query
  with candidates as (
    select n.id
    from public.push_notifications n
    where n.status = 'queued'
      and exists (
        select 1 from public.device_tokens d where d.user_id = n.user_id
      )
      and not exists (
        select 1
        from public.push_notifications attempted
        where attempted.user_id = n.user_id
          and attempted.status in ('sending', 'sent', 'failed')
          and attempted.attempted_at >= v_day_start
          and attempted.attempted_at < v_day_end
      )
      and not exists (
        select 1
        from public.push_notifications earlier
        where earlier.user_id = n.user_id
          and earlier.status = 'queued'
          and (earlier.created_at, earlier.id) < (n.created_at, n.id)
      )
    order by n.created_at, n.id
    for update skip locked
    limit greatest(1, least(p_limit, 100))
  ),
  claimed as (
    update public.push_notifications n
    set status = 'sending', attempted_at = now()
    from candidates c
    where n.id = c.id
    returning n.id, n.user_id, n.promotion_id
  )
  select c.id, c.user_id, d.token, c.promotion_id, p.title
  from claimed c
  join lateral (
    select d2.token
    from public.device_tokens d2
    where d2.user_id = c.user_id
    order by d2.updated_at desc, d2.platform
    limit 1
  ) d on true
  join public.promotions p on p.id = c.promotion_id;
end;
$$;
revoke all on function public.claim_push_notifications(integer) from public, anon, authenticated;
grant execute on function public.claim_push_notifications(integer) to service_role;

create or replace function public.finish_push_notification(
  p_notification_id uuid,
  p_success boolean,
  p_error_code text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.push_notifications
  set status = case when p_success then 'sent' else 'failed' end,
      sent_at = case when p_success then now() else null end,
      error_code = case when p_success then null else coalesce(p_error_code, 'PUSH-001') end
  where id = p_notification_id and status = 'sending';
  if not found then
    raise exception 'PUSH-002: notification is not in sending state';
  end if;
end;
$$;
revoke all on function public.finish_push_notification(uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.finish_push_notification(uuid, boolean, text) to service_role;
