-- final90: New Year Special 1+1 Zinger Rs 599, takeaway only, 31 Dec 2026-1 Jan 2027
-- Poster: "1 Zinger Just Rs.599 + 1 FREE Zinger, Take Way Only, No Delivery, Offer Valid 31st Dec to 1st Jan"
-- Other poster specials (6 Zinger 2399, 2 Large 2199, XL+4 Zinger+1.5L 2999) and Deals 201-216 already seeded in final46.
insert into public.deals (restaurant_id,title,description,original_price,deal_price,price,valid_from,valid_until,is_active,sort_order,item_key,variants) values
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Special · 1+1 Zinger','Buy 1 Zinger Burger, Get 1 FREE · Take Away Only · No Delivery · 31 Dec–1 Jan',599,599,599,'2026-12-31','2027-01-02',true,220,'ny-special-1plus1-zinger','[]'::jsonb)
on conflict (restaurant_id,item_key) where item_key is not null do update set
 title=excluded.title,description=excluded.description,original_price=excluded.original_price,
 deal_price=excluded.deal_price,price=excluded.price,valid_from=excluded.valid_from,
 valid_until=excluded.valid_until,is_active=true,sort_order=excluded.sort_order,variants=excluded.variants;
select title,deal_price,valid_until from public.deals where item_key='ny-special-1plus1-zinger';
