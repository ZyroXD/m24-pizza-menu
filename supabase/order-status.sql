-- M24 Pizza — customer order-status lookup (final5)
--
-- Problem: customers are anon and RLS correctly prevents them from
-- SELECTing public.orders. That protects every customer's name, phone,
-- address and revenue, but it also means a customer phone cannot learn
-- that the kitchen moved their order to Preparing / Ready / Served.
--
-- Solution: one narrow SECURITY DEFINER function. The customer phone
-- sends the exact client_ref it generated when placing the order
-- (stored only on that phone + inside orders.notes). The function
-- returns status/paid fields for that one order only — never name,
-- phone, address, items or any other customer's order.
--
-- Do NOT replace this with an anon SELECT policy on public.orders.
-- Run this whole file once in Supabase SQL Editor.

create or replace function public.m24_order_status(
  p_restaurant_id uuid,
  p_client_ref text
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r record;
  n jsonb;
begin
  if p_restaurant_id is null
     or p_client_ref is null
     or length(p_client_ref) < 12
     or length(p_client_ref) > 180 then
    return null;
  end if;

  -- notes is text containing JSON written by the site adapter.
  -- The position() pre-filter keeps this cheap; the exact client_ref
  -- check below prevents substring matches from leaking another order.
  for r in
    select o.status, o.total, o.created_at, o.notes
      from public.orders o
     where o.restaurant_id = p_restaurant_id
       and o.notes is not null
       and position(p_client_ref in o.notes) > 0
     order by o.created_at desc
     limit 20
  loop
    begin
      n := r.notes::jsonb;
    exception when others then
      continue;
    end;

    if n ->> 'client_ref' = p_client_ref then
      return jsonb_build_object(
        'status', r.status,
        'total', r.total,
        'created_at', r.created_at,
        'paid', coalesce((n ->> 'paid')::boolean, false),
        'pay_method', nullif(n ->> 'payMethod', ''),
        'paid_total', case
          when (n ->> 'paidTotal') ~ '^-?[0-9]+(\.[0-9]+)?$'
          then (n ->> 'paidTotal')::numeric
          else null
        end,
        'payment', n -> 'payment',
        'bill_ready_at', case
          when (n ->> 'billReadyAt') ~ '^[0-9]+$'
          then (n ->> 'billReadyAt')::bigint
          else null
        end,
        'served_at', case
          when (n ->> 'servedAt') ~ '^[0-9]+$'
          then (n ->> 'servedAt')::bigint
          else null
        end
      );
    end if;
  end loop;

  return null;
end;
$$;

revoke all on function public.m24_order_status(uuid, text) from public;
grant execute on function public.m24_order_status(uuid, text) to anon, authenticated;

-- Verification after running (replace the ref with a real test order's
-- client_ref from orders.notes; expect one JSON object, wrong ref = null):
-- select public.m24_order_status(
--   'b339d890-7be6-4b2d-970e-f91b15cbc42b'::uuid,
--   'm24-REPLACE-WITH-REAL-CLIENT-REF'
-- );
