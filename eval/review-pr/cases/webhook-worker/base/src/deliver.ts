import { createHmac } from "node:crypto";
import type { Store } from "./store.js";
import type { Job } from "./types.js";
import { assertPublicUrl } from "./urls.js";

export function sign(secret: string, payload: string): string {
  return createHmac("sha256", secret).update(payload).digest("hex");
}

export async function deliver(job: Job, store: Store): Promise<void> {
  try {
    const url = await assertPublicUrl(job.endpoint.url);
    const response = await fetch(url, {
      method: "POST",
      body: job.payload,
      headers: { "x-signature": sign(job.endpoint.secret, job.payload) },
    });
    if (!response.ok) throw new Error(`status ${response.status}`);
    await store.save({ ...job, status: "sent", attempts: job.attempts + 1, lastError: null });
  } catch (error) {
    await store.save({ ...job, status: "failed", attempts: job.attempts + 1, lastError: String(error) });
  }
}
