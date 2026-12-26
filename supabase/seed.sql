do $seed$
begin
insert into public.stores (
  id, chain_id, name, address, location, opening_hours, category
)
select
  md5('promomap-demo-store:' || store_number)::uuid,
  '00000000-0000-0000-0000-000000000001'::uuid,
  'Demo Store ' || store_number,
  'Sample address ' || store_number || ', London',
  extensions.st_setsrid(
    extensions.st_makepoint(
      -0.1276 + ((store_number - 3) * 0.012),
      51.5072 + (((store_number % 3) - 1) * 0.009)
    ),
    4326
  )::extensions.geography,
  '{"monday":"09:00-18:00","tuesday":"09:00-18:00"}'::jsonb,
  'groceries'
from generate_series(1, 5) as stores(store_number)
on conflict (id) do update
set name = excluded.name,
    address = excluded.address,
    location = excluded.location,
    opening_hours = excluded.opening_hours,
    category = excluded.category;

with products(product_number, product_name, brand, category, base_price) as (
  values
    (1, 'Ground coffee', 'Demo Roasters', 'groceries', 5.40::numeric),
    (2, 'Green tea', 'Demo Leaf', 'groceries', 3.20::numeric),
    (3, 'Olive oil', 'Demo Pantry', 'groceries', 7.50::numeric),
    (4, 'Wholegrain pasta', 'Demo Kitchen', 'groceries', 2.80::numeric),
    (5, 'Vitamin tablets', 'Demo Health', 'pharmacy', 8.90::numeric),
    (6, 'Hand cream', 'Demo Care', 'pharmacy', 4.60::numeric),
    (7, 'Wireless headphones', 'Demo Audio', 'electronics', 39.99::numeric),
    (8, 'Desk lamp', 'Demo Home', 'home_diy', 24.50::numeric),
    (9, 'Cotton t-shirt', 'Demo Wear', 'clothing', 18.00::numeric),
    (10, 'Storage box', 'Demo Living', 'other', 12.00::numeric)
),
demo_promotions as (
  select
    product_number,
    product_name,
    brand,
    category,
    base_price,
    store_number,
    10 + (product_number % 5) * 5 as discount_pct
  from products
  cross join generate_series(1, 5) as stores(store_number)
)
insert into public.promotions (
  id, title, description, product, product_name, brand, category,
  store_id, promo_price, regular_price, currency, discount_pct,
  valid_from, valid_to, source_type, confidence, status, last_verified_at
)
select
  md5(
    'promomap-demo-promotion:' || product_number || ':' || store_number
  )::uuid,
  product_name || ' - ' || discount_pct || '% off',
  'Sample promotion for app testing. Prices are fictional.',
  product_name,
  product_name,
  brand,
  category,
  md5('promomap-demo-store:' || store_number)::uuid,
  round(base_price * (1 - discount_pct / 100.0), 2),
  base_price,
  'GBP',
  discount_pct,
  current_date,
  current_date + 7,
  'website',
  1.0,
  'active',
  now()
from demo_promotions
on conflict (id) do update
set title = excluded.title,
    description = excluded.description,
    product = excluded.product,
    product_name = excluded.product_name,
    brand = excluded.brand,
    category = excluded.category,
    store_id = excluded.store_id,
    promo_price = excluded.promo_price,
    regular_price = excluded.regular_price,
    currency = excluded.currency,
    discount_pct = excluded.discount_pct,
    valid_from = excluded.valid_from,
    valid_to = excluded.valid_to,
    source_type = excluded.source_type,
    confidence = excluded.confidence,
    status = excluded.status,
    last_verified_at = excluded.last_verified_at;
end
$seed$;
