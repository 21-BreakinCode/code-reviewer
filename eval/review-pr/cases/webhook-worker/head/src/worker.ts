import { deliver } from "./deliver.js";
import { isDue } from "./retry.js";
import type { Store } from "./store.js";

export async function runOnce(store: Store, now = Date.now()): Promise<number> {
  const jobs = (await store.pending()).filter((job) => isDue(job, now));
  for (const job of jobs) await deliver(job, store);
  return jobs.length;
}
