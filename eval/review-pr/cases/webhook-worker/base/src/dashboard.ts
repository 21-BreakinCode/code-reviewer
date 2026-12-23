import type { Job } from "./types.js";

export function failureRows(jobs: Job[]): string[] {
  return jobs
    .filter((job) => job.status === "failed")
    .map((job) => `${job.id}  ${job.attempts} tries  ${job.lastError!.slice(0, 80)}`);
}
