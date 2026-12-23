-- M24 New Year time-limited deals (placeholder prices — owner edits after)
-- Run once in Supabase SQL Editor so orders containing these deals pass
-- the anti-tamper price trigger. Safe to re-run; re-running resets prices.
insert into public.deals (restaurant_id,title,description,original_price,deal_price,price,valid_from,valid_until,is_active,sort_order,item_key,variants) values
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Deal 1 · Couple','1 Medium Pizza + 2 Zinger Burgers + 500ml Drink',1499,1499,1499,now()-interval '1 day',date_trunc('year',now())+interval '1 year 1 day',true,101,'new-year-deal-1','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Deal 2 · Family Night','1 Large Pizza + 1 Alfredo Pasta + 6 Wings + 1.5L Drink',2499,2499,2499,now()-interval '1 day',date_trunc('year',now())+interval '1 year 1 day',true,102,'new-year-deal-2','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Deal 3 · Party Pack','2 Large Pizza + 2 Large Fries + 2 x 1.5L Drinks',2999,2999,2999,now()-interval '1 day',date_trunc('year',now())+interval '1 year 1 day',true,103,'new-year-deal-3','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Deal 4 · Student Night','1 Zinger + Loaded Fries (Small) + Regular Drink',699,699,699,now()-interval '1 day',date_trunc('year',now())+interval '1 year 1 day',true,104,'new-year-deal-4','[]'::jsonb)
on conflict (restaurant_id,item_key) where item_key is not null do update set
 title=excluded.title,description=excluded.description,original_price=excluded.original_price,
 deal_price=excluded.deal_price,price=excluded.price,valid_until=excluded.valid_until,
 is_active=true,sort_order=excluded.sort_order,variants=excluded.variants;
select title,deal_price,valid_until from public.deals where item_key like 'new-year-deal-%' order by sort_order;
