/* Staging skeleton — NOT deployed. QStash webhook receiver.
   Verifies the QStash signature, then runs the job idempotently.
   Payment jobs may only create PENDING claims — never mark Paid. */
import { Receiver } from "@upstash/qstash";
import { once } from "../../lib/queue.js";

const receiver = new Receiver({
  currentSigningKey: process.env.QSTASH_CURRENT_SIGNING_KEY,
  nextSigningKey: process.env.QSTASH_NEXT_SIGNING_KEY,
});

export const config = { api: { bodyParser: false } };

async function rawBody(req) {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  return Buffer.concat(chunks).toString("utf8");
}

const handlers = {
  "order-created": async (p) => {
    /* TODO on go-live: push notification to kitchen/cashier devices.
       Today kitchen polls Supabase, so this is a no-op marker job. */
    return { noted: p.clientRef };
  },
  "thankyou-whatsapp": async (p) => {
    /* Needs WhatsApp Business API to auto-send. Until approved, this job
       must only PREPARE the message for cashier tap-to-send. */
    return { prepared: true, phone: p.phone || null };
  },
  "analytics-rollup": async () => ({ rolled: true }),
};

export default async function handler(req, res) {
  if (req.method !== "POST") return res.status(405).json({ error: "method" });
  const body = await rawBody(req);
  const valid = await receiver.verify({
    signature: req.headers["upstash-signature"] || "", body,
  }).catch(() => false);
  if (!valid) return res.status(401).json({ error: "bad_signature" });

  const { type, payload } = JSON.parse(body || "{}");
  const fn = handlers[type];
  if (!fn) return res.status(400).json({ error: "unknown_job" });
  const key = `${type}:${payload?.clientRef || payload?.id || ""}`;
  const out = await once(key, () => fn(payload || {}));
  return res.status(200).json({ ok: true, ...out });
}
