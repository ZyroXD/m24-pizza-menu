-- M24 final47 server throttling (run once in Supabase SQL Editor).
-- Client throttling (index.html THROTTLE) only coalesces honest phones;
-- THIS is the enforcement a tampered client cannot bypass.
-- Already live before final47 (verified in repo, re-asserted here
-- idempotently): orders_rate_limit_trg = 30 orders/min/restaurant +
-- 5 waiting orders/table/30min; m24_service_request dedupes repeat
-- waiter/bill taps for 20s; m24_payment_claim dedupes repeat claims.
-- final47 adds: 6 orders/phone/10min (delivery spam), duplicate
-- client_ref rejection (double-tap / retry cannot create 2 orders),
-- and a fixed-window throttle bucket table for future server/Edge use.
-- Order/payment taps are NOT delayed for normal customers: limits only
-- trip on flood-level repeats.

create index if not exists orders_restaurant_created_idx
  on public.orders (restaurant_id, created_at desc);
create index if not exists orders_restaurant_phone_created_idx
  on public.orders (restaurant_id, customer_phone, created_at desc)
  where customer_phone is not null;

-- Fixed-window buckets. No client policies = anon/authenticated cannot
-- read or write it directly; only SECURITY DEFINER functions below
-- (and service_role / future Edge Functions) can use it, so an attacker
-- cannot fill somebody else's bucket through the API.
create table if not exists public.throttle_buckets (
  bucket text primary key,
  window_start timestamptz not null default now(),
  hits int not null default 0
);
alter table public.throttle_buckets enable row level security;
-- Owner may inspect buckets in the dashboard/API if final43 ran.
do $$
begin
  if exists (select 1 from pg_proc p join pg_namespace n
             on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname = 'm24_is_owner') then
    execute 'drop policy if exists throttle_owner_read on public.throttle_buckets';
    execute 'create policy throttle_owner_read on public.throttle_buckets '
         || 'for select to authenticated using (public.m24_is_owner())';
  end if;
end $$;

-- Returns true while under the limit, false once exceeded.
-- Internal only: execute is revoked from every client role.
create or replace function public.m24_throttle_hit(
  p_bucket text, p_limit int, p_window_seconds int)
returns boolean
language plpgsql security definer set search_path = public as $$
declare v_hits int;
begin
  if p_bucket is null or length(p_bucket) > 160
     or p_limit < 1 or p_window_seconds < 1 then
    return false;
  end if;
  insert into public.throttle_buckets(bucket, window_start, hits)
  values (p_bucket, now(), 1)
  on conflict (bucket) do update set
    window_start = case
      when public.throttle_buckets.window_start
           < now() - make_interval(secs => p_window_seconds)
      then now() else public.throttle_buckets.window_start end,
    hits = case
      when public.throttle_buckets.window_start
           < now() - make_interval(secs => p_window_seconds)
      then 1 else public.throttle_buckets.hits + 1 end
  returning hits into v_hits;
  return v_hits <= p_limit;
end $$;
revoke all on function public.m24_throttle_hit(text, int, int)
  from public, anon, authenticated;

-- Extended order throttle (replaces rate-limits.sql version; same
-- trigger name, safe to run over it).
create or replace function public.orders_rate_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_table text := '';
  v_ref text := '';
  v_recent int;
  v_waiting int;
  v_phone int;
begin
  begin
    v_table := coalesce(new.notes::jsonb ->> 'table', '');
    v_ref := coalesce(new.notes::jsonb ->> 'client_ref', '');
  exception when invalid_text_representation then
    v_table := ''; v_ref := ''; -- other constraints handle bad notes
  end;

  -- Duplicate submit guard: same client_ref can never order twice.
  if length(v_ref) >= 12 and exists (
       select 1 from public.orders
        where restaurant_id = new.restaurant_id
          and notes is not null
          and position(v_ref in notes) > 0
          and created_at > now() - interval '2 hours') then
    raise exception 'duplicate_order: this order was already placed'
      using errcode = 'P0001';
  end if;

  -- Flood guard: max 30 orders/minute for the whole restaurant.
  select count(*) into v_recent from public.orders
   where restaurant_id = new.restaurant_id
     and created_at > now() - interval '1 minute';
  if v_recent >= 30 then
    raise exception 'rate_limited: too many orders, please wait a minute'
      using errcode = 'P0001';
  end if;

  -- Fake-order guard: max 5 waiting orders per table / 30 minutes.
  if v_table <> '' then
    select count(*) into v_waiting from public.orders
     where restaurant_id = new.restaurant_id
       and status = 'waiting'
       and notes::jsonb ->> 'table' = v_table
       and created_at > now() - interval '30 minutes';
    if v_waiting >= 5 then
      raise exception 'rate_limited: table already has waiting orders, please call the waiter'
        using errcode = 'P0001';
    end if;
  end if;

  -- Delivery spam guard: max 6 orders per phone / 10 minutes.
  if new.customer_phone is not null and length(trim(new.customer_phone)) >= 7 then
    select count(*) into v_phone from public.orders
     where restaurant_id = new.restaurant_id
       and customer_phone = new.customer_phone
       and created_at > now() - interval '10 minutes';
    if v_phone >= 6 then
      raise exception 'rate_limited: too many orders from this number, please wait a few minutes'
        using errcode = 'P0001';
    end if;
  end if;

  return new;
end $$;

drop trigger if exists orders_rate_limit_trg on public.orders;
create trigger orders_rate_limit_trg
  before insert on public.orders
  for each row execute function public.orders_rate_limit();

-- Verify after running: trigger present + buckets locked down.
select tgname as trigger_name from pg_trigger
 where tgrelid = 'public.orders'::regclass and not tgisinternal
 order by tgname;
select relrowsecurity as throttle_buckets_rls_on
  from pg_class where oid = 'public.throttle_buckets'::regclass;
