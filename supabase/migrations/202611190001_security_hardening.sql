-- Defense-in-depth security hardening:
-- 1. Prevent abusive flooding of user inaccuracy reports (max 10/day per user).
-- 2. Restrict direct column-level access to internal chain onboarding/contact logs
--    and prevent unauthenticated listing of disabled chains.

create or replace function public.enforce_report_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_recent_count integer;
begin
  if new.user_id is null then
    raise exception 'AUTH-001: user authentication required';
  end if;

  select count(*)::integer into v_recent_count
  from public.reports r
  where r.user_id = new.user_id
    and r.created_at > now() - interval '24 hours';

  if v_recent_count >= 10 then
    raise exception 'RATE-429: daily report limit reached';
  end if;

  return new;
end;
$$;

drop trigger if exists reports_rate_limit_before_insert on public.reports;
create trigger reports_rate_limit_before_insert
before insert on public.reports
for each row
execute function public.enforce_report_rate_limit();

-- Only expose enabled chains to anonymous/authenticated reads and protect
-- internal onboarding audit metadata (`contact_log`, staff notes).
drop policy if exists chains_public_read on public.chains;
create policy chains_public_read
  on public.chains for select to anon, authenticated
  using (enabled = true);

revoke select on public.chains from anon, authenticated;
grant select (id, name, logo_url, website_url, enabled)
  on public.chains to anon, authenticated;
