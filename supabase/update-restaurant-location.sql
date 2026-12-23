-- M24 Pizza exact restaurant location (confirmed by Mughees 2026-12-23).
-- Corrects any wrong stored address/city/maps link (e.g. Lahore/Mughalpura)
-- to the real Gulshanabad, Rawalpindi shop and its confirmed pin.
-- Run in Supabase SQL Editor. Safe to re-run.
-- Only columns that actually exist on public.restaurants are updated,
-- so this works whether the live schema uses lat/lng or latitude/longitude
-- and whichever maps-link column name it has, if any.

do $$
declare
  v_sets text[] := array[]::text[];
  v_where text;
  v_address constant text :=
    'Shop #3, Mehboob Plaza, Sector 2, Gulshanabad, Rawalpindi';
  v_maps_url constant text :=
    'https://maps.google.com/?q=33.538783,73.065928';
  c text;
begin
  -- Address / city / area columns, whichever exist.
  foreach c in array array['address','full_address','location_address'] loop
    if exists (select 1 from information_schema.columns
                where table_schema='public' and table_name='restaurants'
                  and column_name=c) then
      v_sets := v_sets || format('%I = %L', c, v_address);
    end if;
  end loop;

  if exists (select 1 from information_schema.columns
              where table_schema='public' and table_name='restaurants'
                and column_name='city') then
    v_sets := v_sets || format('city = %L', 'Rawalpindi');
  end if;

  foreach c in array array['area','locality','neighbourhood','neighborhood'] loop
    if exists (select 1 from information_schema.columns
                where table_schema='public' and table_name='restaurants'
                  and column_name=c) then
      v_sets := v_sets || format('%I = %L', c, 'Gulshanabad');
    end if;
  end loop;

  -- Coordinates, whichever naming the live schema uses.
  foreach c in array array['lat','latitude'] loop
    if exists (select 1 from information_schema.columns
                where table_schema='public' and table_name='restaurants'
                  and column_name=c) then
      v_sets := v_sets || format('%I = 33.538783', c);
    end if;
  end loop;

  foreach c in array array['lng','lon','longitude'] loop
    if exists (select 1 from information_schema.columns
                where table_schema='public' and table_name='restaurants'
                  and column_name=c) then
      v_sets := v_sets || format('%I = 73.065928', c);
    end if;
  end loop;

  -- Maps / share link columns, whichever exist.
  foreach c in array array[
    'google_maps_url','maps_url','map_url','location_url',
    'google_url','share_url','directions_url','maps_link','location_link'
  ] loop
    if exists (select 1 from information_schema.columns
                where table_schema='public' and table_name='restaurants'
                  and column_name=c) then
      v_sets := v_sets || format('%I = %L', c, v_maps_url);
    end if;
  end loop;

  if coalesce(array_length(v_sets, 1), 0) = 0 then
    raise notice 'No location columns found on public.restaurants; nothing updated.';
    return;
  end if;

  v_where := 'id = ''b339d890-7be6-4b2d-970e-f91b15cbc42b''';
  if exists (select 1 from information_schema.columns
              where table_schema='public' and table_name='restaurants'
                and column_name='slug') then
    v_where := v_where || ' or slug = ''m24-pizza''';
  end if;

  execute format(
    'update public.restaurants set %s where %s',
    array_to_string(v_sets, ', '),
    v_where
  );
end $$;

-- Verify: should show the Gulshanabad, Rawalpindi address and
-- coords 33.538783, 73.065928 (in whichever columns the schema has).
select * from public.restaurants
 where id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b';
