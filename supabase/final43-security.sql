-- M24 final43 MERGED security SQL (supersedes staging 02 + 14-attack overlap:
-- run THIS one file only, not both staging files). Idempotent.
-- BEFORE: Authentication > Users must contain staff@m24.local + owner@m24.local.
-- AFTER: Dashboard > Authentication > Sign In/Providers > Email:
--        turn OFF "Allow new users to sign up" (SQL cannot do this).
-- Firewall/DDoS: NOT in SQL/JS. GitHub Pages+Supabase have platform limits;
-- real WAF/DDoS = Cloudflare (custom domain) or Vercel Firewall in front.
create extension if not exists pgcrypto;
-- profiles + role helpers
create table if not exists public.profiles(id uuid primary key references auth.users(id) on delete cascade,
 restaurant_id uuid not null, role text not null check(role in('owner','staff','kitchen','cashier')), email text,
 created_at timestamptz not null default now());
insert into public.profiles(id,restaurant_id,role,email)
 select id,'b339d890-7be6-4b2d-970e-f91b15cbc42b','staff',email from auth.users where lower(email)='staff@m24.local'
 on conflict(id) do update set role='staff',email=excluded.email;
insert into public.profiles(id,restaurant_id,role,email)
 select id,'b339d890-7be6-4b2d-970e-f91b15cbc42b','owner',email from auth.users where lower(email)='owner@m24.local'
 on conflict(id) do update set role='owner',email=excluded.email;
do $$ begin if (select count(*) from public.profiles where role in('staff','owner'))<2 then
 raise exception 'STOP: staff/owner auth users missing. No policies changed.'; end if; end $$;
create or replace function public.m24_is_staff() returns boolean language sql stable security definer set search_path=public as
 $$ select exists(select 1 from public.profiles where id=auth.uid()) $$;
create or replace function public.m24_is_owner() returns boolean language sql stable security definer set search_path=public as
 $$ select exists(select 1 from public.profiles where id=auth.uid() and role='owner') $$;
revoke all on function public.m24_is_staff() from public; revoke all on function public.m24_is_owner() from public;
grant execute on function public.m24_is_staff() to authenticated; grant execute on function public.m24_is_owner() to authenticated;
alter table public.profiles enable row level security;
drop policy if exists profiles_self_read on public.profiles;
create policy profiles_self_read on public.profiles for select to authenticated using(id=auth.uid());
-- orders/customers/screenshots: staff-profile only (self-signup sees nothing)
alter table public.orders enable row level security;
drop policy if exists orders_staff_select on public.orders;
create policy orders_staff_select on public.orders for select to authenticated
 using(public.m24_is_staff() and restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b');
drop policy if exists orders_staff_update on public.orders;
create policy orders_staff_update on public.orders for update to authenticated
 using(public.m24_is_staff() and restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b')
 with check(public.m24_is_staff() and restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b');
do $$ begin if to_regclass('public.customers') is not null then
 execute 'alter table public.customers enable row level security';
 execute 'drop policy if exists customers_staff_all on public.customers';
 execute 'create policy customers_staff_all on public.customers for all to authenticated using(public.m24_is_staff()) with check(public.m24_is_staff())';
end if; if to_regclass('public.payment_screenshots') is not null then
 execute 'alter table public.payment_screenshots enable row level security';
 execute 'drop policy if exists screenshots_staff_read on public.payment_screenshots';
 execute 'create policy screenshots_staff_read on public.payment_screenshots for select to authenticated using(public.m24_is_staff())';
end if; end $$;
-- login devices + blocking
create table if not exists public.login_devices(device_id text primary key, user_id uuid references auth.users(id) on delete cascade,
 email text, label text, blocked boolean not null default false,
 first_seen timestamptz not null default now(), last_seen timestamptz not null default now());
alter table public.login_devices enable row level security;
drop policy if exists devices_owner_all on public.login_devices;
create policy devices_owner_all on public.login_devices for all to authenticated
 using(public.m24_is_owner()) with check(public.m24_is_owner());
create or replace function public.m24_register_device(p_device_id text,p_label text)
 returns table(blocked boolean) language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null or not public.m24_is_staff() then raise exception 'staff only'; end if;
 insert into public.login_devices(device_id,user_id,email,label) values(left(p_device_id,80),auth.uid(),auth.jwt()->>'email',left(p_label,120))
 on conflict(device_id) do update set user_id=auth.uid(),email=auth.jwt()->>'email',label=left(p_label,120),last_seen=now();
 return query select d.blocked from public.login_devices d where d.device_id=left(p_device_id,80);
end $$;
revoke all on function public.m24_register_device(text,text) from public;
grant execute on function public.m24_register_device(text,text) to authenticated;
-- audit log (append-only for clients; owner reads)
create table if not exists public.audit_log(id bigint generated always as identity primary key,
 action text not null, detail text, email text, device_id text, created_at timestamptz not null default now());
alter table public.audit_log enable row level security;
drop policy if exists audit_owner_read on public.audit_log;
create policy audit_owner_read on public.audit_log for select to authenticated using(public.m24_is_owner());
create or replace function public.m24_audit(p_action text,p_detail text,p_device text)
 returns void language plpgsql security definer set search_path=public as $$
begin if auth.uid() is null or not public.m24_is_staff() then raise exception 'staff only'; end if;
 insert into public.audit_log(action,detail,email,device_id)
 values(left(p_action,60),left(p_detail,300),auth.jwt()->>'email',left(p_device,80)); end $$;
revoke all on function public.m24_audit(text,text,text) from public;
grant execute on function public.m24_audit(text,text,text) to authenticated;
-- order change audit trigger (status/payment in notes)
create or replace function public.m24_audit_order() returns trigger language plpgsql security definer set search_path=public as $$
begin if old.status is distinct from new.status then
 insert into public.audit_log(action,detail,email) values('order_status',old.status||' -> '||new.status,auth.jwt()->>'email'); end if;
 return new; end $$;
drop trigger if exists orders_audit_trg on public.orders;
create trigger orders_audit_trg after update on public.orders for each row execute function public.m24_audit_order();
-- private screenshot bucket for signed URLs (5-min links via storage API)
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('payment-screenshots','payment-screenshots',false,3145728,array['image/jpeg','image/png','image/webp'])
 on conflict(id) do update set public=false,file_size_limit=3145728;
drop policy if exists screenshots_bucket_staff_read on storage.objects;
create policy screenshots_bucket_staff_read on storage.objects for select to authenticated
 using(bucket_id='payment-screenshots' and public.m24_is_staff());
-- FIELD ENCRYPTION PLAN (staging, do NOT run blind on production):
-- pgcrypto pgp_sym_encrypt(phone, key) needs key in Vault/Edge secret, never
-- frontend; cashier search/decrypt via security-definer RPC staff-only.
-- Encrypting now without key rotation/backup = lost customer phones if key
-- lost. Local profile is AES-GCM encrypted in final43 frontend already.
-- Verify: anon GET orders/customers/payment_screenshots/audit_log/login_devices = []
