# M24 blue-green deployment (final53)
- Green (live): `?slot=green&v=final53` — new build, own SW cache final53.
- Blue (rollback): `?slot=blue&v=final52` — previous build, own SW cache final52.
- Switch: Profile → Blue-green deployment → Green/Blue, or edit slot+v in link.
- Data: both slots share same Supabase (orders/menu/deals) — rollback never loses orders.
- Promote: ship next build as green with new v, keep old v as blue for one cycle.
- Honest limit: GitHub Pages has no server-side traffic split; slot is per-device link/SW cache, not % rollout. True % split needs Cloudflare/Vercel.
