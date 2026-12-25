# M24 Pizza — STAGING (staging1)

Test copy of production **final20**. Production files
(`../index.html`, `../sw.js`, `../manifest.webmanifest`) are not
changed by anything in this folder.

- Staging customer: https://zyroxd.github.io/m24-pizza-menu/staging/?table=1&branch=gulshanabad&v=staging1
- Staging kitchen: https://zyroxd.github.io/m24-pizza-menu/staging/?staff=1&v=staging1
- Staging cashier: https://zyroxd.github.io/m24-pizza-menu/staging/?cashier=1&v=staging1
- Staging owner: https://zyroxd.github.io/m24-pizza-menu/staging/?owner=1&v=staging1
- Production (unchanged): https://zyroxd.github.io/m24-pizza-menu/?table=1&branch=gulshanabad&v=final20

Staging is `noindex`, has its own service-worker cache
(`m24-staging-*`, scope `/staging/`) and a yellow STAGING bar.
Design rules: `~/workspace/WEBSITE.md` — M24 colours/fonts kept,
one clear action per section, errors next to the field, max 2–3
effects per page, mobile + reduced motion.

## Safe mode (important)

There is no second Supabase database yet, so staging points at the
same project as production. **Staging safe mode is ON by default**:
reads work, writes (order, payment claim, kitchen/cashier status,
price save) are blocked with a clear message. Turn it off only in
the STAGING → Flags panel, only for a labelled test — test orders
are named `TEST STAGING — …` and land in the real kitchen.

## What was added in staging

1. **Indexing** — `supabase/01-indexing.sql`
2. **Toast messages** — typed toasts: Done / Problem / Note text
   labels (not colour-only), errors interrupt + stay 6.5s,
   `aria-live` assertive for errors, dedupe, queue capped at 3.
3. **Clear errors** — every DB/network failure becomes
   "what happened + what to do now" (offline, rate limit, sign-in,
   SQL-not-run, too large, waiting-order limit, server problem).
   Raw codes go to the error log only.
4. **Row level security** — `supabase/02-rls-storage-webhook.sql`:
   profiles table, staff/owner seeded from existing auth users,
   orders/customers only for this restaurant's profiles, price
   writes owner-only, anon still insert-waiting-order only.
   The SQL stops itself if staff/owner auth users are missing.
5. **Verify webhook / payment** — there is no merchant webhook
   yet, so no secret was invented. Customer gets
   "Check payment status" (server re-read, amount/provider/request
   compared; pending is never shown as Paid). Signed-webhook path
   is prepared server-side in
   `supabase/functions/payment-webhook/` (HMAC-SHA256, constant-time
   compare, amount match, idempotent event table). It returns
   503 until a real merchant secret is configured.
6. **Payment screenshot** — in the bill box. Validation:
   JPG/PNG/WebP only; **SVG rejected** by extension, MIME and
   content; double extensions rejected; max **3 MB**, min 5 KB;
   magic-byte check must match the claimed type; real image
   decode; 200×200 to 8000×8000; re-encoded to clean JPEG
   (EXIF/location stripped). Inline error next to the field.
   Share-to-cashier works now (phone share sheet → WhatsApp).
   Private upload is flag-gated OFF until the bucket SQL +
   `payment-screenshot` Edge Function are deployed; the button
   says so honestly instead of claiming "sent".
   Private storage plan: bucket `payment-screenshots`,
   `public=false`, 3 MB + MIME limits enforced by storage,
   no anon policies, staff read via signed URLs, upload only
   through the Edge Function (server re-validates everything,
   max 3 per order). Screenshot is evidence, never proof —
   cashier still checks the JazzCash/Easypaisa account.
7. **Error tracking** — local scrubbed ring-buffer log (50,
   phone/email/token/order-ref removed), window + promise + DB +
   toast errors, view/copy/clear in STAGING → Flags.
   No external service, no fake DSN. Later: send to an Edge
   Function / Sentry with a real project.
8. **Feature flags** — defaults in `staging.js`, per-phone panel
   (STAGING bar → Flags), URL override `?flag_screenshot_upload=1`,
   server copy in `feature_flags` table (public read, owner write).

## Run order (owner/Mughees, in Supabase)

1. SQL Editor → run `supabase/01-indexing.sql`
2. Confirm Authentication → Users has `staff@m24.local` and
   `owner@m24.local`, then run `supabase/02-rls-storage-webhook.sql`
3. Dashboard → Authentication → turn OFF "Allow new users to sign up"
4. Test staging: kitchen/cashier/owner sign-in still works,
   customer order (safe mode off, labelled test) reaches kitchen,
   anon cannot read orders (verification queries are in the SQL)
5. Only then deploy Edge Functions and set secrets:
   `supabase functions deploy payment-screenshot`
   (`payment-webhook` only when a merchant account + secret exist)
6. Set `screenshotEndpoint` in `staging.js`, turn
   `screenshot_upload` flag on, test one screenshot end to end
7. Production promotion is a separate step after staging passes
   on Mughees's phone. Nothing here auto-promotes.

## Files

- `index.html` — final20 copy + staging title/noindex/layer tags
- `staging.js` / `staging.css` — the staging layer
- `sw.js` / `manifest.webmanifest` / `icon.svg` — staging PWA
- `supabase/01-indexing.sql`
- `supabase/02-rls-storage-webhook.sql`
- `supabase/functions/payment-screenshot/index.ts`
- `supabase/functions/payment-webhook/index.ts`
