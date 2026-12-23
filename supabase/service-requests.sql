-- M24 Pizza — call waiter / request bill sync (final7)
--
-- Problem: customers are anon and RLS correctly prevents them from
-- UPDATEing public.orders, so a "Call waiter" tap could never reach
-- the kitchen/cashier devices (it only toasted on the customer phone,
-- with no sound anywhere).
--
-- Solution: one narrow SECURITY DEFINER function. The customer phone
-- sends the exact client_ref it generated when placing the order plus
-- kind = 'waiter' or 'bill'. The function stamps waiterCalledAt /
-- billRequestedAt (epoch ms) into that one order's notes JSON.
-- Kitchen/cashier polling then sees the timestamp change and rings a
-- loud bell + banner + vibration. Staff acknowledge by clearing via
-- waiterAckAt / billAckAt in notes (authenticated PATCH, existing RLS).
--
-- Safety: exact client_ref match only, unpaid + not-cancelled orders
-- only, repeat taps within 20s are de-duplicated, no other fields can
-- be changed through this function. Do NOT add an anon UPDATE policy.
-- Run this whole file once in Supabase SQL Editor.

create or replace function public.m24_service_request(
  p_restaurant_id uuid,
  p_client_ref text,
  p_kind text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n jsonb;
  ts_key text;
  ack_key text;
  now_ms bigint;
  prev_ms bigint;
begin
  if p_restaurant_id is null
     or p_client_ref is null
     or length(p_client_ref) < 12
     or length(p_client_ref) > 180
     or p_kind not in ('waiter', 'bill') then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;

  ts_key := case when p_kind = 'waiter' then 'waiterCalledAt' else 'billRequestedAt' end;
  ack_key := case when p_kind = 'waiter' then 'waiterAckAt' else 'billAckAt' end;
  now_ms := (extract(epoch from clock_timestamp()) * 1000)::bigint;

  for r in
    select o.id, o.status, o.notes
      from public.orders o
     where o.restaurant_id = p_restaurant_id
       and o.notes is not null
       and position(p_client_ref in o.notes) > 0
     order by o.created_at desc
     limit 20
     for update
  loop
    begin
      n := r.notes::jsonb;
    exception when others then
      continue;
    end;

    if n ->> 'client_ref' = p_client_ref then
      if r.status = 'cancelled' or coalesce((n ->> 'paid')::boolean, false) then
        return jsonb_build_object('ok', false, 'error', 'order_closed');
      end if;

      prev_ms := case
        when (n ->> ts_key) ~ '^[0-9]+$' then (n ->> ts_key)::bigint
        else 0
      end;

      -- De-duplicate frantic repeat taps: same alert already ringing.
      if prev_ms > 0 and now_ms - prev_ms < 20000
         and prev_ms > coalesce(
               case when (n ->> ack_key) ~ '^[0-9]+$'
                    then (n ->> ack_key)::bigint else 0 end, 0) then
        return jsonb_build_object(
          'ok', true, 'duplicate', true, 'kind', p_kind,
          'table', n ->> 'table', 'status', r.status, 'at', prev_ms);
      end if;

      n := jsonb_set(n, array[ts_key], to_jsonb(now_ms), true);
      n := jsonb_set(n, array[ack_key], 'null'::jsonb, true);
      if p_kind = 'waiter' then
        n := jsonb_set(n, array['waiterCalled'], 'true'::jsonb, true);
      end if;

      update public.orders set notes = n::text where id = r.id;

      return jsonb_build_object(
        'ok', true, 'duplicate', false, 'kind', p_kind,
        'table', n ->> 'table', 'status', r.status, 'at', now_ms);
    end if;
  end loop;

  return jsonb_build_object('ok', false, 'error', 'order_not_found');
end;
$$;

revoke all on function public.m24_service_request(uuid, text, text) from public;
grant execute on function public.m24_service_request(uuid, text, text) to anon, authenticated;

-- Also refresh the customer status lookup so the ticket can show
-- "Waiter called / Bill requested" and staff acknowledgement.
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
          then (n ->> 'billReadyAt')::bigint else null end,
        'served_at', case
          when (n ->> 'servedAt') ~ '^[0-9]+$'
          then (n ->> 'servedAt')::bigint else null end,
        'waiter_called_at', case
          when (n ->> 'waiterCalledAt') ~ '^[0-9]+$'
          then (n ->> 'waiterCalledAt')::bigint else null end,
        'waiter_ack_at', case
          when (n ->> 'waiterAckAt') ~ '^[0-9]+$'
          then (n ->> 'waiterAckAt')::bigint else null end,
        'bill_requested_at', case
          when (n ->> 'billRequestedAt') ~ '^[0-9]+$'
          then (n ->> 'billRequestedAt')::bigint else null end,
        'bill_ack_at', case
          when (n ->> 'billAckAt') ~ '^[0-9]+$'
          then (n ->> 'billAckAt')::bigint else null end
      );
    end if;
  end loop;

  return null;
end;
$$;

revoke all on function public.m24_order_status(uuid, text) from public;
grant execute on function public.m24_order_status(uuid, text) to anon, authenticated;

-- Verification after running (use a real test order's client_ref):
-- select public.m24_service_request(
--   'b339d890-7be6-4b2d-970e-f91b15cbc42b'::uuid,
--   'm24-REPLACE-WITH-REAL-CLIENT-REF', 'waiter');
-- Expect {"ok": true, ...}; wrong ref = {"ok": false, ...}.
