-- final55: elastic-like fuzzy search, server side (pg_trgm).
-- The website search already works client-side (typo tolerant, instant).
-- This adds the same power in Postgres for any future server/API search:
-- trigram indexes + an RPC that finds items even with spelling mistakes,
-- e.g. select * from public.m24_fuzzy_search('chiken tika piza');
-- Safe to re-run. Read-only for callers; no order/payment data exposed.

create extension if not exists pg_trgm;

create index if not exists idx_menu_items_name_trgm
  on public.menu_items using gin (name gin_trgm_ops);
create index if not exists idx_menu_items_desc_trgm
  on public.menu_items using gin (description gin_trgm_ops);
create index if not exists idx_deals_title_trgm
  on public.deals using gin (title gin_trgm_ops);

create or replace function public.m24_fuzzy_search(q text, max_rows int default 12)
returns table (kind text, name text, description text, price int, score real)
language sql
stable
security invoker
set search_path = public
as $$
  with query as (
    select lower(trim(coalesce(q, ''))) as q
  ),
  expanded as (
    -- common customer spellings / synonyms, same spirit as the website
    select replace(replace(replace(replace(replace(replace(replace(replace(
      (select q from query),
      'piza', 'pizza'), 'burgar', 'burger'), 'chiken', 'chicken'),
      'zingar', 'zinger'), 'frise', 'fries'), 'shawrma', 'shawarma'),
      'cheeze', 'cheese'), 'soda', 'drink') as q
  )
  select * from (
    select 'menu'::text as kind, m.name, m.description,
           m.price::int as price,
           greatest(word_similarity((select q from expanded), lower(m.name)),
                    similarity((select q from expanded), lower(m.name))) as score
    from public.menu_items m, expanded
    where m.is_available
      and (lower(m.name) like '%' || expanded.q || '%'
           or expanded.q <% lower(m.name)
           or expanded.q <% lower(coalesce(m.description, '')))
    union all
    select 'deal'::text, d.title, d.description,
           d.deal_price::int,
           greatest(word_similarity((select q from expanded), lower(d.title)),
                    similarity((select q from expanded), lower(d.title)))
    from public.deals d, expanded
    where d.is_active
      and (lower(d.title) like '%' || expanded.q || '%'
           or expanded.q <% lower(d.title)
           or expanded.q <% lower(coalesce(d.description, '')))
  ) hits
  order by score desc, name
  limit greatest(1, least(coalesce(max_rows, 12), 50));
$$;

revoke all on function public.m24_fuzzy_search(text, int) from public;
grant execute on function public.m24_fuzzy_search(text, int) to anon, authenticated;

select 'final55 ready' as status,
       (select count(*) from public.m24_fuzzy_search('chiken tika piza')) as typo_test_hits;
