-- M24 Pizza — STAGING SQL 2 of 2: row level security tightening,
-- private payment-screenshot storage, webhook events, feature flags.
-- Run in Supabase SQL Editor AFTER 01-indexing.sql. Idempotent.
-- No secrets in this file. Never put the service_role key in the
-- website or in chat; it belongs only in Edge Function secrets.
--
-- BEFORE RUNNING, confirm in Authentication > Users that both exist:
--   staff@m24.local   owner@m24.local
-- This file seeds profiles from those users and STOPS with an error
-- if either is missing, before touching any policy. That stop is
-- deliberate: tightening RLS with no profiles would lock staff out.
--
-- What changes:
-- * Before: ANY signed-in account could read/update all M24 orders
--   and customers (public sign-up would be a hole).
-- * After: only accounts with a profiles row for this restaurant.
--   Staff/kitchen/cashier: orders + customers read/update.
--   Owner only: menu/deal price writes, feature-flag writes.
-- * Customers (anon) unchanged: insert a waiting order only,
--   read public menu/deals, narrow RPCs by exact client_ref.
--   Anon still CANNOT select orders/customers/screenshots.
-- * Payment screenshots: PRIVATE bucket, JPG/PNG/WebP only,
--   3 MB limit enforced by storage itself. No anon policy at all:
--   upload goes through the payment-screenshot Edge Function
--   (service role, server-side validation), staff read via policy.
-- * Webhook events: table with RLS and NO client policies.
--   Only the payment-webhook Edge Function (service role, after
--   HMAC signature verification) can write/read it.

create extension if not exists pgcrypto;

-- ---------- profiles (who is staff / owner) ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  restaurant_id uuid not null,
  role text not null check (role in ('owner','staff','kitchen','cashier')),
  email text,
  created_at timestamptz not null default now()
);

-- Seed from existing auth users. Restaurant id is the live M24 row.
insert into public.profiles (id, restaurant_id, role, email)
select u.id, 'b339d890-7be6-4b2d-970e-f91b15cbc42b', 'staff', u.email
  from auth.users u where lower(u.email) = 'staff@m24.local'
on conflict (id) do update
  set restaurant_id = excluded.restaurant_id, role = 'staff', email = excluded.email;

insert into public.profiles (id, restaurant_id, role, email)
select u.id, 'b339d890-7be6-4b2d-970e-f91b15cbc42b', 'owner', u.email
  from auth.users u where lower(u.email) = 'owner@m24.local'
on conflict (id) do update
  set restaurant_id = excluded.restaurant_id, role = 'owner', email = excluded.email;

-- Safety stop: do not tighten anything until both profiles exist.
do $$ begin
  if (select count(*) from public.profiles
       where restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b'
         and role in ('staff','owner')) < 2 then
    raise exception 'STOP: staff@m24.local and/or owner@m24.local missing in Authentication > Users. Create them first, then re-run. No policies were changed.';
  end if;
end $$;

-- Role helpers (security definer avoids RLS recursion on profiles)
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as
$$ select role from public.profiles where id = auth.uid() $$;

create or replace function public.my_restaurant() returns uuid
language sql stable security definer set search_path = public as
$$ select restaurant_id from public.profiles where id = auth.uid() $$;

revoke all on function public.my_role() from public;
revoke all on function public.my_restaurant() from public;
grant execute on function public.my_role() to authenticated;
grant execute on function public.my_restaurant() to authenticated;

alter table public.profiles enable row level security;
drop policy if exists profiles_self_read on public.profiles;
create policy profiles_self_read on public.profiles
  for select to authenticated using (id = auth.uid());
-- No insert/update/delete policy: profiles are managed in SQL
-- Editor / dashboard only, never from the website.

-- ---------- orders: profile-scoped staff access ----------
alter table public.orders enable row level security;

-- Anon customer insert stays, with sane bounds.
drop policy if exists orders_anon_insert on public.orders;
create policy orders_anon_insert on public.orders
  for insert to anon
  with check (
    restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b'
    and status = 'waiting'
    and total >= 0 and total <= 100000
    and (notes is null or length(notes) <= 20000)
  );

-- Replace "any authenticated" with "profile of this restaurant".
drop policy if exists orders_staff_select on public.orders;
create policy orders_staff_select on public.orders
  for select to authenticated
  using (restaurant_id = public.my_restaurant());

drop policy if exists orders_staff_update on public.orders;
create policy orders_staff_update on public.orders
  for update to authenticated
  using (restaurant_id = public.my_restaurant())
  with check (restaurant_id = public.my_restaurant());

-- No anon select/update/delete policy on orders. Ever.

-- ---------- customers / marketing: profile-scoped ----------
do $$ begin
  if to_regclass('public.customers') is not null then
    execute 'alter table public.customers enable row level security';
    execute 'drop policy if exists customers_staff_all on public.customers';
    execute $p$create policy customers_staff_all on public.customers
      for all to authenticated
      using (restaurant_id = public.my_restaurant())
      with check (restaurant_id = public.my_restaurant())$p$;
  end if;
end $$;

-- ---------- menu / deals: public read, owner-only write ----------
alter table public.menu_items enable row level security;
alter table public.deals enable row level security;
-- Public read policies (menu_public_read / deals_public_read) and
-- restrictive owner-only write policies already exist from
-- prices-seed.sql and are kept. Re-assert the owner check so it
-- also covers the profile role, not only the email:
drop policy if exists menu_owner_update on public.menu_items;
create policy menu_owner_update on public.menu_items
  for update to authenticated
  using (restaurant_id = public.my_restaurant() and public.my_role() = 'owner')
  with check (restaurant_id = public.my_restaurant() and public.my_role() = 'owner');

drop policy if exists deals_owner_update on public.deals;
create policy deals_owner_update on public.deals
  for update to authenticated
  using (restaurant_id = public.my_restaurant() and public.my_role() = 'owner')
  with check (restaurant_id = public.my_restaurant() and public.my_role() = 'owner');

-- ---------- feature flags (server copy) ----------
create table if not exists public.feature_flags (
  key text primary key,
  enabled boolean not null default false,
  description text,
  updated_at timestamptz not null default now()
);
insert into public.feature_flags (key, enabled, description) values
  ('payment_screenshot', true,  'Show + validate screenshot field in bill box'),
  ('screenshot_upload',  false, 'Private upload via Edge Function (enable after deploy + test)'),
  ('error_tracking',     true,  'Client error log'),
  ('webhook_verify',     true,  'Check payment status / signed merchant webhook')
on conflict (key) do nothing;

alter table public.feature_flags enable row level security;
drop policy if exists flags_public_read on public.feature_flags;
create policy flags_public_read on public.feature_flags
  for select using (true);
drop policy if exists flags_owner_update on public.feature_flags;
create policy flags_owner_update on public.feature_flags
  for update to authenticated
  using (public.my_role() = 'owner')
  with check (public.my_role() = 'owner');

-- ---------- payment screenshots: metadata + private bucket ----------
create table if not exists public.payment_screenshots (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null,
  order_id uuid references public.orders(id) on delete set null,
  client_ref text not null,
  storage_path text not null unique,
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp')),
  bytes int not null check (bytes > 0 and bytes <= 3145728),
  width int, height int,
  -- Screenshot is evidence for the cashier, never proof of payment.
  -- Only cashier confirmation (or a verified merchant webhook)
  -- may mark an order paid; this table cannot do it.
  created_at timestamptz not null default now()
);
create index if not exists payment_screenshots_client_ref_idx
  on public.payment_screenshots (restaurant_id, client_ref, created_at desc);

alter table public.payment_screenshots enable row level security;
drop policy if exists screenshots_staff_read on public.payment_screenshots;
create policy screenshots_staff_read on public.payment_screenshots
  for select to authenticated
  using (restaurant_id = public.my_restaurant());
-- No anon policy, no client insert policy: rows are written by the
-- payment-screenshot Edge Function with the service role after it
-- re-validates type/size/magic bytes on the server.

-- Private bucket. public=false means no public URL works;
-- staff view files through short-lived signed URLs only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('payment-screenshots', 'payment-screenshots', false, 3145728,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = false,
      file_size_limit = 3145728,
      allowed_mime_types = array['image/jpeg','image/png','image/webp'];

-- Staff/owner of this restaurant may read screenshot files.
-- (Path convention: <restaurant_id>/<yyyy>/<mm>/<uuid>.jpg)
drop policy if exists screenshots_bucket_staff_read on storage.objects;
create policy screenshots_bucket_staff_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'payment-screenshots'
    and (storage.foldername(name))[1] = public.my_restaurant()::text
  );
-- No insert/update/delete policy for clients: uploads/deletes go
-- through the Edge Function (service role bypasses RLS server-side).

-- ---------- webhook events (verified merchant callbacks) ----------
create table if not exists public.webhook_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (provider in ('jazzcash','easypaisa')),
  event_id text not null,
  order_id uuid references public.orders(id) on delete set null,
  client_ref text,
  amount int check (amount is null or amount >= 0),
  signature_ok boolean not null default false,
  processed_at timestamptz,
  payload jsonb,
  created_at timestamptz not null default now(),
  unique (provider, event_id)  -- idempotency: replay = no double-pay
);
alter table public.webhook_events enable row level security;
-- Deliberately NO policies: anon/authenticated clients get nothing.
-- Only the payment-webhook Edge Function (service role) touches it,
-- and only after HMAC signature verification with the merchant
-- secret stored in function secrets — never in website code.

-- ---------- verify after running ----------
-- 1) Profiles seeded:
--    select email, role from public.profiles;
-- 2) Policies:
--    select tablename, policyname, roles, cmd from pg_policies
--     where schemaname in ('public','storage') order by 1,2;
-- 3) Bucket private:
--    select id, public, file_size_limit, allowed_mime_types
--      from storage.buckets where id = 'payment-screenshots';
-- 4) With the publishable (anon) key, these must return [] / error:
--    GET /rest/v1/orders?select=*        -> []
--    GET /rest/v1/customers?select=*     -> []
--    GET /rest/v1/payment_screenshots    -> []
--    GET /rest/v1/webhook_events         -> []
-- 5) IMPORTANT manual step SQL cannot do: Supabase Dashboard >
--    Authentication > Sign In / Providers > Email: turn OFF
--    "Allow new users to sign up". With profiles RLS a stranger
--    account now sees nothing, but sign-ups should still be off.
