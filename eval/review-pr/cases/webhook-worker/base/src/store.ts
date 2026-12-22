import type { Job } from "./types.js";

export interface Store {
  pending(): Promise<Job[]>;
  createdOn(day: string): Promise<Job[]>;
  save(job: Job): Promise<void>;
}
