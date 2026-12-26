alter table public.promotions
  drop constraint promotions_source_type_check,
  add constraint promotions_source_type_check
    check (source_type in ('flyer', 'website', 'user_report', 'merchant'));

create table public.merchant_applications (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references auth.users(id) on delete cascade,
  business_name text not null check (length(trim(business_name)) between 1 and 200),
  contact_name text not null check (length(trim(contact_name)) between 1 and 200),
  contact_email text not null check (length(trim(contact_email)) between 3 and 254),
  website_url text check (
    website_url is null or (
      length(website_url) <= 2048
      and website_url ~ '^https://[^[:space:]]+$'
    )
  ),
  store_name text not null check (length(trim(store_name)) between 1 and 200),
  store_address text not null check (length(trim(store_address)) between 5 and 500),
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  location extensions.geography(point, 4326)
    generated always as (
      extensions.st_setsrid(
        extensions.st_makepoint(longitude, latitude), 4326
      )::extensions.geography
    ) stored,
  category text not null check (
    category in ('groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other')
  ),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  store_id uuid unique references public.stores(id) on delete set null,
  website_verified_at timestamptz,
  review_note text check (review_note is null or length(review_note) <= 1000),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  check ((status = 'approved') = (store_id is not null))
);
create index merchant_applications_location_gix
  on public.merchant_applications using gist (location);

create table public.merchant_offer_submissions (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.merchant_applications(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 300),
  product_name text not null check (length(trim(product_name)) between 1 and 300),
  brand text check (brand is null or length(brand) <= 200),
  description text check (description is null or length(description) <= 4000),
  category text not null check (
    category in ('groceries', 'pharmacy', 'electronics', 'home_diy', 'clothing', 'other')
  ),
  promo_price numeric(12, 2) check (promo_price is null or promo_price >= 0),
  regular_price numeric(12, 2) check (regular_price is null or regular_price >= 0),
  currency text not null default 'GBP' check (currency ~ '^[A-Z]{3}$'),
  discount_pct numeric(5, 2) check (
    discount_pct is null or discount_pct between 0 and 100
  ),
  valid_from date,
  valid_to date,
  source_type text not null check (source_type in ('merchant', 'website')),
  source_url text check (
    source_url is null or (
      length(source_url) <= 2048
      and source_url ~ '^https://[^[:space:]]+$'
    )
  ),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  promotion_id uuid unique references public.promotions(id) on delete set null,
  review_note text check (review_note is null or length(review_note) <= 1000),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  unique (owner_id, source_url, product_name),
  check (valid_from is null or valid_to is null or valid_from <= valid_to),
  check ((status = 'approved') = (promotion_id is not null)),
  check (source_type <> 'website' or source_url is not null)
);
create index merchant_offer_submissions_owner_idx
  on public.merchant_offer_submissions (owner_id, created_at desc);
create index merchant_offer_submissions_review_idx
  on public.merchant_offer_submissions (created_at)
  where status = 'pending';

alter table public.merchant_applications enable row level security;
alter table public.merchant_offer_submissions enable row level security;

grant select, insert, update on public.merchant_applications to authenticated;
grant select, insert on public.merchant_offer_submissions to authenticated;
grant all on public.merchant_applications,
  public.merchant_offer_submissions to service_role;

create policy merchant_applications_owner_read
  on public.merchant_applications for select to authenticated
  using (owner_id = (select auth.uid()));
create policy merchant_applications_owner_submit
  on public.merchant_applications for insert to authenticated
  with check (
    owner_id = (select auth.uid())
    and status = 'pending'
    and store_id is null
    and reviewed_at is null
    and coalesce((auth.jwt()->>'is_anonymous')::boolean, true) = false
  );
create policy merchant_applications_owner_resubmit
  on public.merchant_applications for update to authenticated
  using (owner_id = (select auth.uid()) and status = 'rejected')
  with check (
    owner_id = (select auth.uid())
    and status = 'pending'
    and store_id is null
    and reviewed_at is null
  );
create policy merchant_applications_admin_read
  on public.merchant_applications for select to authenticated
  using (coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin');

create policy merchant_offer_submissions_owner_read
  on public.merchant_offer_submissions for select to authenticated
  using (owner_id = (select auth.uid()));
create policy merchant_offer_submissions_owner_submit
  on public.merchant_offer_submissions for insert to authenticated
  with check (
    owner_id = (select auth.uid())
    and status = 'pending'
    and promotion_id is null
    and reviewed_at is null
    and coalesce((auth.jwt()->>'is_anonymous')::boolean, true) = false
    and exists (
      select 1
      from public.merchant_applications a
      where a.id = application_id
        and a.owner_id = (select auth.uid())
        and a.status = 'approved'
    )
  );
create policy merchant_offer_submissions_admin_read
  on public.merchant_offer_submissions for select to authenticated
  using (coalesce(auth.jwt()->'app_metadata'->>'role', '') = 'admin');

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
    insert into public.stores (
      chain_id, name, address, location, category
    ) values (
      '00000000-0000-0000-0000-000000000001',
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

create or replace function public.review_merchant_offer_submission(
  p_submission_id uuid,
  p_decision text,
  p_review_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  submission public.merchant_offer_submissions%rowtype;
  store uuid;
  chain uuid;
  published_promotion_id uuid;
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role'
    and coalesce(auth.jwt()->'app_metadata'->>'role', '') <> 'admin' then
    raise exception 'MERCHANT-403: administrator role required';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception 'MERCHANT-400: invalid submission decision';
  end if;
  if p_review_note is not null and length(p_review_note) > 1000 then
    raise exception 'MERCHANT-400: review note is too long';
  end if;

  select * into submission
  from public.merchant_offer_submissions
  where id = p_submission_id and status = 'pending'
  for update;
  if not found then
    raise exception 'MERCHANT-404: pending offer not found';
  end if;

  if p_decision = 'approved' then
    select a.store_id, s.chain_id into store, chain
    from public.merchant_applications a
    join public.stores s on s.id = a.store_id
    where a.id = submission.application_id
      and a.owner_id = submission.owner_id
      and a.status = 'approved';
    if store is null then
      raise exception 'MERCHANT-409: merchant store is not approved';
    end if;

    insert into public.promotions (
      title, description, product, product_name, brand, category,
      promo_price, regular_price, currency, discount_pct,
      valid_from, valid_to, source_type, source_url, confidence,
      chain_id, store_id, status, last_verified_at
    ) values (
      submission.title, submission.description, submission.product_name,
      submission.product_name, submission.brand, submission.category,
      submission.promo_price, submission.regular_price, submission.currency,
      submission.discount_pct, submission.valid_from, submission.valid_to,
      submission.source_type, submission.source_url, 1, chain, store,
      'active', now()
    )
    returning id into published_promotion_id;
  end if;

  update public.merchant_offer_submissions
  set status = p_decision,
      promotion_id = published_promotion_id,
      review_note = p_review_note,
      reviewed_at = now()
  where id = p_submission_id;

  return published_promotion_id;
end;
$$;

revoke all on function public.review_merchant_application(uuid, text, text, boolean)
  from public, anon, authenticated;
revoke all on function public.review_merchant_offer_submission(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.review_merchant_application(uuid, text, text, boolean)
  to authenticated, service_role;
grant execute on function public.review_merchant_offer_submission(uuid, text, text)
  to authenticated, service_role;
