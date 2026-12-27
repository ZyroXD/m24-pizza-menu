-- M24 final50: Cash/Online pay-bill window support.
-- 1) Bank provider + screenshot REQUIRED (claim RPCs unchanged except bank;
--    frontend blocks claim without screenshot, screenshot RPC is the path).
-- 2) Screenshot retention: cashier 48 hours, owner 1 month, then image
--    deleted, transaction-history row remains.
-- 3) Cash payment waiter call kind='cash' (kitchen+cashier notification).
-- Idempotent. Run once in Supabase SQL Editor.

alter table public.payment_screenshots
  add column if not exists provider text,
  add column if not exists amount numeric,
  add column if not exists cashier_visible_until timestamptz,
  add column if not exists owner_visible_until timestamptz,
  add column if not exists image_deleted_at timestamptz;
alter table public.payment_screenshots alter column image_data drop not null;
update public.payment_screenshots set
  cashier_visible_until=coalesce(cashier_visible_until,created_at+interval '48 hours'),
  owner_visible_until=coalesce(owner_visible_until,created_at+interval '1 month')
where cashier_visible_until is null or owner_visible_until is null;

-- RLS read with retention: staff (cashier/kitchen login) 48h, owner 1 month.
drop policy if exists screenshots_staff_owner_read on public.payment_screenshots;
drop policy if exists screenshots_staff_read on public.payment_screenshots;
drop policy if exists screenshots_retention_read on public.payment_screenshots;
create policy screenshots_retention_read on public.payment_screenshots
  for select to authenticated
  using (
    restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
    and image_data is not null and image_deleted_at is null
    and (
      (lower(coalesce(auth.jwt()->>'email',''))='owner@m24.local'
        and now() < coalesce(owner_visible_until,created_at+interval '1 month'))
      or
      (lower(coalesce(auth.jwt()->>'email',''))='staff@m24.local'
        and now() < coalesce(cashier_visible_until,created_at+interval '48 hours'))
    )
  );

-- Cleanup: after 1 month delete image only, keep history row.
create or replace function public.m24_cleanup_payment_screenshots()
returns int language plpgsql security definer set search_path=public as $$
declare n int;
begin
  update public.payment_screenshots
     set image_data=null,image_deleted_at=now(),updated_at=now()
   where image_data is not null
     and now() >= coalesce(owner_visible_until,created_at+interval '1 month');
  get diagnostics n=row_count; return n;
end $$;
revoke all on function public.m24_cleanup_payment_screenshots() from public,anon,authenticated;
-- Schedule daily if pg_cron exists; otherwise run function manually/Edge cron.
do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    perform cron.schedule('m24-screenshot-cleanup','17 3 * * *',
      'select public.m24_cleanup_payment_screenshots()');
  end if;
exception when others then null; end $$;
select public.m24_cleanup_payment_screenshots() as expired_images_deleted_now;

-- Screenshot claim: bank allowed, retention stamps, history fields.
create or replace function public.m24_payment_claim_screenshot(
  p_restaurant_id uuid,p_client_ref text,p_provider text,
  p_image_data text,p_width int,p_height int
) returns jsonb language plpgsql security definer set search_path=public as $$
declare r record;n jsonb;pay jsonb;now_ms bigint;req_id text;
begin
  if p_restaurant_id is null or p_client_ref is null
     or length(p_client_ref)<12 or length(p_client_ref)>180
     or p_provider not in ('jazzcash','easypaisa','bank')
     or p_image_data is null or p_image_data not like 'data:image/jpeg;base64,%'
     or length(p_image_data)<1000 or length(p_image_data)>300000
     or p_image_data ~ '[^A-Za-z0-9+/=,:;]'
     or coalesce(p_width,0)<1 or p_width>2000
     or coalesce(p_height,0)<1 or p_height>2000 then
    return jsonb_build_object('ok',false,'error','bad_screenshot'); end if;
  now_ms:=(extract(epoch from clock_timestamp())*1000)::bigint;
  for r in select o.id,o.status,o.total,o.notes from public.orders o
    where o.restaurant_id=p_restaurant_id and o.notes is not null
      and position(p_client_ref in o.notes)>0
    order by o.created_at desc limit 20 for update loop
    begin n:=r.notes::jsonb;exception when others then continue;end;
    if n->>'client_ref'=p_client_ref then
      if r.status='cancelled' or coalesce((n->>'paid')::boolean,false) then
        return jsonb_build_object('ok',false,'error','order_closed');end if;
      insert into public.payment_screenshots
        (restaurant_id,order_id,client_ref,image_data,width,height,provider,amount,
         cashier_visible_until,owner_visible_until,image_deleted_at,updated_at)
      values(p_restaurant_id,r.id,p_client_ref,p_image_data,p_width,p_height,p_provider,r.total,
         now()+interval '48 hours',now()+interval '1 month',null,now())
      on conflict(restaurant_id,client_ref) do update set
        image_data=excluded.image_data,width=excluded.width,height=excluded.height,
        order_id=excluded.order_id,provider=excluded.provider,amount=excluded.amount,
        cashier_visible_until=excluded.cashier_visible_until,
        owner_visible_until=excluded.owner_visible_until,image_deleted_at=null,updated_at=now();
      pay:=coalesce(n->'payment','{}'::jsonb);
      req_id:=coalesce(nullif(pay->>'requestId',''),'M24-'||upper(substr(md5(p_client_ref||now_ms::text),1,10)));
      pay:=jsonb_build_object('state','pending','method','Online','provider',p_provider,
        'amount',r.total,'claimedAt',now_ms,'requestId',req_id,'source','customer',
        'claimSent',true,'ackAt',null,'screenshotAt',now_ms,
        'screenshotCashierUntil',now_ms+172800000,
        'screenshotOwnerUntil',now_ms+2592000000);
      n:=jsonb_set(n,array['payment'],pay,true);
      n:=jsonb_set(n,array['payMethod'],'"Online"'::jsonb,true);
      n:=jsonb_set(n,array['paid'],'false'::jsonb,true);
      n:=jsonb_set(n,array['billRequestedAt'],to_jsonb(now_ms),true);
      n:=jsonb_set(n,array['billAckAt'],'null'::jsonb,true);
      update public.orders set notes=n::text where id=r.id;
      return jsonb_build_object('ok',true,'state','pending','screenshot',true,
        'provider',p_provider,'amount',r.total,'request_id',req_id,'at',now_ms);
    end if;
  end loop;
  return jsonb_build_object('ok',false,'error','order_not_found');
end $$;
revoke all on function public.m24_payment_claim_screenshot(uuid,text,text,text,int,int) from public;
grant execute on function public.m24_payment_claim_screenshot(uuid,text,text,text,int,int) to anon,authenticated;

-- Service request: add kind='cash' (cash payment, call waiter).
create or replace function public.m24_service_request(
  p_restaurant_id uuid,p_client_ref text,p_kind text
) returns jsonb language plpgsql security definer set search_path=public as $$
declare r record;n jsonb;ts_key text;ack_key text;now_ms bigint;prev_ms bigint;
begin
  if p_restaurant_id is null or p_client_ref is null
     or length(p_client_ref)<12 or length(p_client_ref)>180
     or p_kind not in ('waiter','bill','cash') then
    return jsonb_build_object('ok',false,'error','bad_request');end if;
  ts_key:=case p_kind when 'waiter' then 'waiterCalledAt'
                      when 'cash' then 'cashCalledAt' else 'billRequestedAt' end;
  ack_key:=case p_kind when 'waiter' then 'waiterAckAt'
                       when 'cash' then 'cashAckAt' else 'billAckAt' end;
  now_ms:=(extract(epoch from clock_timestamp())*1000)::bigint;
  for r in select o.id,o.status,o.notes from public.orders o
    where o.restaurant_id=p_restaurant_id and o.notes is not null
      and position(p_client_ref in o.notes)>0
    order by o.created_at desc limit 20 for update loop
    begin n:=r.notes::jsonb;exception when others then continue;end;
    if n->>'client_ref'=p_client_ref then
      if r.status='cancelled' or coalesce((n->>'paid')::boolean,false) then
        return jsonb_build_object('ok',false,'error','order_closed');end if;
      prev_ms:=case when (n->>ts_key)~'^[0-9]+$' then (n->>ts_key)::bigint else 0 end;
      if prev_ms>0 and now_ms-prev_ms<20000 and prev_ms>coalesce(
           case when (n->>ack_key)~'^[0-9]+$' then (n->>ack_key)::bigint else 0 end,0) then
        return jsonb_build_object('ok',true,'duplicate',true,'kind',p_kind,'at',prev_ms);end if;
      n:=jsonb_set(n,array[ts_key],to_jsonb(now_ms),true);
      n:=jsonb_set(n,array[ack_key],'null'::jsonb,true);
      if p_kind='waiter' then n:=jsonb_set(n,array['waiterCalled'],'true'::jsonb,true);end if;
      if p_kind='cash' then
        n:=jsonb_set(n,array['cashPaymentRequested'],'true'::jsonb,true);
        n:=jsonb_set(n,array['waiterCalled'],'true'::jsonb,true);
      end if;
      update public.orders set notes=n::text where id=r.id;
      return jsonb_build_object('ok',true,'duplicate',false,'kind',p_kind,'at',now_ms);
    end if;
  end loop;
  return jsonb_build_object('ok',false,'error','order_not_found');
end $$;
revoke all on function public.m24_service_request(uuid,text,text) from public;
grant execute on function public.m24_service_request(uuid,text,text) to anon,authenticated;

select 'final50 ready' as status,
 (select count(*) from public.payment_screenshots) as screenshot_history_rows;
