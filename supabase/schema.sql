-- M24 Pizza QR ordering — Supabase schema (run in Supabase SQL Editor)
-- Safe to re-run: creates tables/policies if missing. No secrets in this file.
create extension if not exists pgcrypto;

create table if not exists public.restaurants (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text unique not null,
  whatsapp text, phone text, address text,
  lat double precision, lng double precision,
  gps_radius_m int not null default 500 check (gps_radius_m between 200 and 500),
  wifi_name text, wifi_password text, google_place_id text,
  created_at timestamptz not null default now()
);
create table if not exists public.restaurant_tables (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  table_no int not null, label text,
  unique (restaurant_id, table_no)
);
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  restaurant_id uuid references public.restaurants(id) on delete set null,
  role text not null check (role in ('owner','staff','kitchen','cashier')),
  display_name text,
  created_at timestamptz not null default now()
);
create table if not exists public.menu_items (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  category text not null, name text not null, description text,
  price_pkr int not null check (price_pkr >= 0),
  variants jsonb not null default '[]'::jsonb, -- [{label,price_pkr}]
  is_available boolean not null default true,
  is_popular boolean not null default false,
  sort_order int not null default 0,
  unique (restaurant_id, name)
);
create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  name text, phone text,
  created_at timestamptz not null default now(),
  unique (restaurant_id, phone)
);
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  table_no int, customer_id uuid references public.customers(id),
  customer_name text, customer_phone text, note text,
  status text not null default 'waiting'
    check (status in ('waiting','new','preparing','ready','served','cancelled')),
  total_pkr int not null check (total_pkr >= 0),
  paid boolean not null default false,
  pay_method text check (pay_method in ('cash','card','online')),
  paid_total_pkr int, paid_at timestamptz,
  gps_verified boolean not null default false,
  gps_distance_m int, demo_bypass boolean not null default false,
  waiter_called boolean not null default false,
  bill_requested boolean not null default false,
  client_ref text, -- idempotency key from browser
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (restaurant_id, client_ref)
);
create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  item_name text not null, category text, variant text, brand text, note text,
  qty int not null check (qty > 0), unit_price_pkr int not null check (unit_price_pkr >= 0)
);
create table if not exists public.stamps (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  customer_phone text not null, count int not null default 0 check (count between 0 and 8),
  redeemed_count int not null default 0,
  updated_at timestamptz not null default now(),
  unique (restaurant_id, customer_phone)
);
create table if not exists public.payments (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  table_no int, amount_pkr int not null, method text not null,
  created_at timestamptz not null default now()
);
create table if not exists public.feedback (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  table_no int, stars int check (stars between 1 and 5), message text, customer_name text,
  created_at timestamptz not null default now()
);
create index if not exists orders_restaurant_created_idx on public.orders (restaurant_id, created_at desc);
create index if not exists orders_status_idx on public.orders (restaurant_id, status);
create index if not exists order_items_order_idx on public.order_items (order_id);

-- updated_at trigger
create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists orders_touch on public.orders;
create trigger orders_touch before update on public.orders
  for each row execute function public.touch_updated_at();

-- Role helpers (security definer avoids RLS recursion on profiles)
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid() $$;
create or replace function public.my_restaurant() returns uuid
language sql stable security definer set search_path = public as $$
  select restaurant_id from public.profiles where id = auth.uid() $$;

alter table public.restaurants enable row level security;
alter table public.restaurant_tables enable row level security;
alter table public.profiles enable row level security;
alter table public.menu_items enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.stamps enable row level security;
alter table public.payments enable row level security;
alter table public.feedback enable row level security;

-- Public (anon customer): read restaurant/menu, create order + items + feedback.
-- Customers cannot read other orders/revenue. Ticket status: read own order by
-- unguessable UUID only via the policy below (id known only to that customer).
drop policy if exists restaurants_public_read on public.restaurants;
create policy restaurants_public_read on public.restaurants for select using (true);
drop policy if exists menu_public_read on public.menu_items;
create policy menu_public_read on public.menu_items for select using (is_available);
drop policy if exists orders_public_insert on public.orders;
create policy orders_public_insert on public.orders for insert with check (status = 'waiting' and paid = false);
drop policy if exists order_items_public_insert on public.order_items;
create policy order_items_public_insert on public.order_items for insert with check (true);
drop policy if exists feedback_public_insert on public.feedback;
create policy feedback_public_insert on public.feedback for insert with check (true);

-- Staff/owner (authenticated): only their own restaurant.
drop policy if exists profiles_self_read on public.profiles;
create policy profiles_self_read on public.profiles for select using (id = auth.uid());
drop policy if exists orders_staff_all on public.orders;
create policy orders_staff_all on public.orders for all to authenticated
  using (restaurant_id = public.my_restaurant())
  with check (restaurant_id = public.my_restaurant());
drop policy if exists order_items_staff_read on public.order_items;
create policy order_items_staff_read on public.order_items for select to authenticated
  using (restaurant_id = public.my_restaurant());
drop policy if exists customers_staff_all on public.customers;
create policy customers_staff_all on public.customers for all to authenticated
  using (restaurant_id = public.my_restaurant()) with check (restaurant_id = public.my_restaurant());
drop policy if exists stamps_staff_all on public.stamps;
create policy stamps_staff_all on public.stamps for all to authenticated
  using (restaurant_id = public.my_restaurant()) with check (restaurant_id = public.my_restaurant());
drop policy if exists payments_staff_all on public.payments;
create policy payments_staff_all on public.payments for all to authenticated
  using (restaurant_id = public.my_restaurant()) with check (restaurant_id = public.my_restaurant());
drop policy if exists feedback_staff_read on public.feedback;
create policy feedback_staff_read on public.feedback for select to authenticated
  using (restaurant_id = public.my_restaurant());
drop policy if exists menu_owner_write on public.menu_items;
create policy menu_owner_write on public.menu_items for all to authenticated
  using (restaurant_id = public.my_restaurant() and public.my_role() = 'owner')
  with check (restaurant_id = public.my_restaurant() and public.my_role() = 'owner');
drop policy if exists tables_staff_read on public.restaurant_tables;
create policy tables_staff_read on public.restaurant_tables for select to authenticated
  using (restaurant_id = public.my_restaurant());

-- Realtime: kitchen/cashier/owner/customer-ticket live updates
do $$ begin
  alter publication supabase_realtime add table public.orders;
exception when duplicate_object then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.order_items;
exception when duplicate_object then null; end $$;

-- Seed restaurant (edit coords/wifi/place id when owner confirms)
insert into public.restaurants (name, slug, whatsapp, phone, address, lat, lng, gps_radius_m)
values ('M24 Pizza','m24-pizza','923152582709','+923152582709',
        'Shop #3, Mehboob Plaza, Sector 2 Market, Gulshanabad, Rawalpindi',
        33.5330183, 73.0568808, 500)
on conflict (slug) do nothing;
insert into public.restaurant_tables (restaurant_id, table_no)
select id, t from public.restaurants, generate_series(1,4) t where slug='m24-pizza'
on conflict do nothing;
-- After running: copy restaurants.id for slug m24-pizza = CONFIG.supabase.restaurantId
