/* Staging skeleton — NOT deployed. Server write path for orders:
   rate-limit -> recompute prices from DB -> insert -> publish job.
   The browser never sends prices we trust, and never sees service keys. */
import { createClient } from "@supabase/supabase-js";
import { publishJob, rateLimit } from "../lib/queue.js";

const db = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY);

export default async function handler(req, res) {
  if (req.method !== "POST") return res.status(405).json({ error: "method" });
  const { restaurantId, clientRef, branch, table, type, name, phone, items, note } = req.body || {};
  if (!restaurantId || !clientRef || !Array.isArray(items) || !items.length || items.length > 50)
    return res.status(400).json({ error: "bad_order" });
  for (const i of items)
    if (!i.name || !Number.isInteger(i.qty) || i.qty < 1 || i.qty > 20)
      return res.status(400).json({ error: "bad_item" });

  const rl = await rateLimit(`order:${phone || table || req.headers["x-forwarded-for"]}`, 6, 600);
  if (!rl.allowed) return res.status(429).json({ error: "rate_limited" });

  /* Recompute every price from the database (anti-tamper). */
  const { data: menu, error: menuErr } = await db.from("menu_items")
    .select("name,price").eq("restaurant_id", restaurantId);
  if (menuErr) return res.status(502).json({ error: "menu_unavailable" });
  const priceOf = Object.fromEntries((menu || []).map(m => [m.name, m.price]));
  let total = 0;
  for (const i of items) {
    if (!(i.name in priceOf)) return res.status(400).json({ error: "unknown_item", item: i.name });
    total += priceOf[i.name] * i.qty;
  }

  const { error } = await db.from("orders").insert({
    restaurant_id: restaurantId, customer_name: name || null,
    customer_phone: phone || null, status: "waiting", total,
    items: items.map(i => ({ name: i.name, qty: i.qty, price: priceOf[i.name] })),
    notes: JSON.stringify({ m24: 1, branch, table, type: type || "table",
      client_ref: clientRef, note: note || "", paid: false }),
  });
  if (error) return res.status(502).json({ error: "insert_failed" });

  await publishJob("order-created", { clientRef, branch, table, total },
    { deduplicationId: `order-created:${clientRef}` });
  return res.status(201).json({ ok: true, total, state: "waiting" });
}
