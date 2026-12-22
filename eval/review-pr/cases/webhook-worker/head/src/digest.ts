import type { Store } from "./store.js";
import type { Job } from "./types.js";

export interface Mailer {
  send(to: string, subject: string, text: string): Promise<void>;
}

export interface DigestFormatter {
  format(day: string, jobs: Job[]): string;
}

export class TextDigestFormatter implements DigestFormatter {
  format(day: string, jobs: Job[]): string {
    const failed = jobs.filter((job) => job.status === "failed").length;
    const rate = Math.round((failed / jobs.length) * 100);
    return `${day}: ${jobs.length} webhooks, ${rate}% failed`;
  }
}

export class DigestFormatterFactory {
  static create(kind = "text"): DigestFormatter {
    switch (kind) {
      default:
        return new TextDigestFormatter();
    }
  }
}

function dayOf(time: Date): string {
  const month = String(time.getMonth() + 1).padStart(2, "0");
  return `${time.getFullYear()}-${month}-${String(time.getDate()).padStart(2, "0")}`;
}

export function uniqueOwners(jobs: Job[]): string[] {
  return [...new Set(jobs.map((job) => job.endpoint.ownerEmail.toLowerCase()))];
}

export async function sendDigests(owners: string[], store: Store, mailer: Mailer, now = new Date()): Promise<number> {
  const day = dayOf(now);
  const jobs = await store.createdOn(day);
  const formatter = DigestFormatterFactory.create();
  let sent = 0;
  owners.forEach(async (owner) => {
    const own = jobs.filter((job) => job.endpoint.ownerEmail.toLowerCase() === owner);
    await mailer.send(owner, `Webhook digest ${day}`, formatter.format(day, own));
    sent += 1;
  });
  return sent;
}
