-- final91: remove Winter Deals, group deals by offer period
-- Period 1: 31 Dec 2026-1 Jan 2027 Special Offer 1+1 Zinger (take away only)
-- Period 2: 23 Dec 2026-4 Jan 2027 New Year Deals 201-216 + 6 Zinger + 2 Large
-- Family Platter stays active (moved to Pasta & Platters in menu).
insert into public.deals (restaurant_id,title,description,original_price,deal_price,price,valid_from,valid_until,is_active,sort_order,item_key,variants) values
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Special · 1+1 Zinger','Buy 1 Zinger Burger, Get 1 FREE · Take Away Only · No Delivery · 31 Dec–1 Jan',599,599,599,'2026-12-31','2027-01-02',true,220,'ny-special-1plus1-zinger','[]'::jsonb)
on conflict (restaurant_id,item_key) where item_key is not null do update set
 title=excluded.title,description=excluded.description,original_price=excluded.original_price,
 deal_price=excluded.deal_price,price=excluded.price,valid_from=excluded.valid_from,
 valid_until=excluded.valid_until,is_active=true,sort_order=excluded.sort_order,variants=excluded.variants;

update public.deals set is_active=false
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
  and (title ~ '^Deal 1(0[1-9]|1[0-2]) ·' or title in ('Special Deal of the Day','New Year Special · XL Party'));

update public.menu_categories set is_active=false
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' and name='Winter Deals';

select title,deal_price,valid_from,valid_until,is_active from public.deals
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' order by is_active desc,sort_order,title;
