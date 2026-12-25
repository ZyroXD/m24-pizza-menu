// M24 Pizza — payment-webhook Edge Function (STAGING template)
//
// There is NO JazzCash/Easypaisa merchant webhook yet, so nothing
// calls this today and no secret exists to verify against. This
// template is the verified path for when the owner gets a merchant
// account. Do not invent a secret, and never verify signatures in
// website code — the secret lives only in Edge Function secrets:
//   PAYMENT_WEBHOOK_SECRET   (from the merchant dashboard)
//   SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY (platform-provided)
//
// Verification rules implemented here:
// 1. HMAC-SHA256 over the RAW request body, constant-time compare.
//    (Confirm the merchant's exact scheme — header name, hex/base64,
//    signed fields — from their docs before go-live and adjust.)
// 2. Amount + provider + order client_ref must match the server
//    order total. A valid signature for the wrong amount pays nothing.
// 3. Idempotency: unique (provider,event_id) in webhook_events;
//    a replayed webhook returns ok without double-processing.
// 4. Only after 1-3 may the order be marked paid. A customer tap
//    or screenshot can never reach this code path.

const RESTAURANT_ID = "b339d890-7be6-4b2d-970e-f91b15cbc42b";

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status, headers: { "Content-Type": "application/json" },
  });
}
function hex(buf: ArrayBuffer) {
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
function timingSafeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
async function verifySignature(rawBody: string, signature: string, secret: string) {
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(rawBody));
  return timingSafeEqual(hex(mac), signature.trim().toLowerCase());
}

// @ts-ignore Deno runtime
Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ ok: false, error: "Method not allowed" }, 405);
  const secret = Deno.env.get("PAYMENT_WEBHOOK_SECRET");
  if (!secret) {
    // Honest off state: no merchant secret configured yet.
    return json({ ok: false, error: "Webhook not configured" }, 503);
  }
  const url = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const admin = { apikey: serviceKey, Authorization: `Bearer ${serviceKey}` };

  const raw = await req.text();
  const signature = req.headers.get("x-payment-signature") || "";
  if (!signature || !(await verifySignature(raw, signature, secret))) {
    return json({ ok: false, error: "Invalid signature" }, 401);
  }

  let evt: any;
  try { evt = JSON.parse(raw); }
  catch { return json({ ok: false, error: "Invalid JSON" }, 400); }

  const provider = String(evt.provider || "").toLowerCase();
  const eventId = String(evt.event_id || evt.transaction_id || "");
  const clientRef = String(evt.client_ref || evt.order_ref || "");
  const amount = Number(evt.amount);
  if (!["jazzcash", "easypaisa"].includes(provider) || !eventId ||
      clientRef.length < 12 || !Number.isFinite(amount) || amount <= 0) {
    return json({ ok: false, error: "Missing provider/event/order/amount" }, 400);
  }

  // Idempotency first: record the verified event; duplicate = replay.
  const rec = await fetch(`${url}/rest/v1/webhook_events`, {
    method: "POST",
    headers: { ...admin, "Content-Type": "application/json", Prefer: "return=minimal" },
    body: JSON.stringify({
      provider, event_id: eventId, client_ref: clientRef,
      amount: Math.round(amount), signature_ok: true, payload: evt,
    }),
  });
  if (rec.status === 409) return json({ ok: true, duplicate: true });
  if (!rec.ok) return json({ ok: false, error: "Could not record event" }, 502);

  // Match the server order; amount must equal the order total.
  const find = await fetch(
    `${url}/rest/v1/orders?restaurant_id=eq.${RESTAURANT_ID}` +
    `&select=id,status,total,notes&order=created_at.desc&limit=50`,
    { headers: admin });
  if (!find.ok) return json({ ok: false, error: "Server problem" }, 502);
  const rows = await find.json();
  const order = rows.find((r: any) => {
    try { return JSON.parse(r.notes || "{}").client_ref === clientRef; }
    catch { return false; }
  });
  if (!order) return json({ ok: false, error: "Order not found" }, 404);
  if (Math.round(amount) !== Math.round(Number(order.total))) {
    return json({ ok: false, error: "Amount does not match bill" }, 409);
  }
  if (order.status === "cancelled") return json({ ok: false, error: "Order cancelled" }, 409);

  const notes = JSON.parse(order.notes || "{}");
  if (notes.paid === true) return json({ ok: true, duplicate: true });
  notes.paid = true;
  notes.payMethod = "Online";
  notes.paidTotal = Math.round(amount);
  notes.payment = {
    ...(notes.payment || {}), state: "paid", method: "Online",
    provider, amount: Math.round(amount), source: "webhook",
    eventId, verifiedAt: Date.now(),
  };
  const patch = await fetch(`${url}/rest/v1/orders?id=eq.${order.id}`, {
    method: "PATCH",
    headers: { ...admin, "Content-Type": "application/json", Prefer: "return=representation" },
    body: JSON.stringify({ notes: JSON.stringify(notes) }),
  });
  const patched = patch.ok ? await patch.json().catch(() => []) : [];
  if (!patch.ok || !Array.isArray(patched) || patched.length === 0) {
    return json({ ok: false, error: "Could not mark paid" }, 502);
  }
  await fetch(
    `${url}/rest/v1/webhook_events?provider=eq.${provider}&event_id=eq.${encodeURIComponent(eventId)}`,
    { method: "PATCH",
      headers: { ...admin, "Content-Type": "application/json", Prefer: "return=minimal" },
      body: JSON.stringify({ order_id: order.id, processed_at: new Date().toISOString() }) }
  ).catch(() => {});
  return json({ ok: true, state: "paid" });
});
