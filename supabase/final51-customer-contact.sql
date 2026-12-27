-- M24 final51: optional customer account + required payment contact.
-- Guest online pay: name + PK mobile required before screenshot claim
-- (frontend gate; this RPC attaches contact to the exact order).
-- Cash: waiter asks, cashier enters name + contact in order tab;
-- trigger below blocks Cash Paid without contact in notes.
-- Marketing consent is separate/optional, stored only when ticked.
-- Idempotent. Run once in Supabase SQL Editor.

create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  name text, phone text not null,
  created_at timestamptz not null default now(),
  unique (restaurant_id, phone)
);
alter table public.customers add column if not exists marketing_consent boolean not null default false;
alter table public.customers add column if not exists consent_at timestamptz;
alter table public.customers add column if not exists source text;
alter table public.customers add column if not exists last_payment_method text;
alter table public.customers add column if not exists last_paid_at timestamptz;
alter table public.customers add column if not exists total_spent int;
alter table public.customers add column if not exists account_created_at timestamptz;
alter table public.customers enable row level security;
-- No anon read policy: phone numbers stay staff/owner only (existing
-- staff policy from marketing.sql / final43 remains in force).

-- Optional account: upsert customer by phone. No password/login —
-- account lives on the customer's phone (encrypted profile) + this row.
create or replace function public.m24_customer_account(
  p_restaurant_id uuid,p_name text,p_phone text,p_consent boolean
) returns jsonb language plpgsql security definer set search_path=public as $$
begin
  if p_restaurant_id<>'b339d890-7be6-4b2d-970e-f91b15cbc42b'
     or length(trim(coalesce(p_name,'')))<2 or length(trim(p_name))>80
     or coalesce(p_phone,'') !~ '^03[0-9]{9}$' then
    return jsonb_build_object('ok',false,'error','bad_contact'); end if;
  insert into public.customers(restaurant_id,name,phone,marketing_consent,consent_at,source,account_created_at)
  values(p_restaurant_id,trim(p_name),p_phone,coalesce(p_consent,false),
         case when p_consent then now() end,'account',now())
  on conflict (restaurant_id,phone) do update set
    name=excluded.name,
    marketing_consent=public.customers.marketing_consent or excluded.marketing_consent,
    consent_at=case when excluded.marketing_consent then now() else public.customers.consent_at end,
    source='account',
    account_created_at=coalesce(public.customers.account_created_at,now());
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.m24_customer_account(uuid,text,text,boolean) from public;
grant execute on function public.m24_customer_account(uuid,text,text,boolean) to anon,authenticated;

-- Attach required contact to one exact unpaid order (guest online pay).
-- Exact client_ref only; can never set paid.
create or replace function public.m24_customer_contact(
  p_restaurant_id uuid,p_client_ref text,p_name text,p_phone text,
  p_consent boolean,p_source text
) returns jsonb language plpgsql security definer set search_path=public as $$
declare r record;n jsonb;contact jsonb;
begin
  if p_restaurant_id<>'b339d890-7be6-4b2d-970e-f91b15cbc42b'
     or p_client_ref is null or length(p_client_ref)<12 or length(p_client_ref)>180
     or length(trim(coalesce(p_name,'')))<2 or length(trim(p_name))>80
     or coalesce(p_phone,'') !~ '^03[0-9]{9}$'
     or coalesce(p_source,'') not in ('guest-online','account-online') then
    return jsonb_build_object('ok',false,'error','bad_contact'); end if;
  contact:=jsonb_build_object('name',trim(p_name),'phone',p_phone,
    'wa','92'||substr(p_phone,2),'consent',coalesce(p_consent,false),
    'source',p_source,'capturedAt',(extract(epoch from clock_timestamp())*1000)::bigint);
  for r in select o.id,o.notes from public.orders o
    where o.restaurant_id=p_restaurant_id and o.notes is not null
      and position(p_client_ref in o.notes)>0
    order by o.created_at desc limit 20 for update loop
    begin n:=r.notes::jsonb; exception when others then n:=null; end;
    if n is not null and n->>'client_ref'=p_client_ref
       and coalesce((n->>'paid')::boolean,false)=false then
      n:=jsonb_set(n,'{contact}',contact);
      n:=jsonb_set(n,'{marketing}',contact||jsonb_build_object(
        'consentAt',case when p_consent then (extract(epoch from clock_timestamp())*1000)::bigint end,
        'method','Online'));
      update public.orders set customer_name=trim(p_name),
        customer_phone=p_phone,notes=n::text where id=r.id;
      insert into public.customers(restaurant_id,name,phone,marketing_consent,consent_at,source)
      values(p_restaurant_id,trim(p_name),p_phone,coalesce(p_consent,false),
             case when p_consent then now() end,p_source)
      on conflict (restaurant_id,phone) do update set
        name=excluded.name,
        marketing_consent=public.customers.marketing_consent or excluded.marketing_consent,
        consent_at=case when excluded.marketing_consent then now() else public.customers.consent_at end,
        source=excluded.source;
      return jsonb_build_object('ok',true);
    end if;
  end loop;
  return jsonb_build_object('ok',false,'error','order_not_found_or_paid');
end $$;
revoke all on function public.m24_customer_contact(uuid,text,text,text,boolean,text) from public;
grant execute on function public.m24_customer_contact(uuid,text,text,text,boolean,text) to anon,authenticated;

-- Server guard: Cash cannot become Paid without name + valid phone
-- contact in notes (cashier order-tab required section writes it).
create or replace function public.m24_require_cash_contact()
returns trigger language plpgsql set search_path=public as $$
declare n jsonb;pay jsonb;c jsonb;
begin
  begin n:=new.notes::jsonb; exception when others then return new; end;
  if n is null or coalesce((n->>'paid')::boolean,false)=false then return new; end if;
  pay:=coalesce(n->'payment','{}'::jsonb);
  if coalesce(pay->>'method',n->>'payMethod','')<>'Cash' then return new; end if;
  c:=coalesce(n->'contact',n->'marketing','{}'::jsonb);
  if length(trim(coalesce(c->>'name',new.customer_name,'')))<2
     or coalesce(c->>'phone',new.customer_phone,'') !~ '^03[0-9]{9}$' then
    raise exception 'customer_contact_required: name + mobile required before cash Paid';
  end if;
  return new;
end $$;
drop trigger if exists m24_require_cash_contact_trg on public.orders;
create trigger m24_require_cash_contact_trg
  before update of notes,customer_name,customer_phone on public.orders
  for each row execute function public.m24_require_cash_contact();

select 'final51 ready' as status,
  (select count(*) from public.customers
    where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b') as customer_rows;
