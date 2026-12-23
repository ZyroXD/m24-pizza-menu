-- M24 exact restaurant location (confirmed by Mughees 2026-12-23).
-- Old approximate pin 33.5330183,73.0568808 was 1,055m from the real shop,
-- which made GPS tell a customer outside the restaurant "1.0km away".
-- Run in Supabase SQL Editor. Safe if lat/lng columns do not exist yet:
-- the site itself uses the confirmed coords in index.html either way.

do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'restaurants'
      and column_name = 'lat'
  ) and exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'restaurants'
      and column_name = 'lng'
  ) then
    update public.restaurants
       set lat = 33.538783,
           lng = 73.065928
     where id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b'
        or slug = 'm24-pizza';
  end if;
end $$;
