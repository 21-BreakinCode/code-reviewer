import { deliver } from "./deliver.js";
import type { Store } from "./store.js";

export async function runOnce(store: Store): Promise<number> {
  const jobs = await store.pending();
  for (const job of jobs) await deliver(job, store);
  return jobs.length;
}
