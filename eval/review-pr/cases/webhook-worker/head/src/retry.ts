import type { Job } from "./types.js";

export const MAX_ATTEMPTS = 8;
const BASE_DELAY_SECONDS = 30;

/** Wait 30 s, 60 s, 120 s, ... between tries. */
export function nextTryAt(job: Job, now: number): number {
  return now + BASE_DELAY_SECONDS * 2 ** (job.attempts - 1);
}

export function shouldRetry(job: Job): boolean {
  return job.attempts <= MAX_ATTEMPTS;
}

export function isDue(job: Job, now: number): boolean {
  return job.nextTryAt === undefined || job.nextTryAt <= now;
}
