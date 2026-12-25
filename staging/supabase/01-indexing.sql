-- M24 Pizza — STAGING SQL 1 of 2: database indexing
-- Run in Supabase SQL Editor. Idempotent (safe to re-run).
-- No secrets in this file. Does not change any data or policy.
--
-- Why: kitchen/cashier poll orders by restaurant + newest first;
-- price load reads menu/deals by restaurant + item_key; customer
-- status/claim RPCs search orders.notes for the client_ref;
-- marketing reads customers by restaurant + phone.
--
-- Note: plain CREATE INDEX briefly locks writes on that table.
-- Tables are small now, so this is seconds. When orders is large,
-- run each statement separately with CREATE INDEX CONCURRENTLY
-- instead (cannot run inside a transaction block).

-- Orders: kitchen/cashier/owner list (restaurant, newest first)
create index if not exists orders_restaurant_created_idx
  on public.orders (restaurant_id, created_at desc);

-- Orders: status boards (waiting/new/preparing/ready/served)
create index if not exists orders_restaurant_status_created_idx
  on public.orders (restaurant_id, status, created_at desc);

-- Orders: waiting-order limit check per restaurant
create index if not exists orders_waiting_idx
  on public.orders (restaurant_id, created_at desc)
  where status = 'waiting';

-- Orders: client_ref lookup inside notes JSON (status / service /
-- payment-claim RPCs use position(client_ref in notes)).
-- Trigram index makes that substring search use an index instead
-- of scanning every order.
create extension if not exists pg_trgm;
create index if not exists orders_notes_trgm_idx
  on public.orders using gin (notes gin_trgm_ops);

-- Orders: delivery / marketing phone lookups (only rows with phone)
create index if not exists orders_customer_phone_idx
  on public.orders (restaurant_id, customer_phone)
  where customer_phone is not null;

-- Menu + deals: price load and owner price save
create index if not exists menu_items_restaurant_available_idx
  on public.menu_items (restaurant_id, is_available);
create index if not exists deals_restaurant_active_idx
  on public.deals (restaurant_id, is_active);
-- (unique restaurant+item_key indexes already exist from
--  prices-seed.sql: menu_items_restaurant_key, deals_restaurant_key)

-- Customers / marketing (table exists after marketing.sql)
do $$ begin
  if to_regclass('public.customers') is not null then
    execute 'create index if not exists customers_restaurant_phone_idx
               on public.customers (restaurant_id, phone)';
    execute 'create index if not exists customers_consented_idx
               on public.customers (restaurant_id, consent_at desc)
               where marketing_consent = true';
  end if;
end $$;

-- Refresh planner statistics after adding indexes
analyze public.orders;
analyze public.menu_items;
analyze public.deals;

-- Verify (expect the index names above):
-- select indexname, tablename from pg_indexes
--  where schemaname = 'public' order by tablename, indexname;
