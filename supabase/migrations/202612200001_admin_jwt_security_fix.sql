-- Critical Security Hardening (2026-12-20):
-- 1. Eliminates privilege escalation via user-editable `auth.jwt()->'user_metadata'->>'email'`.
--    In Supabase Auth, anonymous/authenticated users can modify their own `user_metadata`.
--    `current_actor_email()` MUST ONLY resolve verified, non-anonymous emails from `auth.users`.
-- 2. Explicitly rejects anonymous JWTs in `is_admin_user()` and `is_primary_admin()`.
-- 3. Restricts `my_admin_status()` execute permission to `authenticated` and `service_role` only.

create or replace function public.current_actor_email()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when coalesce(auth.jwt()->>'role', '') = 'service_role' then 'service_role'
    when coalesce((auth.jwt()->>'is_anonymous')::boolean, false) then null
    else (
      select nullif(lower(trim(u.email)), '')
      from auth.users u
      where u.id = auth.uid()
        and u.email is not null
        and u.email_confirmed_at is not null
        and coalesce(u.is_anonymous, false) = false
      limit 1
    )
  end;
$$;

create or replace function public.is_admin_user()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(auth.jwt()->>'role', '') = 'service_role'
      or (
        coalesce((auth.jwt()->>'is_anonymous')::boolean, false) = false
        and (
          coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin'
          or exists (
            select 1
            from public.admin_users a
            where a.email = public.current_actor_email()
          )
        )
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
      or (
        coalesce((auth.jwt()->>'is_anonymous')::boolean, false) = false
        and exists (
          select 1
          from public.admin_users a
          where a.email = public.current_actor_email()
            and a.role = 'primary_admin'
        )
      );
$$;

revoke all on function public.my_admin_status() from public, anon;
grant execute on function public.my_admin_status() to authenticated, service_role;
