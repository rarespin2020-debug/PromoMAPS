begin;

select plan(127);

select has_table('public'::name, 'promotions'::name);
select has_table('public'::name, 'watchlists'::name);
select has_table('public'::name, 'analytics_events'::name);
select has_table('public'::name, 'crash_reports'::name);
select has_table('public'::name, 'product_feedback'::name);
select has_table('public'::name, 'chains'::name);
select has_table('public'::name, 'stores'::name);
select has_table('public'::name, 'saved_promotions'::name);
select has_table('public'::name, 'saved_stores'::name);
select has_table('public'::name, 'reports'::name);
select ok(
  exists (
    select 1
    from pg_indexes
    where schemaname = 'public' and indexname = 'promotions_location_gix'
  ),
  'promotion locations have a PostGIS index'
);
select ok(
  exists (
    select 1
    from pg_trigger
    where tgname = 'promotions_queue_watchlist_pushes' and not tgisinternal
  ),
  'promotion insert queues matching pushes'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'set_telemetry_consent'
  ),
  'consent opt-out RPC is installed'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'promotions_in_bbox'
  ),
  'viewport promotion RPC is installed'
);
select ok(
  exists (
    select 1 from pg_indexes
    where schemaname = 'public' and indexname = 'stores_location_gix'
  ),
  'store locations have a PostGIS index'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.saved_promotions'::regclass),
  'saved promotions enforce row-level security'
);
select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'saved_promotions'
      and policyname = 'saved_promotions_owner'
  ),
  'saved promotions are restricted to their owner'
);

insert into auth.users (id)
values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('ffffffff-ffff-4fff-8fff-ffffffffffff');

insert into public.promotions (id, title, latitude, longitude)
values
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'First queued promotion', 0, 0),
  ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'Second queued promotion', 0, 0);

insert into public.device_tokens (user_id, platform, token)
values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'android', 'android-token'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'ios', 'ios-token');

insert into public.push_notifications (
  user_id, promotion_id, notification_date, created_at
)
values
  (
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    (now() at time zone 'UTC')::date,
    now() - interval '2 hours'
  ),
  (
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
    (now() at time zone 'UTC')::date - 1,
    now() - interval '1 hour'
  );

select is(
  (select count(*)::integer from public.claim_push_notifications(50)),
  1,
  'claim returns one push per user even with multiple devices and queued days'
);
select is(
  (select count(*)::integer from public.claim_push_notifications(50)),
  0,
  'a second claim on the same UTC day does not send another push'
);
select is(
  (
    select count(*)::integer
    from public.push_notifications
    where user_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and status = 'sending'
  ),
  1,
  'only one notification is claimed for the user'
);
select is(
  (
    select count(*)::integer
    from public.push_notifications
    where user_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and status = 'failed'
      and error_code = 'PUSH-007'
  ),
  1,
  'the remaining queued notification is suppressed with its stable code'
);

insert into public.watchlists (user_id, latitude, longitude, radius_km)
values (
  'ffffffff-ffff-4fff-8fff-ffffffffffff',
  0,
  0,
  2
);
insert into public.watchlist_terms (user_id, term)
values ('ffffffff-ffff-4fff-8fff-ffffffffffff', 'coffee');
insert into public.device_tokens (user_id, platform, token)
values ('ffffffff-ffff-4fff-8fff-ffffffffffff', 'android', 'spatial-test-token');

insert into public.promotions (id, title, latitude, longitude)
values
  ('11111111-1111-4111-8111-111111111111', 'Coffee nearby', 0.005, 0),
  ('22222222-2222-4222-8222-222222222222', 'Coffee too far', 0.1, 0),
  ('33333333-3333-4333-8333-333333333333', 'Tea nearby', 0, 0);

update public.promotions
set source_url = 'https://shop.example/flyer.pdf',
    valid_from = current_date,
    terms = 'In-store only'
where id = '11111111-1111-4111-8111-111111111111';

select is(
  (
    select count(*)::integer
    from public.push_notifications
    where user_id = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
      and promotion_id = '11111111-1111-4111-8111-111111111111'
  ),
  1,
  'PostGIS radius matching queues a nearby matching promotion'
);
select is(
  (
    select count(*)::integer
    from public.push_notifications
    where user_id = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
      and promotion_id = '22222222-2222-4222-8222-222222222222'
  ),
  0,
  'PostGIS radius matching excludes a promotion outside the configured radius'
);
select is(
  (
    select count(*)::integer
    from public.push_notifications
    where user_id = 'ffffffff-ffff-4fff-8fff-ffffffffffff'
      and promotion_id = '33333333-3333-4333-8333-333333333333'
  ),
  0,
  'watchword matching excludes an unrelated promotion'
);
select is(
  (
    select source_url
    from public.nearby_promotions(0, 0, 1000)
    where id = '11111111-1111-4111-8111-111111111111'
  ),
  'https://shop.example/flyer.pdf',
  'nearby promotion details include the flyer source URL'
);

select is(
  (
    select count(*)::integer
    from public.promotions_in_bbox(-1, -1, 1, 1, '{}'::jsonb)
    where id = '11111111-1111-4111-8111-111111111111'
  ),
  1,
  'viewport RPC returns legacy promotions for their map coordinates'
);

insert into public.chains (id, name)
values ('44444444-4444-4444-8444-444444444444', 'Test Electronics');
insert into public.stores (
  id, chain_id, name, address, location, opening_hours, category
)
values
  (
    '55555555-5555-4555-8555-555555555555',
    '44444444-4444-4444-8444-444444444444',
    'Electronics North',
    '1 North Street',
    extensions.st_setsrid(extensions.st_makepoint(1, 1), 4326)::extensions.geography,
    '{"monday":"09:00-17:00"}',
    'electronics'
  ),
  (
    '66666666-6666-4666-8666-666666666666',
    '44444444-4444-4444-8444-444444444444',
    'Electronics South',
    '2 South Street',
    extensions.st_setsrid(extensions.st_makepoint(2, 2), 4326)::extensions.geography,
    '{}',
    'electronics'
  );
insert into public.promotions (
  id, title, product_name, category, chain_id, discount_pct,
  valid_to, source_type
)
values (
  '77777777-7777-4777-8777-777777777777',
  'Laptop sale',
  'Laptop',
  'electronics',
  '44444444-4444-4444-8444-444444444444',
  30,
  current_date + 1,
  'website'
);

select is(
  (
    select count(*)::integer
    from public.promotions_in_bbox(0.9, 0.9, 2.1, 2.1, '{}'::jsonb)
    where id = '77777777-7777-4777-8777-777777777777'
  ),
  2,
  'chain-wide promotions expand to every store in the map viewport'
);
select is(
  (
    select count(*)::integer
    from public.promotions_in_bbox(
      0.9, 0.9, 2.1, 2.1, '{"categories":["electronics"]}'::jsonb
    )
    where id = '77777777-7777-4777-8777-777777777777'
  ),
  2,
  'viewport RPC filters chain-wide offers by category'
);
select is(
  (
    select count(*)::integer
    from public.promotions_in_bbox(
      0.9, 0.9, 2.1, 2.1, '{"min_discount_pct":40}'::jsonb
    )
    where id = '77777777-7777-4777-8777-777777777777'
  ),
  0,
  'viewport RPC filters promotions by minimum discount'
);

select has_table('public'::name, 'merchant_applications'::name);
select has_table('public'::name, 'merchant_offer_submissions'::name);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.merchant_applications'::regclass),
  'merchant applications enforce row-level security'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.merchant_offer_submissions'::regclass),
  'merchant offers enforce row-level security'
);
select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'merchant_applications'
      and policyname = 'merchant_applications_admin_read'
  ),
  'administrators can read the store review queue'
);
select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'merchant_offer_submissions'
      and policyname = 'merchant_offer_submissions_admin_read'
  ),
  'administrators can read the promotion review queue'
);
select ok(
  exists (
    select 1 from pg_indexes
    where schemaname = 'public'
      and indexname = 'merchant_applications_location_gix'
  ),
  'merchant store locations have a PostGIS index'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'review_merchant_application'
  ),
  'merchant applications have a staff review function'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'review_merchant_offer_submission'
  ),
  'merchant offers have a staff review function'
);

insert into public.merchant_applications (
  id, owner_id, business_name, contact_name, contact_email, website_url,
  store_name, store_address, latitude, longitude, category, chain_name
)
values (
  '88888888-8888-4888-8888-888888888888',
  'ffffffff-ffff-4fff-8fff-ffffffffffff',
  'Corner Shop', 'Shop Owner', 'owner@example.test',
  'https://corner.example',
  'Corner Shop - High Street', '42 High Street, London, SW1A 1AA, UK',
  51.501, -0.141, 'groceries', 'Corner Shop Group'
);
do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","app_metadata":{"role":"admin"}}',
    true
  );
end;
$$;
select isnt(
  public.review_merchant_application(
    '88888888-8888-4888-8888-888888888888',
    'approved',
    'Address checked',
    true
  ),
  null::uuid,
  'staff can approve a merchant and create its public store'
);
select is(
  (
    select store_address
    from public.merchant_applications
    where id = '88888888-8888-4888-8888-888888888888'
  ),
  '42 High Street, London, SW1A 1AA, UK',
  'approved store retains its real-world address'
);
select is(
  (
    select c.name
    from public.merchant_applications a
    join public.stores s on s.id = a.store_id
    join public.chains c on c.id = s.chain_id
    where a.id = '88888888-8888-4888-8888-888888888888'
  ),
  'Corner Shop Group',
  'approved stores are assigned to the merchant chain'
);
select ok(
  (
    select website_verified_at is not null
    from public.merchant_applications
    where id = '88888888-8888-4888-8888-888888888888'
  ),
  'website can be marked verified during staff approval'
);

insert into public.merchant_offer_submissions (
  id, application_id, owner_id, title, product_name, category, promo_price,
  regular_price, currency, discount_pct, source_type, source_url
)
values (
  '99999999-9999-4999-8999-999999999999',
  '88888888-8888-4888-8888-888888888888',
  'ffffffff-ffff-4fff-8fff-ffffffffffff',
  'Coffee special', 'Ground coffee', 'groceries', 4.50, 6, 'GBP', 25,
  'website', 'https://corner.example/coffee'
);
select isnt(
  public.review_merchant_offer_submission(
    '99999999-9999-4999-8999-999999999999',
    'approved',
    'Offer checked'
  ),
  null::uuid,
  'staff approval publishes an offer on the merchant store'
);
select is(
  (
    select count(*)::integer
    from public.promotions p
    join public.merchant_offer_submissions m on m.promotion_id = p.id
    join public.stores s on s.id = p.store_id
    where m.id = '99999999-9999-4999-8999-999999999999'
      and p.status = 'active'
      and p.source_type = 'website'
      and p.source_url = 'https://corner.example/coffee'
      and s.address = '42 High Street, London, SW1A 1AA, UK'
  ),
  1,
  'approved website offer is public with source and routable store address'
);

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"ffffffff-ffff-4fff-8fff-ffffffffffff","app_metadata":{}}',
    true
  );
end;
$$;
select throws_ok(
  $$select public.review_merchant_application(
      '88888888-8888-4888-8888-888888888888', 'rejected', null, false
    )$$,
  'P0001',
  'MERCHANT-403: administrator role required',
  'merchant users cannot approve applications'
);

select has_table('public'::name, 'retailer_offer_sources'::name);
select has_table('public'::name, 'retailer_offer_candidates'::name);
select has_table('public'::name, 'catalog_import_runs'::name);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.retailer_offer_sources'::regclass),
  'retailer sources enforce row-level security'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.retailer_offer_candidates'::regclass),
  'retailer offer candidates enforce row-level security'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.catalog_import_runs'::regclass),
  'catalog run logs enforce row-level security'
);
select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'retailer_offer_candidates'
      and policyname = 'retailer_offer_candidates_admin_read'
  ),
  'only administrators can read retailer offer candidates'
);
select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'catalog_import_runs'
      and policyname = 'catalog_import_runs_admin_read'
  ),
  'only administrators can read catalog run logs'
);
select ok(
  exists (
    select 1 from pg_indexes
    where schemaname = 'public' and indexname = 'stores_osm_identity_idx'
  ),
  'OSM feature identity is unique for idempotent store imports'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'upsert_osm_store_catalog'
  ),
  'bounded OSM store upsert RPC is installed'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'review_retailer_offer_candidate'
  ),
  'retailer offer moderation RPC is installed'
);

do $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
end;
$$;
select is(
  public.upsert_osm_store_catalog(
    '[{"osm_type":"node","osm_id":12345,"name":"OSM Market",'
    '"brand":"OSM Markets","category":"groceries","latitude":51.5,'
    '"longitude":-0.1,"address":"1 Market Street",'
    '"website_url":"https://osm-market.example","opening_hours":"Mo-Sa 08:00-20:00"}]'::jsonb
  ),
  1,
  'OSM store catalog imports a valid store'
);
select is(
  public.upsert_osm_store_catalog(
    '[{"osm_type":"node","osm_id":12345,"name":"OSM Market",'
    '"brand":"OSM Markets","category":"groceries","latitude":51.5,'
    '"longitude":-0.1,"address":"1 Market Street",'
    '"website_url":"https://osm-market.example","opening_hours":"Mo-Sa 08:00-20:00"}]'::jsonb
  ),
  1,
  'reimporting an OSM feature updates rather than duplicates the store'
);
select is(
  (
    select count(*)::integer from public.stores
    where osm_type = 'node' and osm_id = 12345
  ),
  1,
  'OSM identity remains unique after repeated imports'
);

insert into public.retailer_offer_sources (
  id, chain_id, website_url, page_url, website_verified_at
)
values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab',
  '44444444-4444-4444-8444-444444444444',
  'https://test-electronics.example',
  'https://test-electronics.example/offers',
  now()
);
insert into public.retailer_offer_candidates (
  id, source_id, chain_id, title, product_name, category, promo_price,
  regular_price, currency, discount_pct, valid_to, source_url
)
values
  (
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbc',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab',
    '44444444-4444-4444-8444-444444444444',
    'Tracked offer', 'Tracked laptop', 'electronics', 80, 100, 'GBP', 20,
    current_date + 5, 'https://test-electronics.example/laptop-offer'
  ),
  (
    'cccccccc-cccc-4ccc-8ccc-cccccccccccd',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaab',
    '44444444-4444-4444-8444-444444444444',
    'Expired offer', 'Old laptop', 'electronics', 50, 75, 'GBP', 33.33,
    current_date - 1, 'https://test-electronics.example/old-laptop'
  );
do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","app_metadata":{"role":"admin"}}',
    true
  );
end;
$$;
select isnt(
  public.review_retailer_offer_candidate(
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbc', 'approved', 'Price checked'
  ),
  null::uuid,
  'an administrator can approve and publish a retailer offer'
);
select is(
  (
    select count(*)::integer
    from public.promotions p
    join public.retailer_offer_candidates c on c.promotion_id = p.id
    where c.id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbc'
      and p.status = 'active'
      and p.source_type = 'website'
      and p.source_url = 'https://test-electronics.example/laptop-offer'
  ),
  1,
  'approved retailer offer is published with its official source URL'
);
select throws_ok(
  $$select public.review_retailer_offer_candidate(
      'cccccccc-cccc-4ccc-8ccc-cccccccccccd', 'approved', null
    )$$,
  'P0001',
  'MERCHANT-409: retailer offer has expired',
  'expired retailer offers cannot be approved'
);
select is(
  (
    select status
    from public.retailer_offer_candidates
    where id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccd'
  ),
  'pending',
  'an expired offer remains available for review after rejection'
);
do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"ffffffff-ffff-4fff-8fff-ffffffffffff","app_metadata":{}}',
    true
  );
end;
$$;
select throws_ok(
  $$select public.review_retailer_offer_candidate(
      'cccccccc-cccc-4ccc-8ccc-cccccccccccd', 'approved', null
    )$$,
  'P0001',
  'MERCHANT-403: administrator role required',
  'merchant users cannot approve retailer offers'
);

-- PromoMap ingestion worker.
select ok(
  exists (
    select 1 from pg_indexes
    where schemaname = 'public' and indexname = 'promotions_dedupe_key_idx'
  ),
  'ingested promotions have a unique dedupe key'
);
select ok(
  exists (
    select 1 from pg_tables
    where schemaname = 'public' and tablename = 'ingestion_state'
  ),
  'ingestion state tracks source hashes and ETags'
);
select ok(
  exists (
    select 1 from pg_tables
    where schemaname = 'public' and tablename = 'ingestion_runs'
  ),
  'ingestion runs store per-chain reports'
);
select ok(
  exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname = 'upsert_ingested_promotions'
  ),
  'ingested promotions are written through a guarded RPC'
);

insert into public.chains (id, name)
values ('11111111-1111-4111-8111-111111111111', 'Ingest Chain');
insert into public.stores (id, chain_id, name, location)
values (
  '22222222-2222-4222-8222-222222222222',
  '11111111-1111-4111-8111-111111111111',
  'Ingest Store',
  extensions.st_setsrid(extensions.st_makepoint(-0.1, 51.5), 4326)::extensions.geography
);

do $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
end;
$$;

select is(
  (select public.upsert_ingested_promotions(
      '11111111-1111-4111-8111-111111111111'::uuid,
      jsonb_build_array(
        jsonb_build_object(
          'dedupe_key', repeat('a', 64),
          'title', 'Half price milk',
          'product_name', 'Milk',
          'category', 'groceries',
          'currency', 'GBP',
          'promo_price', '1.00',
          'regular_price', '2.00',
          'status', 'active',
          'source_type', 'website',
          'confidence', '0.9',
          'store_id', '22222222-2222-4222-8222-222222222222',
          'valid_to', (current_date + 30)::text
        ),
        jsonb_build_object(
          'dedupe_key', repeat('b', 64),
          'title', 'Unknown store offer',
          'product_name', 'Bread',
          'category', 'groceries',
          'currency', 'GBP',
          'promo_price', '1.00',
          'status', 'review',
          'source_type', 'website',
          'confidence', '0.5',
          'store_id', '33333333-3333-4333-8333-333333333333'
        )
      )
    )->>'written'),
  '1',
  'upsert writes valid promotions and skips unknown stores'
);

update public.promotions
set status = 'rejected'
where dedupe_key = repeat('a', 64);
do $$
begin
  perform public.upsert_ingested_promotions(
    '11111111-1111-4111-8111-111111111111'::uuid,
    jsonb_build_array(
      jsonb_build_object(
        'dedupe_key', repeat('a', 64),
        'title', 'Half price milk',
        'product_name', 'Milk',
        'category', 'groceries',
        'currency', 'GBP',
        'promo_price', '1.00',
        'status', 'active',
        'source_type', 'website',
        'confidence', '0.9',
        'store_id', '22222222-2222-4222-8222-222222222222'
      )
    )
  );
end;
$$;
select is(
  (select status from public.promotions where dedupe_key = repeat('a', 64)),
  'rejected',
  'rejected promotions are never revived by later ingests'
);

insert into public.promotions (
  title, product_name, category, promo_price, currency,
  chain_id, store_id, status, valid_to, dedupe_key
) values (
  'Old offer', 'Old product', 'groceries', 1.00, 'GBP',
  '11111111-1111-4111-8111-111111111111',
  '22222222-2222-4222-8222-222222222222',
  'active', current_date - 1, repeat('c', 64)
);
select is(
  (select public.expire_stale_ingested_promotions()),
  1,
  'expired ingested promotions are moved out of the active set'
);
select is(
  (select status from public.promotions where dedupe_key = repeat('c', 64)),
  'expired',
  'expired promotions keep the expired status'
);

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"ffffffff-ffff-4fff-8fff-ffffffffffff","app_metadata":{}}',
    true
  );
end;
$$;
select throws_ok(
  $$select public.upsert_ingested_promotions(
      '11111111-1111-4111-8111-111111111111'::uuid, '[]'::jsonb
    )$$,
  'P0001',
  'INGEST-403: service role required',
  'non-service roles cannot write ingested promotions'
);

do $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
end;
$$;

select is(
  (select public.upsert_ingested_stores(
      '11111111-1111-4111-8111-111111111111'::uuid,
      jsonb_build_array(
        jsonb_build_object(
          'name', 'Ingest Store Two',
          'source_key', 'osm:node:4242',
          'location', 'SRID=4326;POINT(-0.12 51.52)',
          'category', 'groceries'
        ),
        jsonb_build_object(
          'name', 'Ingest Store Two',
          'source_key', 'osm:node:4242',
          'location', 'SRID=4326;POINT(-0.12 51.52)',
          'category', 'groceries'
        )
      )
    )->>'written'),
  '2',
  'ingested stores are upserted idempotently by source key'
);
select is(
  (
    select count(*) from public.stores
    where chain_id = '11111111-1111-4111-8111-111111111111'
      and source_key = 'osm:node:4242'
  ),
  1::bigint,
  'duplicate ingested stores collapse to one row'
);
select ok(
  exists (
    select 1 from public.ingested_store_ids(
      '11111111-1111-4111-8111-111111111111'::uuid,
      array['osm:node:4242']
    )
  ),
  'ingested store ids can be looked up by source key'
);
select throws_ok(
  $$select public.upsert_ingested_stores(
      '11111111-1111-4111-8111-111111111111'::uuid,
      jsonb_build_array(
        jsonb_build_object(
          'name', 'Bad store',
          'source_key', 'bad:1',
          'category', 'not-a-category'
        )
      )
    )$$,
  'P0001',
  'INGEST-400: invalid store row',
  'invalid ingested store rows are rejected'
);

-- Conformance tests: promotions_near, adaptive radius, coverage/demand_areas,
-- best_price_near, 3-report auto-hide, takedown_chain, freshness_dashboard.
insert into public.promotions (
  id, title, product_name, category, promo_price, regular_price, currency,
  discount_pct, valid_to, source_type, chain_id, store_id, status, scope, channel
)
values
  (
    'aaaaaaaa-1111-4111-8111-111111111111',
    'Local Arabica Coffee',
    'Arabica Coffee',
    'groceries',
    3.50,
    5.00,
    'GBP',
    30,
    current_date + 1,
    'website',
    '11111111-1111-4111-8111-111111111111',
    '22222222-2222-4222-8222-222222222222',
    'active',
    'store',
    'in_store'
  ),
  (
    'aaaaaaaa-2222-4222-8222-222222222222',
    'Chain-wide Arabica Coffee',
    'Arabica Coffee',
    'groceries',
    2.99,
    4.99,
    'GBP',
    40,
    current_date + 5,
    'flyer',
    '11111111-1111-4111-8111-111111111111',
    null,
    'active',
    'chain_wide',
    'in_store'
  ),
  (
    'aaaaaaaa-3333-4333-8333-333333333333',
    'Online-only Arabica Coffee',
    'Arabica Coffee',
    'groceries',
    1.99,
    4.99,
    'GBP',
    60,
    current_date + 5,
    'website',
    '11111111-1111-4111-8111-111111111111',
    '22222222-2222-4222-8222-222222222222',
    'active',
    'store',
    'online'
  );

select ok(
  exists (
    select 1
    from public.promotions_near(51.5, -0.1, 1000, '{"query":"Arabica"}'::jsonb, null)
    where id = 'aaaaaaaa-2222-4222-8222-222222222222'
      and check_store_availability = true
      and coverage = true
      and widened = true
  ),
  'promotions_near expands chain_wide offers via join and widens radius when under 20 results'
);

select is(
  (
    select count(*)::integer
    from public.promotions_near(51.5, -0.1, 5000, '{"query":"Arabica"}'::jsonb, null)
    where id = 'aaaaaaaa-3333-4333-8333-333333333333'
  ),
  0,
  'promotions_near excludes online-only offers by default'
);

select is(
  (
    select promo_price
    from public.best_price_near('Arabica Coffee', 51.5, -0.1, 10000)
  ),
  2.99::numeric,
  'best_price_near returns the cheapest in-store promotion within range'
);

select is(
  (
    select coverage
    from public.promotions_near(75.0, 75.0, 1000, '{}'::jsonb, null)
    limit 1
  ),
  false,
  'promotions_near returns coverage=false in an uncovered area'
);

select ok(
  exists (
    select 1 from public.demand_areas where hits >= 1
  ),
  'uncovered area query records a coarse demand_areas cell'
);

select is(
  (select (public.notify_demand_area(75.0, 75.0)->>'hits')::integer >= 2),
  true,
  'notify_demand_area increments hits on the demand cell'
);

insert into auth.users (id)
values
  ('dddddddd-1111-4111-8111-111111111111'),
  ('dddddddd-2222-4222-8222-222222222222'),
  ('dddddddd-3333-4333-8333-333333333333');

insert into public.reports (promotion_id, user_id, reason)
values
  ('aaaaaaaa-1111-4111-8111-111111111111', 'dddddddd-1111-4111-8111-111111111111', 'wrong_price'),
  ('aaaaaaaa-1111-4111-8111-111111111111', 'dddddddd-2222-4222-8222-222222222222', 'wrong_price'),
  ('aaaaaaaa-1111-4111-8111-111111111111', 'dddddddd-3333-4333-8333-333333333333', 'expired');

select is(
  (select status from public.promotions where id = 'aaaaaaaa-1111-4111-8111-111111111111'),
  'review',
  'three independent user reports auto-hide an active promotion pending review'
);

select ok(
  exists (
    select 1 from public.freshness_dashboard()
    where chain_id = '11111111-1111-4111-8111-111111111111'
      and active_count >= 1
  ),
  'freshness_dashboard reports active promotions per chain'
);

select ok(
  exists (
    select 1
    from public.promotion_clusters_in_bbox(-1, 50, 1, 52, 8)
    where promotion_count >= 1 and store_count >= 1
  ),
  'promotion_clusters_in_bbox aggregates active store counts using store_promo_counts'
);

select ok(
  exists (
    select 1
    from public.top_demand_areas(5)
    where hits >= 2
  ),
  'top_demand_areas returns uncovered demand cells ordered by hits'
);

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"ffffffff-ffff-4fff-8fff-ffffffffffff","app_metadata":{}}',
    true
  );
end;
$$;
select throws_ok(
  $$select * from public.list_review_promotions(10)$$,
  'P0001',
  'INGEST-403: administrator role required',
  'non-admin users cannot list the ingested promotions review queue'
);

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","app_metadata":{"role":"admin"}}',
    true
  );
end;
$$;
select ok(
  exists (
    select 1 from public.list_review_promotions(50)
    where id = 'aaaaaaaa-1111-4111-8111-111111111111'
  ),
  'admin can list ingested promotions waiting in review'
);

select is(
  public.review_ingested_promotion(
    'aaaaaaaa-1111-4111-8111-111111111111'::uuid,
    'approved',
    '{"title":"Verified Arabica Coffee"}'::jsonb
  ),
  'aaaaaaaa-1111-4111-8111-111111111111'::uuid,
  'admin can edit and approve a review promotion'
);

select is(
  (select title from public.promotions where id = 'aaaaaaaa-1111-4111-8111-111111111111'),
  'Verified Arabica Coffee',
  'admin approval persists edited promotion fields and activates it'
);

select throws_ok(
  $$select public.review_ingested_promotion(
      (select id from public.promotions where dedupe_key = repeat('a', 64)),
      'approved',
      '{}'::jsonb
    )$$,
  'P0001',
  'INGEST-409: rejected promotions cannot be revived',
  'review_ingested_promotion blocks reviving a rejected promotion'
);

do $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
end;
$$;

select is(
  (select (public.takedown_chain('11111111-1111-4111-8111-111111111111'::uuid, 'test_takedown')->>'enabled')::boolean),
  false,
  'takedown_chain disables the chain immediately'
);

select is(
  (
    select count(*)::integer
    from public.promotions_near(51.5, -0.1, 10000, '{}'::jsonb, null)
    where chain_id = '11111111-1111-4111-8111-111111111111'::uuid
  ),
  0,
  'taken-down chain disappears immediately from promotions_near'
);

select is(
  (
    select count(*)::integer
    from public.promotions_in_bbox(-1, 50, 1, 52, '{}'::jsonb)
    where chain_id = '11111111-1111-4111-8111-111111111111'::uuid
  ),
  0,
  'taken-down chain disappears immediately from promotions_in_bbox'
);

insert into public.chains (id, name, enabled)
values ('77777777-1111-4111-8111-111111111111', 'Auto Actualise Chain', true);
insert into public.stores (id, chain_id, name, location)
values (
  '77777777-2222-4222-8222-222222222222',
  '77777777-1111-4111-8111-111111111111',
  'Auto Actualise Store',
  extensions.st_setsrid(extensions.st_makepoint(22.863, 47.781), 4326)::extensions.geography
);

insert into public.promotions (
  id, title, product_name, category, promo_price, regular_price, currency,
  discount_pct, valid_from, valid_to, last_verified_at, source_type,
  chain_id, store_id, status
) values
  (
    '77777777-3333-4333-8333-000000000001',
    'Fresh Satu Mare Deal', 'Unt 250g', 'groceries', 10.99, 15.99, 'RON',
    31.27, current_date - 2, current_date + 4, now() - interval '1 day', 'flyer',
    '77777777-1111-4111-8111-111111111111', '77777777-2222-4222-8222-222222222222', 'active'
  ),
  (
    '77777777-3333-4333-8333-000000000002',
    'Stale 10-Day Deal', 'Lapte 1L', 'groceries', 5.49, 7.49, 'RON',
    26.70, current_date - 10, current_date + 2, now() - interval '10 days', 'flyer',
    '77777777-1111-4111-8111-111111111111', '77777777-2222-4222-8222-222222222222', 'active'
  ),
  (
    '77777777-3333-4333-8333-000000000003',
    'Fake Discount Deal', 'Cafea 500g', 'groceries', 24.00, 25.00, 'RON',
    50.00, current_date - 1, current_date + 4, now(), 'website',
    '77777777-1111-4111-8111-111111111111', '77777777-2222-4222-8222-222222222222', 'active'
  );

select ok(
  (
    select (public.auto_actualise_promotions(7)->>'rejected_fake')::integer >= 1
  ),
  'auto_actualise_promotions rejects fake discount deals'
);

select is(
  (select status from public.promotions where id = '77777777-3333-4333-8333-000000000002'),
  'expired',
  'auto_actualise_promotions expires promotions older than 7 days'
);

select is(
  (select status from public.promotions where id = '77777777-3333-4333-8333-000000000001'),
  'active',
  'auto_actualise_promotions keeps verified promotions under 7 days old active'
);

select is(
  has_column_privilege('anon', 'public.chains', 'onboarding', 'SELECT'),
  false,
  'anon role cannot read internal chains.onboarding audit logs'
);

insert into public.reports (promotion_id, user_id, reason)
select '77777777-3333-4333-8333-000000000001', 'dddddddd-1111-4111-8111-111111111111', 'wrong_price'
from generate_series(1, 9);

select throws_ok(
  $$insert into public.reports (promotion_id, user_id, reason) values ('77777777-3333-4333-8333-000000000001', 'dddddddd-1111-4111-8111-111111111111', 'wrong_price')$$,
  'P0001',
  'RATE-429: daily report limit reached',
  'daily report rate limit rejects excessive report spam'
);

-- Email-based Admin Access, Affiliate Links & Visibility Controls
insert into public.admin_users (email, role, added_by)
values ('owner@gmail.com', 'primary_admin', 'bootstrap');

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","email":"regular@example.com","app_metadata":{}}',
    true
  );
end;
$$;

select is(
  (select (public.my_admin_status()->>'is_admin')::boolean),
  false,
  'non-admin email is not granted admin status'
);

select throws_ok(
  $$select public.admin_set_promotion_affiliate(
      '77777777-3333-4333-8333-000000000001'::uuid,
      'https://partner.example/click?id=1',
      '2Performant'
    )$$,
  'P0001',
  'ADMIN-403: administrator access required',
  'non-admin users cannot set affiliate links'
);

select throws_ok(
  $$select public.admin_set_promotion_visibility(
      '77777777-3333-4333-8333-000000000001'::uuid, true
    )$$,
  'P0001',
  'ADMIN-403: administrator access required',
  'non-admin users cannot hide promotions'
);

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","email":"owner@gmail.com","app_metadata":{}}',
    true
  );
end;
$$;

select is(
  (select (public.my_admin_status()->>'is_primary_admin')::boolean),
  true,
  'primary admin email receives primary_admin status'
);

select is(
  (select public.admin_add_admin('helper@gmail.com')->>'email'),
  'helper@gmail.com',
  'primary admin can grant admin access by email'
);

select throws_ok(
  $$select public.admin_remove_admin('owner@gmail.com')$$,
  'P0001',
  'ADMIN-409: primary administrator cannot be removed',
  'primary admin cannot be removed'
);

select is(
  (select public.admin_set_promotion_affiliate(
      '77777777-3333-4333-8333-000000000001'::uuid,
      'https://partner.example/click?id=1',
      '2Performant'
    )->>'affiliate_network'),
  '2Performant',
  'admin can attach an affiliate link and network to a promotion'
);

select is(
  (select (public.admin_set_promotion_visibility(
      '77777777-3333-4333-8333-000000000001'::uuid, true, null, true, 'Temporarily hidden'
    )->>'is_hidden')::boolean),
  true,
  'admin can hide and feature a promotion'
);

select is(
  (select count(*)::integer from public.active_promotions where id = '77777777-3333-4333-8333-000000000001'),
  0,
  'hidden promotion disappears immediately from active_promotions'
);

select ok(
  (select count(*) >= 3 from public.admin_list_audit_log(20)),
  'admin actions are recorded in admin_audit_log'
);

-- ============================================================================
-- LAUNCH READINESS TESTS (Sections 3, 4, 5, 9)
-- ============================================================================

select has_table('public'::name, 'reporter_reputation'::name);
select has_table('public'::name, 'moderation_log'::name);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.moderation_log'::regclass),
  'moderation_log enforces row-level security'
);

-- Section 3: Remote config readable by anon and updatable by admin
do $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
end;
$$;

select is(
  public.get_remote_config()->>'min_app_version',
  '1.0.0',
  'anon clients can fetch initial remote config'
);

select throws_ok(
  $$select public.submit_promotion_report(
      '77777777-3333-4333-8333-000000000001'::uuid, 'wrong_price', 'bad'
    )$$,
  'P0001',
  'AUTH-001: sign in required to report a promotion',
  'anonymous users cannot submit reports'
);

do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","email":"owner@gmail.com","app_metadata":{}}',
    true
  );
end;
$$;

select is(
  (public.admin_set_remote_config(
    '1.1.0',
    '{"smart_basket": false, "merchant_portal": true}'::jsonb,
    '{"enabled": true, "level": "warning", "message": "Scheduled refresh"}'::jsonb
  )->'maintenance_banner'->>'enabled')::boolean,
  true,
  'admin can update min_app_version, feature flags, and maintenance banner'
);

select is(
  public.get_remote_config()->>'min_app_version',
  '1.1.0',
  'get_remote_config reflects dynamic min_app_version without app release'
);

-- Section 3: ingestion_run_id tagging + batch rollback
do $$
declare
  v_run_id uuid := '99999999-1111-4111-8111-000000000001'::uuid;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  insert into public.ingestion_runs (id, chain_slug, status, completed_at)
  values (v_run_id, 'test-chain', 'succeeded', now());

  perform public.upsert_ingested_promotions(
    '44444444-4444-4444-8444-444444444444'::uuid,
    jsonb_build_array(jsonb_build_object(
      'dedupe_key', repeat('d', 64),
      'title', 'Run Tagged Deal',
      'product_name', 'Run Tagged Product',
      'category', 'groceries',
      'currency', 'RON',
      'promo_price', '9.99',
      'regular_price', '14.99',
      'status', 'active',
      'source_type', 'website',
      'scope', 'chain_wide',
      'channel', 'in_store',
      'confidence', '0.95',
      'source_url', 'https://example.ro/offers'
    )),
    v_run_id
  );
end;
$$;

select is(
  (public.rollback_ingestion_run(
    '99999999-1111-4111-8111-000000000001'::uuid,
    'Bad scraper batch'
  )->>'affected_promotions')::integer,
  1,
  'rollback_ingestion_run expires promotions tagged with the bad run_id'
);

select is(
  (select status from public.ingestion_runs where id = '99999999-1111-4111-8111-000000000001'::uuid),
  'rolled_back',
  'rollback_ingestion_run marks ingestion run as rolled_back'
);

-- Sections 4 & 5: report, reputation, appeal, data export, account deletion
do $$
begin
  insert into auth.users (id)
  values ('cccccccc-1111-4111-8111-000000000001'::uuid)
  on conflict (id) do nothing;

  perform set_config('request.jwt.claim.sub', 'cccccccc-1111-4111-8111-000000000001', true);
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","sub":"cccccccc-1111-4111-8111-000000000001","email":"shopper@example.ro","app_metadata":{}}',
    true
  );

  insert into public.device_tokens (user_id, platform, token)
  values ('cccccccc-1111-4111-8111-000000000001'::uuid, 'android', 'fcm-secret-token-9876');
end;
$$;

select ok(
  (public.submit_promotion_report(
    '77777777-3333-4333-8333-000000000001'::uuid,
    'wrong_price',
    'Shelf price is higher'
  )->>'report_id') is not null,
  'signed-in shopper can submit weighted report'
);

select ok(
  public.submit_moderation_appeal(
    '77777777-3333-4333-8333-000000000001'::uuid,
    'Verified updated shelf photo matches promotional price'
  ) is not null,
  'signed-in user or store can submit moderation appeal'
);

select is(
  (public.export_my_data()->'push_devices'->0->>'token_last4'),
  '9876',
  'export_my_data returns user data and masks device push token to last4'
);

select throws_ok(
  $$select public.ops_dashboard_metrics()$$,
  'P0001',
  'ADMIN-403: administrator access required',
  'non-admin cannot access ops dashboard metrics'
);

select lives_ok(
  $$select public.delete_my_account()$$,
  'delete_my_account executes cleanly for authenticated user'
);

select is(
  (select count(*)::integer from public.device_tokens where user_id = 'cccccccc-1111-4111-8111-000000000001'::uuid),
  0,
  'delete_my_account removes push tokens and related user records'
);

-- Section 4 & 9: Admin moderation resolution + log export + ops dashboard metrics
do $$
begin
  perform set_config(
    'request.jwt.claims',
    '{"role":"authenticated","email":"owner@gmail.com","app_metadata":{}}',
    true
  );
end;
$$;

select ok(
  jsonb_array_length(public.export_moderation_log(20)) >= 2,
  'admin can export moderation log entries'
);

select ok(
  (public.ops_dashboard_metrics()->>'chains_total')::integer >= 1,
  'admin ops_dashboard_metrics reports chain and queue telemetry'
);

select * from finish();
rollback;
