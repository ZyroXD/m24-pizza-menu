# M24 Pizza — Supabase setup (morning)

Mughees connects Supabase with GitHub. This folder is integration-ready;
`CONFIG.supabase` in `../index.html` stays empty until the project exists.
**Never paste keys in chat.** The anon/public key is safe in the website
(it is protected by Row Level Security). The `service_role` key must
NEVER go in the website, GitHub, or chat.

## Steps
1. Supabase dashboard → New project (or connect the GitHub repo
   `ZyroXD/m24-pizza-menu` via Supabase GitHub integration if offered —
   note: that integration mainly syncs migrations from `supabase/migrations/`;
   simplest reliable route is the SQL Editor below).
2. SQL Editor → paste `schema.sql` → Run. Creates tables, RLS policies,
   realtime on `orders`/`order_items`, seeds M24 + Tables 1–4.
3. Table Editor → `restaurants` → copy the `id` for slug `m24-pizza`
   (= `restaurantId`). Project Settings → API → copy Project URL +
   `anon` public key.
4. Give Muse the Project URL + restaurantId + anon key through the
   secure flow (not plain chat if avoidable) → Muse fills
   `CONFIG.supabase`, loads supabase-js, wires the `DB` adapter
   (`createOrder`, `subscribeOrders`, `updateStatus`, `fetchDashboard`)
   and tests with 2 phones.
5. Authentication → create owner + staff users (email/password).
   Then insert into `profiles`: `(id, restaurant_id, role)` with
   role `owner` for owner, `staff`/`kitchen`/`cashier` for staff.
   This replaces demo PINs 1234/9999.
6. Owner confirms: exact GPS pin, guest Wi-Fi, WhatsApp number,
   Google Place ID → update the `restaurants` row.

## Security model
- Customers (anon): read menu, insert order/items/feedback. No reading
  revenue, other orders, customers, or stamps.
- Staff/kitchen/cashier (login): only their restaurant's orders/billing.
- Owner (login): dashboard aggregates + menu editing.
- Realtime pushes order changes to kitchen, cashier, owner and the
  customer's ticket without refresh.

## Still needed in the morning
- [ ] Supabase project created (GitHub-connected)
- [ ] `schema.sql` run in SQL Editor
- [ ] Project URL + anon key + restaurantId handed over securely
- [ ] Owner + staff Auth users created
- [ ] Owner data: GPS pin, Wi-Fi, WhatsApp confirm, Google Place ID
