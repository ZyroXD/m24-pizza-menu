-- M24 Pizza — payment screenshot (final23). Run ONCE in Supabase SQL Editor.
-- Customer: Request bill -> pay -> add screenshot -> I have paid.
-- Screenshot is stored in a PRIVATE table (no anon read), attached to the
-- exact order by client_ref. Claim stays PENDING only — this file can
-- never mark an order paid. Cashier checks the actual JazzCash/Easypaisa
-- account, views screenshot, taps Money received. Owner can view too.
-- Also creates the private storage bucket for a future Edge Function
-- upload path (no client policies on it yet, so nothing can use it today).

create table if not exists public.payment_screenshots (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null,
  order_id uuid references public.orders(id) on delete set null,
  client_ref text not null,
  image_data text not null check (image_data like 'data:image/jpeg;base64,%'
    and length(image_data) between 1000 and 300000),
  width int check (width between 1 and 2000),
  height int check (height between 1 and 2000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (restaurant_id, client_ref)
);
alter table public.payment_screenshots enable row level security;

-- Staff + owner only can view. No anon policy: customers cannot read
-- screenshots (not even their own) through the API.
drop policy if exists screenshots_staff_owner_read on public.payment_screenshots;
create policy screenshots_staff_owner_read on public.payment_screenshots
  for select to authenticated
  using (
    restaurant_id = 'b339d890-7be6-4b2d-970e-f91b15cbc42b'
    and lower(coalesce(auth.jwt() ->> 'email','')) in ('staff@m24.local','owner@m24.local')
  );
-- No insert/update/delete client policy: writes only via RPC below.

create or replace function public.m24_payment_claim_screenshot(
  p_restaurant_id uuid, p_client_ref text, p_provider text,
  p_image_data text, p_width int, p_height int
) returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; n jsonb; pay jsonb; now_ms bigint; req_id text;
begin
  if p_restaurant_id is null or p_client_ref is null
     or length(p_client_ref) < 12 or length(p_client_ref) > 180
     or p_provider not in ('jazzcash','easypaisa')
     or p_image_data is null
     or p_image_data not like 'data:image/jpeg;base64,%'
     or length(p_image_data) < 1000 or length(p_image_data) > 300000
     or p_image_data ~ '[^A-Za-z0-9+/=,:;]'
     or coalesce(p_width,0) < 1 or p_width > 2000
     or coalesce(p_height,0) < 1 or p_height > 2000 then
    return jsonb_build_object('ok',false,'error','bad_screenshot');
  end if;
  now_ms := (extract(epoch from clock_timestamp())*1000)::bigint;
  for r in select o.id,o.status,o.total,o.notes from public.orders o
    where o.restaurant_id=p_restaurant_id and o.notes is not null
      and position(p_client_ref in o.notes)>0
    order by o.created_at desc limit 20 for update loop
    begin n:=r.notes::jsonb; exception when others then continue; end;
    if n->>'client_ref'=p_client_ref then
      if r.status='cancelled' or coalesce((n->>'paid')::boolean,false) then
        return jsonb_build_object('ok',false,'error','order_closed'); end if;
      insert into public.payment_screenshots
        (restaurant_id,order_id,client_ref,image_data,width,height,updated_at)
      values (p_restaurant_id,r.id,p_client_ref,p_image_data,p_width,p_height,now())
      on conflict (restaurant_id,client_ref) do update
        set image_data=excluded.image_data,width=excluded.width,
            height=excluded.height,order_id=excluded.order_id,updated_at=now();
      pay:=coalesce(n->'payment','{}'::jsonb);
      req_id:=coalesce(nullif(pay->>'requestId',''),
        'M24-'||upper(substr(md5(p_client_ref||now_ms::text),1,10)));
      pay:=jsonb_build_object('state','pending','method','Online',
        'provider',p_provider,'amount',r.total,'claimedAt',now_ms,
        'requestId',req_id,'source','customer','claimSent',true,'ackAt',null,
        'screenshotAt',now_ms);
      n:=jsonb_set(n,array['payment'],pay,true);
      n:=jsonb_set(n,array['payMethod'],'"Online"'::jsonb,true);
      n:=jsonb_set(n,array['paid'],'false'::jsonb,true);
      n:=jsonb_set(n,array['billRequestedAt'],to_jsonb(now_ms),true);
      n:=jsonb_set(n,array['billAckAt'],'null'::jsonb,true);
      update public.orders set notes=n::text where id=r.id;
      return jsonb_build_object('ok',true,'state','pending','screenshot',true,
        'provider',p_provider,'amount',r.total,'request_id',req_id,
        'table',n->>'table','status',r.status,'at',now_ms);
    end if;
  end loop;
  return jsonb_build_object('ok',false,'error','order_not_found');
end $$;
revoke all on function public.m24_payment_claim_screenshot(uuid,text,text,text,int,int) from public;
grant execute on function public.m24_payment_claim_screenshot(uuid,text,text,text,int,int) to anon, authenticated;

-- Private bucket for future server-side upload (no client policies yet).
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('payment-screenshots','payment-screenshots',false,3145728,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=false,file_size_limit=3145728,
  allowed_mime_types=array['image/jpeg','image/png','image/webp'];

-- Verify: select count(*) from public.payment_screenshots;  -- 0 at first
-- Anon key GET /rest/v1/payment_screenshots must return [].
