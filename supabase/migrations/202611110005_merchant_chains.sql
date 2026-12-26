alter table public.merchant_applications
  add column chain_name text not null default 'Independent'
    check (length(trim(chain_name)) between 1 and 200);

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
      insert into public.chains (name)
      values (trim(application.chain_name))
      returning id into resulting_chain_id;
    end if;

    insert into public.stores (
      chain_id, name, address, location, category
    ) values (
      resulting_chain_id,
      application.store_name,
      application.store_address,
      application.location,
      application.category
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
