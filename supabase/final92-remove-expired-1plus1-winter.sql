-- final92: remove expired 1+1 Zinger + Winter Deals cleanup (supersedes final91 SQL)
-- Run this INSTEAD of final91-remove-winter-deals.sql (that file would activate the expired 1+1 deal).
-- Expired Special Offer: 31 Dec 2026-1 Jan 2027, 1+1 Zinger Rs 599 take away only -> inactive.
-- Winter Deals 101-112, duplicate Special Deal of the Day / XL Party, Winter category -> inactive.
-- Family Platter stays active. New Year Deals 201-216 + 6 Zinger + 2 Large stay active.

update public.deals set is_active=false
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
  and (item_key='ny-special-1plus1-zinger' or title='New Year Special · 1+1 Zinger');

update public.deals set is_active=false
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b'
  and (title ~ '^Deal 1(0[1-9]|1[0-2]) ·' or title in ('Special Deal of the Day','New Year Special · XL Party'));

update public.menu_categories set is_active=false
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' and name='Winter Deals';

select title,deal_price,valid_from,valid_until,is_active from public.deals
where restaurant_id='b339d890-7be6-4b2d-970e-f91b15cbc42b' order by is_active desc,sort_order,title;
