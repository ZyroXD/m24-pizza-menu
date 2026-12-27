-- final46 real New Year Deals 201-216 + specials, 23 Dec 2026-4 Jan 2027
-- Poster "OR" in 2 Large / XL specials treated as + (contents together).
insert into public.deals (restaurant_id,title,description,original_price,deal_price,price,valid_from,valid_until,is_active,sort_order,item_key,variants) values
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 201 · Student','1 Small Pizza + Regular Fries + Regular Drink',599,599,599,'2026-12-23','2027-01-05',true,201,'deal-201','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 202 · Student','1 Zinger Burger + Medium Fries + 500ml Drink',699,699,699,'2026-12-23','2027-01-05',true,202,'deal-202','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 203 · Student','Regular Pasta OR Loaded Fries + 6 Wings + 500ml Drink',799,799,799,'2026-12-23','2027-01-05',true,203,'deal-203','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 204 · Student','4 Pcs Bihari Roll + 6 Nuggets + 500ml Drink',899,899,899,'2026-12-23','2027-01-05',true,204,'deal-204','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 205 · Friends','2 Zinger Burgers + 1 Calzone + 1 Litre Drink',1399,1399,1399,'2026-12-23','2027-01-05',true,205,'deal-205','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 206 · Friends','1 Medium Pizza + 3 Zinger Burgers + 1 Litre Drink',1999,1999,1999,'2026-12-23','2027-01-05',true,206,'deal-206','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 207 · Friends','1 Large Pizza + 2 Pcs Bihari Roll + 1 Litre Drink',1599,1599,1599,'2026-12-23','2027-01-05',true,207,'deal-207','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 208 · Friends','1 Large Pizza + 2 Shawarma + 1 Litre Drink',1799,1799,1799,'2026-12-23','2027-01-05',true,208,'deal-208','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 209 · Family','2 Small Pizzas + 1 Litre Drink',999,999,999,'2026-12-23','2027-01-05',true,209,'deal-209','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 210 · Family','2 Medium Pizzas + 1 Litre Drink',1699,1699,1699,'2026-12-23','2027-01-05',true,210,'deal-210','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 211 · Family','2 Large Pizzas + 1.5 Litre Drink',2199,2199,2199,'2026-12-23','2027-01-05',true,211,'deal-211','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 212 · Family','2 XL Pizzas + 1.5 Litre Drink',2999,2999,2999,'2026-12-23','2027-01-05',true,212,'deal-212','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 213 · Special','3 Zinger Burgers + Regular Fries + 500ml Drink',1399,1399,1399,'2026-12-23','2027-01-05',true,213,'deal-213','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 214 · Special','4 Zinger Burgers + Medium Fries + 1 Litre Drink',1599,1599,1599,'2026-12-23','2027-01-05',true,214,'deal-214','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 215 · Special','1 Large Pizza + 2 Zinger Burgers + 1.5 Litre Drink',1999,1999,1999,'2026-12-23','2027-01-05',true,215,'deal-215','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 216 · Special','1 XL Pizza + 4 Zinger Burgers + 1.5 Litre Drink',2999,2999,2999,'2026-12-23','2027-01-05',true,216,'deal-216','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Special · 6 Zinger','6 Zinger Burgers + Large Fries + 1.5 Litre Drink',2399,2399,2399,'2026-12-23','2027-01-05',true,217,'ny-special-6-zinger','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Special · 2 Large','2 Large Pizzas + 1.5 Litre Drink',2199,2199,2199,'2026-12-23','2027-01-05',true,218,'ny-special-2-large','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','New Year Special · XL Party','1 XL Pizza + 4 Zinger Burgers + 1.5 Litre Drink',2999,2999,2999,'2026-12-23','2027-01-05',true,219,'ny-special-xl-party','[]'::jsonb)
on conflict (restaurant_id,item_key) where item_key is not null do update set
 title=excluded.title,description=excluded.description,original_price=excluded.original_price,
 deal_price=excluded.deal_price,price=excluded.price,valid_from=excluded.valid_from,
 valid_until=excluded.valid_until,is_active=true,sort_order=excluded.sort_order,variants=excluded.variants;
select title,deal_price,valid_until from public.deals where item_key like 'deal-2%' or item_key like 'ny-special-%' order by sort_order;
