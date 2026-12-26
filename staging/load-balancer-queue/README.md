# M24 Load Balancer + Job Queue — staging design (NOT deployed)

## Honest current state (production, final30)
- Hosting: GitHub Pages (static files, CDN-cached by GitHub). No server we control.
- Database/API: ONE Supabase project. No read replica configured.
- Therefore production has **no true server load balancer and no server job queue**.
  Anyone claiming otherwise for this stack is faking it.
- What final30 added on each phone (real): priority request scheduler
  (order/payment high, polling low, max 3 concurrent, last slot reserved),
  dedupe, retry+backoff+jitter for idempotent calls only, circuit-breaker
  load shedding of low work, read-endpoint round-robin ready for a replica,
  persisted job queue (screenshot retry / thank-you preparation / analytics),
  plus the existing offline order queue.
- At M24 scale (2 branches, 4+ tables, ~40k customers/month reported) this is
  enough. Supabase free/pro limits and order rate caps are the real ceiling,
  not page hosting.

## True load balancing options (when volume proves the need)
1. **Vercel (recommended next step, already connected):** move the site to
   Vercel; its edge network load-balances static + serverless functions across
   regions automatically. API routes in `api/` become the only write path.
2. **Cloudflare in front of GitHub Pages:** CDN + cache + rate limiting +
   load balancing to multiple origins (paid LB add-on). Good if staying static.
3. **Supabase read replica (Pro add-on):** put the replica URL in
   `CONFIG.supabase.readUrls` — final30 already round-robins GET reads to it
   with health cooldown. Writes always go to primary. Do NOT point readUrls at
   a second independent project: data would diverge.

## True server job queue (this folder)
- **Upstash QStash** = serverless queue: publish a job, QStash POSTs it to our
  Vercel function with retries, backoff, delay (thank-you after 90s), and
  dead-letter handling. No always-on worker to pay for.
- **Upstash Redis** = rate limiting + idempotency keys + price cache (true
  Redis, server-side — replaces the browser cache when API routes exist).
- Jobs: `order-created` (kitchen/cashier push later), `payment-claim`,
  `screenshot-verify` (staff alert), `thankyou-whatsapp` (needs WhatsApp
  Business API to auto-send; until then it only prepares the message),
  `analytics-rollup` (nightly owner numbers), `backup-export`.
- Rules: every job carries an idempotency key (client_ref); handlers must be
  safe to run twice; payment jobs can only set PENDING, never Paid;
  secrets (service-role key, QStash token) live ONLY in Vercel env vars.

## Files here
- `api/order.js` — validate + rate-limit + insert order (server recomputes
  prices), then publish `order-created` job. Skeleton, needs env + review.
- `api/jobs/process.js` — QStash webhook receiver, verifies signature,
  dispatches by job type, idempotent.
- `lib/queue.js` — QStash publish helper + Redis idempotency/rate-limit.
- `.env.example` — placeholders only, no real secrets.
- `vercel.json` — function region/timeout config.

## Go-live checklist (needs Mughees + owner decisions, money involved)
1. Vercel project + custom domain decision; point QR codes only after test.
2. Upstash account (QStash + Redis), env vars in Vercel, never in repo/chat.
3. Supabase service-role key ONLY in Vercel env; RLS stays on.
4. Load test on staging with labelled TEST orders; verify duplicate-job safety.
5. WhatsApp Business API approval before promising auto thank-you messages.
6. Price it into the monthly fee (Vercel/Upstash/Supabase Pro running costs).
