-- M24 Pizza — customer online payment claim (final16)
--
-- Flow (no waiter, no merchant API yet):
--   Customer taps Request bill -> bill on their phone with branch
--   JazzCash/Easypaisa number + exact total -> pays in that app ->
--   taps "I have paid".
--   This function records that claim as payment.state = 'pending'
--   ONLY. It can never mark an order paid. A fake "I have paid" tap
--   stays pending.
--   Cashier checks the actual JazzCash/Easypaisa account history and
--   taps "Money received" on the cashier page (authenticated PATCH,
--   existing RLS) — only then paid = true and the table clears.
--   Customer ticket polls m24_order_status and then shows Paid.
--
-- Safety: exact client_ref match only (unguessable per-order ref),
-- unpaid + not-cancelled orders only, provider whitelist, amount is
-- taken from the server order total (customer cannot claim another
-- amount), repeat claim for the same provider is de-duplicated.
-- Do NOT add an anon UPDATE policy on public.orders.
-- Run this whole file once in Supabase SQL Editor.

create or replace function public.m24_payment_claim(
  p_restaurant_id uuid,
  p_client_ref text,
  p_provider text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n jsonb;
  pay jsonb;
  now_ms bigint;
  req_id text;
begin
  if p_restaurant_id is null
     or p_client_ref is null
     or length(p_client_ref) < 12
     or length(p_client_ref) > 180
     or p_provider not in ('jazzcash', 'easypaisa') then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;

  now_ms := (extract(epoch from clock_timestamp()) * 1000)::bigint;

  for r in
    select o.id, o.status, o.total, o.notes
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

      pay := coalesce(n -> 'payment', '{}'::jsonb);

      -- Same provider already pending: de-duplicate repeat taps.
      if pay ->> 'state' = 'pending'
         and pay ->> 'provider' = p_provider
         and pay ->> 'source' = 'customer' then
        return jsonb_build_object(
          'ok', true, 'duplicate', true, 'state', 'pending',
          'provider', p_provider, 'amount', r.total,
          'request_id', pay ->> 'requestId',
          'table', n ->> 'table', 'status', r.status);
      end if;

      req_id := coalesce(nullif(pay ->> 'requestId', ''),
        'M24-' || upper(substr(md5(p_client_ref || now_ms::text), 1, 10)));

      pay := jsonb_build_object(
        'state', 'pending',
        'method', 'Online',
        'provider', p_provider,
        'amount', r.total,
        'claimedAt', now_ms,
        'requestId', req_id,
        'source', 'customer',
        'claimSent', true,
        'ackAt', null
      );

      n := jsonb_set(n, array['payment'], pay, true);
      n := jsonb_set(n, array['payMethod'], '"Online"'::jsonb, true);
      n := jsonb_set(n, array['paid'], 'false'::jsonb, true);
      n := jsonb_set(n, array['billRequestedAt'], to_jsonb(now_ms), true);
      n := jsonb_set(n, array['billAckAt'], 'null'::jsonb, true);

      update public.orders set notes = n::text where id = r.id;

      return jsonb_build_object(
        'ok', true, 'duplicate', false, 'state', 'pending',
        'provider', p_provider, 'amount', r.total,
        'request_id', req_id,
        'table', n ->> 'table', 'status', r.status, 'at', now_ms);
    end if;
  end loop;

  return jsonb_build_object('ok', false, 'error', 'order_not_found');
end;
$$;

revoke all on function public.m24_payment_claim(uuid, text, text) from public;
grant execute on function public.m24_payment_claim(uuid, text, text) to anon, authenticated;

-- Verification after running (use a real test order's client_ref):
-- select public.m24_payment_claim(
--   'b339d890-7be6-4b2d-970e-f91b15cbc42b'::uuid,
--   'm24-REPLACE-WITH-REAL-CLIENT-REF', 'jazzcash');
-- Expect {"ok": true, "state": "pending", ...} and paid still false.
-- Wrong ref = {"ok": false, "error": "order_not_found"}.
