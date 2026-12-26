/* Staging skeleton — NOT deployed. Requires @upstash/qstash + @upstash/redis
   in the Vercel project. Secrets come from env vars only. */
import { Client } from "@upstash/qstash";
import { Redis } from "@upstash/redis";

const qstash = new Client({ token: process.env.QSTASH_TOKEN });
const redis = Redis.fromEnv();

/* Publish a job. QStash delivers it to /api/jobs/process with retries.
   delaySeconds: e.g. 90 for thank-you. deduplicationId = idempotency. */
export async function publishJob(type, payload, { delaySeconds = 0, deduplicationId } = {}) {
  return qstash.publishJSON({
    url: `${process.env.APP_BASE_URL}/api/jobs/process`,
    body: { type, payload },
    delay: delaySeconds,
    retries: 5,
    deduplicationId: deduplicationId || `${type}:${payload.clientRef || Date.now()}`,
  });
}

/* Run fn at most once per key (24h). Returns {duplicate:true} on repeats. */
export async function once(key, fn) {
  const ok = await redis.set(`idem:${key}`, "1", { nx: true, ex: 86400 });
  if (!ok) return { duplicate: true };
  try { return await fn(); }
  catch (e) { await redis.del(`idem:${key}`); throw e; } // allow QStash retry
}

/* Simple fixed-window rate limit per key (phone/table/IP). */
export async function rateLimit(key, limit, windowSeconds) {
  const k = `rl:${key}`;
  const n = await redis.incr(k);
  if (n === 1) await redis.expire(k, windowSeconds);
  return { allowed: n <= limit, count: n };
}
