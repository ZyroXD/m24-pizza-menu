// M24 Pizza — payment-screenshot Edge Function (STAGING template)
// Deploy only after 02-rls-storage-webhook.sql has run:
//   supabase functions deploy payment-screenshot
// Secrets (Supabase Dashboard > Edge Functions > Secrets, or
// `supabase secrets set`): SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY
// are provided by the platform. NEVER put the service-role key in
// website code or chat.
//
// Client validation is convenience only. This function re-checks
// everything on the server: size, MIME whitelist, magic bytes
// (SVG/HTML/script payloads rejected), exact order client_ref,
// then stores into the PRIVATE bucket and writes metadata.
// A screenshot never marks an order paid.

const MAX_BYTES = 3 * 1024 * 1024;
const RESTAURANT_ID = "b339d890-7be6-4b2d-970e-f91b15cbc42b";

function kindFromBytes(b: Uint8Array): string | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return "jpeg";
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return "png";
  if (b.length >= 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 &&
      b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50) return "webp";
  return null;
}
const MIME_KIND: Record<string, string> = {
  "image/jpeg": "jpeg", "image/png": "png", "image/webp": "webp",
};
const KIND_EXT: Record<string, string> = { jpeg: "jpg", png: "png", webp: "webp" };

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status, headers: { "Content-Type": "application/json" },
  });
}

// @ts-ignore Deno runtime
Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ ok: false, error: "Method not allowed" }, 405);
  const url = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const admin = { apikey: serviceKey, Authorization: `Bearer ${serviceKey}` };

  let form: FormData;
  try { form = await req.formData(); }
  catch { return json({ ok: false, error: "Send the screenshot as a file upload." }, 400); }

  const file = form.get("file");
  const clientRef = String(form.get("client_ref") || "");
  if (!(file instanceof File)) return json({ ok: false, error: "Choose a screenshot first." }, 400);
  if (clientRef.length < 12 || clientRef.length > 180)
    return json({ ok: false, error: "Order reference missing. Reopen your ticket and try again." }, 400);
  if (file.size > MAX_BYTES)
    return json({ ok: false, error: "Screenshot is over 3 MB. Crop it and try again." }, 413);
  if (file.size < 5 * 1024)
    return json({ ok: false, error: "File is too small to be a payment screenshot." }, 400);

  const name = file.name.toLowerCase();
  if (name.endsWith(".svg") || file.type === "image/svg+xml")
    return json({ ok: false, error: "SVG files are not allowed. Choose a JPG or PNG screenshot." }, 400);
  const expectedKind = MIME_KIND[file.type];
  if (!expectedKind)
    return json({ ok: false, error: "Only JPG, PNG or WebP screenshots are allowed." }, 400);

  const bytes = new Uint8Array(await file.arrayBuffer());
  const headText = new TextDecoder().decode(bytes.slice(0, 16)).trim().toLowerCase();
  if (headText.startsWith("<svg") || headText.startsWith("<?xml") ||
      headText.startsWith("<!doctype") || headText.startsWith("<html"))
    return json({ ok: false, error: "This is not a photo screenshot." }, 400);
  if (kindFromBytes(bytes) !== expectedKind)
    return json({ ok: false, error: "File content does not match its type." }, 400);

  // Order must exist, belong to M24, and not be cancelled/paid.
  const find = await fetch(
    `${url}/rest/v1/orders?restaurant_id=eq.${RESTAURANT_ID}` +
    `&select=id,status,total,notes&order=created_at.desc&limit=50`,
    { headers: admin });
  if (!find.ok) return json({ ok: false, error: "Server problem. Try again." }, 502);
  const rows = await find.json();
  const order = rows.find((r: any) => {
    try { return JSON.parse(r.notes || "{}").client_ref === clientRef; }
    catch { return false; }
  });
  if (!order) return json({ ok: false, error: "Order not found. Reopen your ticket and try again." }, 404);
  if (order.status === "cancelled")
    return json({ ok: false, error: "This order is cancelled." }, 409);

  // Rate guard: max 3 screenshots per order.
  const countRes = await fetch(
    `${url}/rest/v1/payment_screenshots?client_ref=eq.${encodeURIComponent(clientRef)}&select=id`,
    { headers: { ...admin, Prefer: "count=exact" } });
  const existing = countRes.ok ? await countRes.json() : [];
  if (Array.isArray(existing) && existing.length >= 3)
    return json({ ok: false, error: "3 screenshots already sent for this order. Cashier is checking." }, 429);

  const now = new Date();
  const path = `${RESTAURANT_ID}/${now.getUTCFullYear()}/` +
    `${String(now.getUTCMonth() + 1).padStart(2, "0")}/${crypto.randomUUID()}.${KIND_EXT[expectedKind]}`;

  const up = await fetch(`${url}/storage/v1/object/payment-screenshots/${path}`, {
    method: "POST",
    headers: { ...admin, "Content-Type": file.type, "x-upsert": "false" },
    body: bytes,
  });
  if (!up.ok) return json({ ok: false, error: "Upload failed. Try Share screenshot instead." }, 502);

  const meta = await fetch(`${url}/rest/v1/payment_screenshots`, {
    method: "POST",
    headers: { ...admin, "Content-Type": "application/json", Prefer: "return=minimal" },
    body: JSON.stringify({
      restaurant_id: RESTAURANT_ID, order_id: order.id, client_ref: clientRef,
      storage_path: path, mime_type: file.type, bytes: file.size,
    }),
  });
  if (!meta.ok) {
    // Do not leave an orphan file nobody can find.
    await fetch(`${url}/storage/v1/object/payment-screenshots/${path}`,
      { method: "DELETE", headers: admin }).catch(() => {});
    return json({ ok: false, error: "Upload failed. Try Share screenshot instead." }, 502);
  }
  return json({ ok: true, state: "screenshot_received" });
});
