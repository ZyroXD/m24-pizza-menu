-- M24 marketing list: card/online mobile capture + deals consent.
-- Run once in Supabase SQL Editor. Safe to re-run.
-- Until this is run, the site still saves consent in orders.notes JSON
-- and in the cashier device local list, and tries a minimal customers row.

create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  name text,
  phone text not null,
  created_at timestamptz not null default now(),
  unique (restaurant_id, phone)
);

alter table public.customers add column if not exists marketing_consent boolean not null default false;
alter table public.customers add column if not exists consent_at timestamptz;
alter table public.customers add column if not exists source text;
alter table public.customers add column if not exists last_payment_method text;
alter table public.customers add column if not exists last_paid_at timestamptz;
alter table public.customers add column if not exists total_spent int;

alter table public.customers enable row level security;

-- Staff/owner (authenticated) manage the marketing list for M24.
-- Customers (anon) get NO read access to phone numbers.
drop policy if exists customers_staff_all on public.customers;
create policy customers_staff_all on public.customers
  for all to authenticated
  using (restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b')
  with check (restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b');

-- Thank-you queue + nearby alerts need no table:
-- thank-you state rides in orders.notes (thankYou), nearby is browser opt-in.
-- Real auto-send needs WhatsApp Business API; real closed-phone geofence
-- needs an installed app / web-push service.
