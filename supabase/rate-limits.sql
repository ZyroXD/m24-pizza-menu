-- M24 server-side rate limits (run in Supabase SQL Editor).
-- Client limiter in index.html is only a first layer (clearing site
-- data resets it). This trigger is the real enforcement for orders.
-- Also set Supabase Dashboard > Authentication > Rate Limits:
-- sign-in / token refresh limits for staff@m24.local + owner@m24.local.
-- RLS already: anon can INSERT orders only; staff/owner Auth reads.

create index if not exists orders_restaurant_created_idx
  on public.orders (restaurant_id, created_at desc);

create or replace function public.orders_rate_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_table text := coalesce(new.notes::jsonb ->> 'table', '');
  v_recent int;
  v_waiting int;
begin
  -- Max 30 orders/minute for the whole restaurant (spam flood guard)
  select count(*) into v_recent from public.orders
   where restaurant_id = new.restaurant_id
     and created_at > now() - interval '1 minute';
  if v_recent >= 30 then
    raise exception 'rate_limited: too many orders, please wait a minute'
      using errcode = 'P0001';
  end if;

  -- Max 5 waiting (unconfirmed) orders per table: fake-order guard.
  -- Waiter confirms "Guest is here" to move them out of waiting.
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

  return new;
exception when invalid_text_representation then
  return new; -- notes not JSON: let other constraints handle it
end $$;

drop trigger if exists orders_rate_limit_trg on public.orders;
create trigger orders_rate_limit_trg
  before insert on public.orders
  for each row execute function public.orders_rate_limit();
