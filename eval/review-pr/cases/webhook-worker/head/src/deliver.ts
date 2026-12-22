import { createHmac } from "node:crypto";
import { nextTryAt, shouldRetry } from "./retry.js";
import type { Store } from "./store.js";
import type { Job } from "./types.js";

export function sign(secret: string, payload: string): string {
  return createHmac("sha256", secret).update(payload).digest("hex");
}

export async function deliver(job: Job, store: Store): Promise<void> {
  const tried = { ...job, attempts: job.attempts + 1 };
  try {
    const response = await fetch(job.endpoint.url, {
      method: "POST",
      body: job.payload,
      headers: { "x-signature": sign(job.endpoint.secret, job.payload) },
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error(`status ${response.status}`);
    await store.save({ ...tried, status: "sent" });
  } catch (error) {
    console.error("delivery failed", { job: job.id, endpoint: job.endpoint, error: String(error) });
    if (shouldRetry(tried)) {
      await store.save({ ...tried, status: "pending", nextTryAt: nextTryAt(tried, Date.now()) });
    } else {
      await store.save({ ...tried, status: "failed" });
    }
  }
}
