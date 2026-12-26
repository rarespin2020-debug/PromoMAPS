drop function public.nearby_promotions(
  double precision,
  double precision,
  double precision
);

create function public.nearby_promotions(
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
  valid_from date,
  valid_to date,
  terms text,
  latitude double precision,
  longitude double precision,
  source_url text
)
language sql
stable
security invoker
set search_path = ''
as $$
  select p.id, p.title, p.description, p.product, p.discount, p.created_at,
         p.valid_from, p.valid_to, p.terms, p.latitude, p.longitude,
         p.source_url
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

revoke all on function public.nearby_promotions(
  double precision,
  double precision,
  double precision
) from public;
grant execute on function public.nearby_promotions(
  double precision,
  double precision,
  double precision
) to authenticated;
