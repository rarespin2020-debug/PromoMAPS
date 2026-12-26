-- Launch readiness hardening across Release/Rollback (Section 3), Privacy (Section 5),
-- Abuse/Moderation (Section 4), and Operations Monitoring (Section 9).

-- ============================================================================
-- SECTION 3: Staged Release, Remote Config & Ingestion Run Rollback
-- ============================================================================

alter table public.ingestion_runs
  drop constraint if exists ingestion_runs_status_check,
  add constraint ingestion_runs_status_check check (
    status in ('running', 'succeeded', 'partial', 'failed', 'rolled_back')
  );

alter table public.promotions
  add column if not exists ingestion_run_id uuid
    references public.ingestion_runs(id) on delete set null;

create index if not exists promotions_ingestion_run_idx
  on public.promotions (ingestion_run_id)
  where ingestion_run_id is not null;

insert into public.app_config (key, value) values
  ('min_app_version', '"1.0.0"'::jsonb),
  (
    'feature_flags',
    '{"smart_basket": true, "merchant_portal": true, "watchlist_alerts": true, "satellite_map": true}'::jsonb
  ),
  (
    'maintenance_banner',
    '{"enabled": false, "level": "info", "message": "", "action_url": ""}'::jsonb
  )
on conflict (key) do nothing;

create or replace function public.get_remote_config()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'min_app_version', coalesce(
      (select value #>> '{}' from public.app_config where key = 'min_app_version'),
      '1.0.0'
    ),
    'feature_flags', coalesce(
      (select value from public.app_config where key = 'feature_flags'),
      '{"smart_basket": true, "merchant_portal": true, "watchlist_alerts": true}'::jsonb
    ),
    'maintenance_banner', coalesce(
      (select value from public.app_config where key = 'maintenance_banner'),
      '{"enabled": false, "level": "info", "message": "", "action_url": ""}'::jsonb
    ),
    'disabled_chain_ids', coalesce(
      (select jsonb_agg(c.id order by c.name) from public.chains c where not c.enabled),
      '[]'::jsonb
    ),
    'max_search_radius_m', coalesce(
      (select (value #>> '{}')::integer from public.app_config where key = 'max_search_radius_m'),
      50000
    ),
    'updated_at', now()
  );
$$;

revoke all on function public.get_remote_config() from public;
grant execute on function public.get_remote_config() to anon, authenticated, service_role;

create or replace function public.admin_set_remote_config(
  p_min_app_version text default null,
  p_feature_flags jsonb default null,
  p_maintenance_banner jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor text := coalesce(public.current_actor_email(), 'service_role');
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;

  if p_min_app_version is not null then
    if trim(p_min_app_version) !~ '^[0-9]+\.[0-9]+\.[0-9]+$' then
      raise exception 'CONFIG-400: min_app_version must use major.minor.patch';
    end if;
    insert into public.app_config (key, value, updated_at)
    values ('min_app_version', to_jsonb(trim(p_min_app_version)), now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
  end if;

  if p_feature_flags is not null then
    if jsonb_typeof(p_feature_flags) <> 'object' then
      raise exception 'CONFIG-400: feature_flags must be a JSON object';
    end if;
    insert into public.app_config (key, value, updated_at)
    values ('feature_flags', p_feature_flags, now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
  end if;

  if p_maintenance_banner is not null then
    if jsonb_typeof(p_maintenance_banner) <> 'object' then
      raise exception 'CONFIG-400: maintenance_banner must be a JSON object';
    end if;
    insert into public.app_config (key, value, updated_at)
    values ('maintenance_banner', p_maintenance_banner, now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
  end if;

  insert into public.admin_audit_log (actor_email, action, target_type, target_id, details)
  values (
    v_actor,
    'set_remote_config',
    'app_config',
    'remote_config',
    jsonb_build_object(
      'min_app_version', p_min_app_version,
      'feature_flags', p_feature_flags,
      'maintenance_banner', p_maintenance_banner
    )
  );

  return public.get_remote_config();
end;
$$;

revoke all on function public.admin_set_remote_config(text, jsonb, jsonb)
  from public, anon, authenticated;
grant execute on function public.admin_set_remote_config(text, jsonb, jsonb)
  to authenticated, service_role;

-- Track ingestion_run_id on every inserted or touched batch promotion row.
drop function if exists public.upsert_ingested_promotions(uuid, jsonb);

create or replace function public.upsert_ingested_promotions(
  p_chain_id uuid,
  p_rows jsonb,
  p_run_id uuid default null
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
  v_row_run_id uuid;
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

    v_row_run_id := coalesce(
      p_run_id,
      nullif(item->>'ingestion_run_id', '')::uuid
    );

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
            source_hash = nullif(item->>'source_hash', ''),
            ingestion_run_id = coalesce(v_row_run_id, existing.ingestion_run_id)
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
      image_url, scope, channel, ingestion_run_id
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
      coalesce(item->>'channel', 'in_store'),
      v_row_run_id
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

revoke all on function public.upsert_ingested_promotions(uuid, jsonb, uuid)
  from public, anon, authenticated;
grant execute on function public.upsert_ingested_promotions(uuid, jsonb, uuid)
  to service_role;

-- ============================================================================
-- SECTION 4: Abuse, Reputation Weighting, Brigade Detection & Moderation Log
-- ============================================================================

create table if not exists public.reporter_reputation (
  user_id uuid primary key references auth.users(id) on delete cascade,
  accurate_reports integer not null default 0 check (accurate_reports >= 0),
  rejected_reports integer not null default 0 check (rejected_reports >= 0),
  trust_weight numeric(4, 2) not null default 1.00
    check (trust_weight between 0.25 and 2.50),
  brigade_flagged boolean not null default false,
  updated_at timestamptz not null default now()
);

alter table public.reporter_reputation enable row level security;
revoke all on public.reporter_reputation from public, anon, authenticated;
grant all on public.reporter_reputation to service_role;

create table if not exists public.moderation_log (
  id uuid primary key default gen_random_uuid(),
  promotion_id uuid references public.promotions(id) on delete set null,
  actor_user_id uuid,
  action text not null check (
    action in (
      'report_submitted',
      'auto_hidden_for_review',
      'brigade_suspected',
      'appeal_submitted',
      'approved_after_review',
      'rejected_after_review',
      'run_rolled_back'
    )
  ),
  reason text,
  note text check (note is null or length(note) <= 2000),
  sla_due_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists moderation_log_created_at_idx
  on public.moderation_log (created_at desc);
create index if not exists moderation_log_promotion_idx
  on public.moderation_log (promotion_id, created_at desc);

alter table public.moderation_log enable row level security;
revoke all on public.moderation_log from public, anon, authenticated;
grant all on public.moderation_log to service_role;

alter table public.reports
  add column if not exists weight numeric(4, 2) not null default 1.00
    check (weight between 0.25 and 2.50);

-- Weighted auto-hide & brigade logging (replaces raw count=3 trigger without weakening protections).
create or replace function public.auto_hide_reported_promotion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_weighted_sum numeric;
  v_recent_burst integer;
begin
  -- Dedup per-user contribution to the promotion's weighted score.
  select coalesce(sum(user_weight), 0)
    into v_weighted_sum
  from (
    select max(r.weight) as user_weight
    from public.reports r
    where r.promotion_id = new.promotion_id
    group by r.user_id
  ) deduped;

  select count(distinct r.user_id)::integer
    into v_recent_burst
  from public.reports r
  where r.promotion_id = new.promotion_id
    and r.created_at > now() - interval '10 minutes';

  if v_recent_burst >= 5 then
    insert into public.reporter_reputation (user_id, brigade_flagged, updated_at)
    values (new.user_id, true, now())
    on conflict (user_id) do update
      set brigade_flagged = true, updated_at = now();

    insert into public.moderation_log (
      promotion_id, actor_user_id, action, reason, note, sla_due_at
    ) values (
      new.promotion_id,
      new.user_id,
      'brigade_suspected',
      new.reason,
      'Burst >= 5 distinct reporters in 10 minutes; flagged for human review without auto-ban.',
      now() + interval '24 hours'
    );
  end if;

  if v_weighted_sum >= 3.0 then
    update public.promotions
    set status = 'review'
    where id = new.promotion_id
      and status = 'active';
    if found then
      insert into public.moderation_log (
        promotion_id, actor_user_id, action, reason, note, sla_due_at
      ) values (
        new.promotion_id,
        new.user_id,
        'auto_hidden_for_review',
        new.reason,
        'Hidden pending 24h human review (weighted score >= 3.0).',
        now() + interval '24 hours'
      );
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.submit_promotion_report(
  p_promotion_id uuid,
  p_reason text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_weight numeric(4, 2) := 1.00;
  v_report_id uuid;
begin
  if v_user_id is null then
    raise exception 'AUTH-001: sign in required to report a promotion';
  end if;
  if coalesce(auth.jwt()->>'is_anonymous', 'false') = 'true' then
    raise exception 'AUTH-001: email sign-in required to report a promotion';
  end if;
  if coalesce(p_reason, '') not in ('wrong_price', 'expired', 'wrong_store', 'other') then
    raise exception 'REPORT-400: unsupported report reason';
  end if;

  select coalesce(rr.trust_weight, 1.00)
    into v_weight
  from public.reporter_reputation rr
  where rr.user_id = v_user_id;
  v_weight := coalesce(v_weight, 1.00);

  insert into public.reports (promotion_id, user_id, reason, note, weight)
  values (
    p_promotion_id,
    v_user_id,
    p_reason,
    nullif(trim(coalesce(p_note, '')), ''),
    v_weight
  )
  returning id into v_report_id;

  insert into public.moderation_log (
    promotion_id, actor_user_id, action, reason, note
  ) values (
    p_promotion_id,
    v_user_id,
    'report_submitted',
    p_reason,
    nullif(trim(coalesce(p_note, '')), '')
  );

  return jsonb_build_object(
    'report_id', v_report_id,
    'promotion_id', p_promotion_id,
    'weight', v_weight
  );
end;
$$;

revoke all on function public.submit_promotion_report(uuid, text, text)
  from public, anon;
grant execute on function public.submit_promotion_report(uuid, text, text)
  to authenticated, service_role;

create or replace function public.submit_moderation_appeal(
  p_promotion_id uuid,
  p_note text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_log_id uuid;
begin
  if v_user_id is null and not public.is_admin_user() then
    raise exception 'AUTH-001: sign in required to submit an appeal';
  end if;
  if length(trim(coalesce(p_note, ''))) < 5 then
    raise exception 'APPEAL-400: appeal note must describe the correction';
  end if;

  insert into public.moderation_log (
    promotion_id, actor_user_id, action, reason, note, sla_due_at
  ) values (
    p_promotion_id,
    v_user_id,
    'appeal_submitted',
    'correction_appeal',
    left(trim(p_note), 2000),
    now() + interval '24 hours'
  )
  returning id into v_log_id;

  return v_log_id;
end;
$$;

revoke all on function public.submit_moderation_appeal(uuid, text)
  from public, anon;
grant execute on function public.submit_moderation_appeal(uuid, text)
  to authenticated, service_role;

create or replace function public.admin_resolve_report_appeal(
  p_promotion_id uuid,
  p_decision text,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_action text;
  v_reporter uuid;
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;
  if p_decision not in ('approve_promotion', 'reject_promotion') then
    raise exception 'MOD-400: decision must be approve_promotion or reject_promotion';
  end if;

  if p_decision = 'approve_promotion' then
    update public.promotions
    set status = 'active', is_hidden = false, admin_note = null, last_verified_at = now()
    where id = p_promotion_id;
    v_action := 'approved_after_review';

    for v_reporter in select distinct user_id from public.reports where promotion_id = p_promotion_id
    loop
      insert into public.reporter_reputation (user_id, rejected_reports, trust_weight, updated_at)
      values (v_reporter, 1, 0.75, now())
      on conflict (user_id) do update
        set rejected_reports = public.reporter_reputation.rejected_reports + 1,
            trust_weight = greatest(0.25, public.reporter_reputation.trust_weight - 0.15),
            updated_at = now();
    end loop;
  else
    update public.promotions
    set status = 'rejected', is_hidden = true, admin_note = left(coalesce(p_note, 'Rejected via moderation review'), 500)
    where id = p_promotion_id;
    v_action := 'rejected_after_review';

    for v_reporter in select distinct user_id from public.reports where promotion_id = p_promotion_id
    loop
      insert into public.reporter_reputation (user_id, accurate_reports, trust_weight, updated_at)
      values (v_reporter, 1, 1.25, now())
      on conflict (user_id) do update
        set accurate_reports = public.reporter_reputation.accurate_reports + 1,
            trust_weight = least(2.50, public.reporter_reputation.trust_weight + 0.15),
            updated_at = now();
    end loop;
  end if;

  insert into public.moderation_log (
    promotion_id, actor_user_id, action, reason, note
  ) values (
    p_promotion_id,
    auth.uid(),
    v_action,
    p_decision,
    nullif(trim(coalesce(p_note, '')), '')
  );

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;

  return jsonb_build_object(
    'promotion_id', p_promotion_id,
    'action', v_action
  );
end;
$$;

revoke all on function public.admin_resolve_report_appeal(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.admin_resolve_report_appeal(uuid, text, text)
  to authenticated, service_role;

create or replace function public.export_moderation_log(p_limit integer default 200)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;

  return coalesce(
    (
      select jsonb_agg(row_to_json(t))
      from (
        select m.id, m.promotion_id, m.actor_user_id, m.action,
               m.reason, m.note, m.sla_due_at, m.created_at
        from public.moderation_log m
        order by m.created_at desc
        limit greatest(1, least(coalesce(p_limit, 200), 1000))
      ) t
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.export_moderation_log(integer)
  from public, anon, authenticated;
grant execute on function public.export_moderation_log(integer)
  to authenticated, service_role;

create or replace function public.rollback_ingestion_run(
  p_run_id uuid,
  p_reason text default 'manual_rollback'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_affected integer := 0;
  v_reason text := left(coalesce(nullif(trim(p_reason), ''), 'manual_rollback'), 300);
  v_actor text := coalesce(public.current_actor_email(), 'service_role');
begin
  if not public.is_admin_user() then
    raise exception 'INGEST-403: administrator or service role required';
  end if;

  update public.promotions
  set status = 'expired',
      is_hidden = true,
      admin_note = v_reason
  where ingestion_run_id = p_run_id
    and status in ('active', 'review');
  get diagnostics v_affected = row_count;

  update public.ingestion_runs
  set status = 'rolled_back',
      completed_at = coalesce(completed_at, now()),
      report = coalesce(report, '{}'::jsonb) || jsonb_build_object(
        'rolled_back_at', now(),
        'rollback_reason', v_reason,
        'rolled_back_promotions', v_affected
      )
  where id = p_run_id;

  insert into public.admin_audit_log (actor_email, action, target_type, target_id, details)
  values (
    v_actor,
    'rollback_ingestion_run',
    'ingestion_run',
    p_run_id::text,
    jsonb_build_object('affected_promotions', v_affected, 'reason', v_reason)
  );

  insert into public.moderation_log (action, reason, note)
  values (
    'run_rolled_back',
    v_reason,
    'Rolled back ingestion run ' || p_run_id::text || ' (' || v_affected || ' promotions)'
  );

  perform public.refresh_active_promotions();
  update public.active_promotions_state set dirty_at = null;

  return jsonb_build_object(
    'run_id', p_run_id,
    'status', 'rolled_back',
    'affected_promotions', v_affected
  );
end;
$$;

revoke all on function public.rollback_ingestion_run(uuid, text)
  from public, anon, authenticated;
grant execute on function public.rollback_ingestion_run(uuid, text)
  to authenticated, service_role;

-- ============================================================================
-- SECTION 5: Complete Account Deletion & GDPR JSON Data Export
-- ============================================================================

create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'AUTH-001: authenticated session required';
  end if;

  delete from public.saved_promotions where user_id = v_user_id;
  delete from public.saved_stores where user_id = v_user_id;
  delete from public.watchlist_terms where user_id = v_user_id;
  delete from public.watchlists where user_id = v_user_id;
  delete from public.device_tokens where user_id = v_user_id;
  delete from public.push_notifications where user_id = v_user_id;
  delete from public.telemetry_consents where user_id = v_user_id;
  delete from public.analytics_events where user_id = v_user_id;
  delete from public.crash_reports where user_id = v_user_id;
  delete from public.product_feedback where user_id = v_user_id;
  delete from public.reports where user_id = v_user_id;
  delete from public.reporter_reputation where user_id = v_user_id;
  update public.moderation_log
     set actor_user_id = null
   where actor_user_id = v_user_id;

  delete from auth.users where id = v_user_id;
end;
$$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

create or replace function public.export_my_data()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'AUTH-001: authenticated session required';
  end if;

  return jsonb_build_object(
    'exported_at', now(),
    'user_id', v_user_id,
    'email', nullif(public.current_actor_email(), ''),
    'telemetry_consent_enabled', exists(
      select 1 from public.telemetry_consents tc where tc.user_id = v_user_id
    ),
    'saved_promotions', coalesce(
      (
        select jsonb_agg(jsonb_build_object(
          'promotion_id', sp.promotion_id,
          'saved_at', sp.created_at
        ))
        from public.saved_promotions sp
        where sp.user_id = v_user_id
      ),
      '[]'::jsonb
    ),
    'watchlist', (
      select jsonb_build_object(
        'radius_km', w.radius_km,
        'grid_latitude', round(w.latitude::numeric, 2),
        'grid_longitude', round(w.longitude::numeric, 2),
        'updated_at', w.updated_at,
        'terms', coalesce(
          (select jsonb_agg(wt.term order by wt.term)
           from public.watchlist_terms wt where wt.user_id = v_user_id),
          '[]'::jsonb
        )
      )
      from public.watchlists w
      where w.user_id = v_user_id
    ),
    'reports', coalesce(
      (
        select jsonb_agg(jsonb_build_object(
          'id', r.id,
          'promotion_id', r.promotion_id,
          'reason', r.reason,
          'note', r.note,
          'created_at', r.created_at
        ) order by r.created_at desc)
        from public.reports r
        where r.user_id = v_user_id
      ),
      '[]'::jsonb
    ),
    'feedback', coalesce(
      (
        select jsonb_agg(jsonb_build_object(
          'id', pf.id,
          'message', pf.message,
          'submitted_at', pf.submitted_at
        ) order by pf.submitted_at desc)
        from public.product_feedback pf
        where pf.user_id = v_user_id
      ),
      '[]'::jsonb
    ),
    'push_devices', coalesce(
      (
        select jsonb_agg(jsonb_build_object(
          'platform', dt.platform,
          'token_last4', right(dt.token, 4),
          'updated_at', dt.updated_at
        ))
        from public.device_tokens dt
        where dt.user_id = v_user_id
      ),
      '[]'::jsonb
    )
  );
end;
$$;

revoke all on function public.export_my_data() from public, anon;
grant execute on function public.export_my_data() to authenticated;

-- ============================================================================
-- SECTION 9: First-Week Operations Dashboard & Alert Queries
-- ============================================================================

create or replace function public.ops_dashboard_metrics()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_promo_views_24h integer;
  v_reports_24h integer;
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;

  select count(*)::integer into v_promo_views_24h
  from public.analytics_events
  where event_name = 'promotion_view'
    and occurred_at > now() - interval '24 hours';

  select count(*)::integer into v_reports_24h
  from public.reports
  where created_at > now() - interval '24 hours';

  return jsonb_build_object(
    'measured_at', now(),
    'active_promotions', (select count(*)::integer from public.active_promotions),
    'review_queue_size', (select count(*)::integer from public.promotions where status = 'review'),
    'review_oldest_hours', coalesce(
      (select round(extract(epoch from (now() - min(created_at))) / 3600.0, 2)
       from public.promotions where status = 'review'),
      0
    ),
    'reports_last_24h', v_reports_24h,
    'reports_per_1k_views_24h', case
      when v_promo_views_24h = 0 then 0
      else round((v_reports_24h::numeric * 1000.0) / v_promo_views_24h, 2)
    end,
    'dau_last_24h', (
      select count(distinct user_id)::integer
      from public.analytics_events
      where occurred_at > now() - interval '24 hours'
    ),
    'crash_reports_last_24h', (
      select count(*)::integer
      from public.crash_reports
      where occurred_at > now() - interval '24 hours'
    ),
    'push_opt_in_devices', (
      select count(*)::integer from public.device_tokens
    ),
    'chains_total', (select count(*)::integer from public.chains where enabled),
    'stale_chains_over_48h', coalesce(
      (
        select jsonb_agg(c.name)
        from public.chains c
        where c.enabled
          and c.id <> '00000000-0000-0000-0000-000000000001'::uuid
          and coalesce((
            select max(p.last_verified_at) from public.promotions p
            where p.chain_id = c.id and p.status = 'active'
          ), '1970-01-01'::timestamptz) < now() - interval '48 hours'
      ),
      '[]'::jsonb
    )
  );
end;
$$;

revoke all on function public.ops_dashboard_metrics() from public, anon, authenticated;
grant execute on function public.ops_dashboard_metrics() to authenticated, service_role;

create or replace function public.ops_alerts()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_alerts jsonb := '[]'::jsonb;
  v_metrics jsonb;
  v_stale_name text;
begin
  if not public.is_admin_user() then
    raise exception 'ADMIN-403: administrator access required';
  end if;

  v_metrics := public.ops_dashboard_metrics();

  if (v_metrics->>'review_oldest_hours')::numeric > 24 then
    v_alerts := v_alerts || jsonb_build_array(jsonb_build_object(
      'code', 'ALERT-REVIEW-SLA-24H',
      'severity', 'warning',
      'message', 'Review queue has items older than 24 hours'
    ));
  end if;

  if (v_metrics->>'reports_per_1k_views_24h')::numeric > 5 then
    v_alerts := v_alerts || jsonb_build_array(jsonb_build_object(
      'code', 'ALERT-HIGH-REPORT-RATE',
      'severity', 'critical',
      'message', 'Report rate exceeded 5 per 1,000 promotion views in last 24h'
    ));
  end if;

  for v_stale_name in
    select jsonb_array_elements_text(v_metrics->'stale_chains_over_48h')
  loop
    v_alerts := v_alerts || jsonb_build_array(jsonb_build_object(
      'code', 'ALERT-FRESHNESS-48H',
      'severity', 'warning',
      'chain', v_stale_name,
      'message', v_stale_name || ' has no active promotion verified within 48h'
    ));
  end loop;

  return v_alerts;
end;
$$;

revoke all on function public.ops_alerts() from public, anon, authenticated;
grant execute on function public.ops_alerts() to authenticated, service_role;
