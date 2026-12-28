-- final53 CQRS read models + announcements inbox + Realtime publication
-- Queries read views; commands keep existing RPCs/triggers (never set Paid).
create table if not exists public.announcements(
 id uuid primary key default gen_random_uuid(),
 restaurant_id uuid not null references public.restaurants(id),
 title text not null check(char_length(title) between 1 and 120),
 body text not null check(char_length(body) between 1 and 600),
 is_active boolean not null default true,
 created_at timestamptz not null default now());
alter table public.announcements enable row level security;
drop policy if exists announcements_public_read on public.announcements;
create policy announcements_public_read on public.announcements
 for select to anon,authenticated using(is_active);
drop policy if exists announcements_owner_write on public.announcements;
create policy announcements_owner_write on public.announcements
 for all to authenticated
 using(exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='owner'))
 with check(exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='owner'));
insert into public.announcements(restaurant_id,title,body)
select id,'New Year Deals 201–216','Student, Friends, Family & Special deals from Rs 599 — till 4 Jan 2027.'
from public.restaurants where id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
on conflict do nothing;
-- CQRS query-side read models (security_invoker: caller RLS still applies)
create or replace view public.m24_read_menu with(security_invoker=true) as
 select id,restaurant_id,name,price,variants,item_key,is_available
 from public.menu_items where is_available;
create or replace view public.m24_read_deals with(security_invoker=true) as
 select id,restaurant_id,title,description,deal_price,price,variants,item_key,valid_from,valid_until
 from public.deals where is_active and (valid_until is null or valid_until>now());
create or replace view public.m24_read_orders_staff with(security_invoker=true) as
 select id,restaurant_id,customer_name,customer_phone,status,total,items,notes,created_at
 from public.orders;
grant select on public.m24_read_menu,public.m24_read_deals to anon,authenticated;
grant select on public.m24_read_orders_staff to authenticated;
-- Realtime: postgres_changes for staff + broadcast channel m24-live from client
do $$ begin
 alter publication supabase_realtime add table public.orders;
exception when duplicate_object then null; end $$;
do $$ begin
 alter publication supabase_realtime add table public.announcements;
exception when duplicate_object then null; end $$;
do $$ begin
 alter publication supabase_realtime add table public.payment_screenshots;
exception when duplicate_object then null; end $$;
select 'final53 ready' as status,
 (select count(*) from public.announcements where is_active) as announcements;
