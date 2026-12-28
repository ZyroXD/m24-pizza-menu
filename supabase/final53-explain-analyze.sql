-- final53 EXPLAIN ANALYZE (read-only; parent runs in Supabase SQL editor)
-- Wrapped in a transaction that rolls back: no data changes.
begin;
explain (analyze,buffers) select id,name,price,variants,item_key
 from public.menu_items
 where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' and is_available;
explain (analyze,buffers) select id,title,deal_price,item_key
 from public.deals
 where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' and is_active;
explain (analyze,buffers) select id,status,total,created_at
 from public.orders
 where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
 order by created_at desc limit 100;
explain (analyze,buffers) select id,title,created_at
 from public.announcements
 where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' and is_active
 order by created_at desc limit 20;
-- Suggested indexes if a Seq Scan shows on orders/customers:
-- create index if not exists idx_orders_rest_created on public.orders(restaurant_id,created_at desc);
-- create index if not exists idx_ann_rest_created on public.announcements(restaurant_id,created_at desc);
rollback;
