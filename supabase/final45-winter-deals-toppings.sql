-- final45: real Winter Deals 101-112 + Family Platter; retire placeholder
-- New Year deals; extra toppings recomputed server-side (PDF exact:
-- Chicken/Cheese S100 M150 L200 XL250, Mayo Dip 50). Idempotent.
update public.deals set is_active=false
 where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
   and item_key like 'new-year-deal-%';
insert into public.deals (restaurant_id,title,description,original_price,deal_price,price,valid_from,valid_until,is_active,sort_order,item_key,variants) values
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 101 · Student','Loaded Fries (Small) + 4 Pc Wings + Regular Drink',599,599,599,now()-interval '1 day',null,true,2,'deal-101-student','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 102 · Student','1 Spring Roll (2 Pc) + 6 Wings + Regular Drink',699,699,699,now()-interval '1 day',null,true,3,'deal-102-student','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 103 · Student','1 Zinger + 4 Nuggets + Regular Fries + Regular Drink',799,799,799,now()-interval '1 day',null,true,4,'deal-103-student','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 104 · Student','Small Pizza + 6 Wings + 500ml Drink',899,899,899,now()-interval '1 day',null,true,5,'deal-104-student','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 105 · Friends','Medium Pizza + 1 Shawarma + 500ml Drink',1299,1299,1299,now()-interval '1 day',null,true,6,'deal-105-friends','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 106 · Friends','3 Zinger + Large Fries + 1 Litre Drink',1399,1399,1399,now()-interval '1 day',null,true,7,'deal-106-friends','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 107 · Friends','4 Zinger + Large Fries + 1 Litre Drink',1599,1599,1599,now()-interval '1 day',null,true,8,'deal-107-friends','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 108 · Friends','Large Pizza + Alfredo Pasta (Large) + 1.5 Litre Drink',1799,1799,1799,now()-interval '1 day',null,true,9,'deal-108-friends','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 109 · Family','3 Small Pizza + 3 Regular Drinks',1499,1499,1499,now()-interval '1 day',null,true,10,'deal-109-family','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 110 · Family','3 Medium Pizza + 3 × 500ml Drinks',2699,2699,2699,now()-interval '1 day',null,true,11,'deal-110-family','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 111 · Family','6 Zinger + 2 Large Fries + 2 × 1.5 Litre Drinks',2999,2999,2999,now()-interval '1 day',null,true,12,'deal-111-family','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Deal 112 · Family','2 XL Pizza + 2 Large Fries + 2 × 1.5 Litre Drinks',3499,3499,3499,now()-interval '1 day',null,true,13,'deal-112-family','[]'::jsonb),
('b339d890-7be6-4b2d-970e-f91b15cbc42b','Family Platter','1 Large Pizza, 1 Calzone, 2 Zinger, 1 Pasta, 12 Pc Wings, 2 Pc Bihari Roll, Large Fries, 2 × 1.5 Litre Drinks',3999,3999,3999,now()-interval '1 day',null,true,14,'family-platter','[]'::jsonb)
on conflict (restaurant_id,item_key) where item_key is not null do update set
 title=excluded.title,description=excluded.description,original_price=excluded.original_price,
 deal_price=excluded.deal_price,price=excluded.price,valid_until=null,
 is_active=true,sort_order=excluded.sort_order,variants=excluded.variants;
-- recompute with extra toppings: claimed (+Rs n) in name is IGNORED,
-- server adds PDF prices by pizza size, qty capped 3 per topping.
create or replace function public.m24_recompute_order_total()
returns trigger language plpgsql security definer set search_path=public as $$
declare
  it jsonb; base text; unit numeric; qty int; new_items jsonb := '[]'::jsonb; total numeric := 0;
  top_price numeric; m text[];
begin
  if not exists (select 1 from public.menu_items where restaurant_id=new.restaurant_id and item_key is not null) then
    return new;
  end if;
  for it in select * from jsonb_array_elements(coalesce(new.items,'[]'::jsonb)) loop
    base := split_part(split_part(split_part(it->>'name',' · Note:',1),' + Extra ',1),' + Mayo Dip',1);
    qty := least(99, greatest(1, case
      when coalesce(it->>'qty',it->>'q') ~ '^[0-9]+$'
      then coalesce(it->>'qty',it->>'q')::int else 1 end));
    select price into unit from (
      select m.price, 1 as prio from public.menu_items m
       where m.restaurant_id=new.restaurant_id and m.is_available and m.name=base
      union all
      select (v->>'price')::numeric, 3 as prio from public.menu_items m,
             jsonb_array_elements(m.variants) v
       where m.restaurant_id=new.restaurant_id and m.is_available
         and base = m.name || ' (' || (v->>'label') || ')'
      union all
      select d.deal_price, 2 as prio from public.deals d
       where d.restaurant_id=new.restaurant_id and d.is_active and d.title=base
      union all
      select (v->>'price')::numeric, 4 as prio from public.deals d,
             jsonb_array_elements(d.variants) v
       where d.restaurant_id=new.restaurant_id and d.is_active
         and base = d.title || ' (' || (v->>'label') || ')'
    ) p order by prio limit 1;
    if unit is null then
      raise exception 'Unknown menu item: %', base using errcode='23514';
    end if;
    top_price := case when base like '%(Small%' then 100
                      when base like '%(XL%' then 250
                      when base like '%(Large%' then 200 else 150 end;
    for m in select regexp_matches(it->>'name','\+ Extra (?:Chicken|Cheese) x([0-9]+)','g') loop
      unit := unit + top_price * least(3, greatest(0, m[1]::int));
    end loop;
    for m in select regexp_matches(it->>'name','\+ Mayo Dip x([0-9]+)','g') loop
      unit := unit + 50 * least(3, greatest(0, m[1]::int));
    end loop;
    total := total + unit*qty;
    new_items := new_items || jsonb_build_array(
      jsonb_set(jsonb_set(it,'{price}',to_jsonb(unit)),'{qty}',to_jsonb(qty)));
  end loop;
  new.items := new_items;
  new.total := total;
  return new;
end $$;
drop trigger if exists orders_recompute_total on public.orders;
create trigger orders_recompute_total before insert on public.orders
  for each row execute function public.m24_recompute_order_total();
select title,deal_price,is_active from public.deals
 where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
   and (item_key like 'deal-1%' or item_key='family-platter' or item_key like 'new-year-deal-%')
 order by sort_order;
