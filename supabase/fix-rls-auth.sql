-- M24 Pizza — RLS fix for the LIVE schema actually in the project
-- (verified 2026-12-23 via REST with publishable key):
--   restaurants, menu_categories, menu_items, deals,
--   orders(id, restaurant_id, customer_name, customer_phone, status,
--          total, items jsonb, notes, created_at)
-- There is NO order_items/customers/stamps/feedback/profiles table.
-- The site adapter packs table/gps/paid/client_ref into orders.notes JSON.
--
-- Current behaviour with publishable (anon) key:
--   restaurants/menu_items/deals: SELECT ok
--   orders: SELECT returns [] (RLS hides rows), INSERT blocked 42501
-- So customer orders cannot reach the kitchen yet. Run this file in
-- Supabase SQL Editor to fix it WITHOUT opening orders to the public.
--
-- Model: customers (anon) may only INSERT a waiting order.
-- Kitchen/cashier/owner must sign in with a Supabase Auth account
-- (create 1-2 users in Authentication > Users; only Mughees/owner
-- creates them). Authenticated users can read/update M24 orders.
-- Demo PINs (1234/9999) are only a UI gate — they are NOT security.
-- Do NOT add an anon SELECT policy on orders: anyone with the public
-- key could then read every customer's name/phone/revenue.

alter table public.orders enable row level security;

drop policy if exists orders_anon_insert on public.orders;
create policy orders_anon_insert on public.orders
  for insert to anon
  with check (
    restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b'
    and status = 'waiting'
    and total >= 0
  );

drop policy if exists orders_staff_select on public.orders;
create policy orders_staff_select on public.orders
  for select to authenticated
  using (restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b');

drop policy if exists orders_staff_update on public.orders;
create policy orders_staff_update on public.orders
  for update to authenticated
  using (restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b')
  with check (restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b');

-- Realtime for kitchen (optional; site also polls every 5s once signed in)
do $$ begin
  alter publication supabase_realtime add table public.orders;
exception when duplicate_object then null; end $$;

-- After running:
-- 1) Authentication > Users > Add user: staff@m24.local + owner@m24.local
--    (strong passwords, confirm email off / auto-confirm).
-- 2) Tell Muse: "RLS done, auth users made" — then the site gets a
--    staff/owner login (replacing demo PIN trust) and kitchen reads
--    go live across phones. Customer insert works immediately after
--    this SQL, even before the login UI.
