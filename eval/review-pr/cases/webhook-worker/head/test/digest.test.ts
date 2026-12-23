import { expect, test } from "vitest";
import { uniqueOwners } from "../src/digest.js";
import type { Job } from "../src/types.js";

const job: Job = {
  id: "1",
  endpoint: { id: "e", url: "https://a.test", secret: "s", ownerEmail: "a@a.test" },
  payload: "{}",
  attempts: 0,
  status: "pending",
  createdAt: "2026-03-01T00:00:00Z",
};

test("owners are unique", () => {
  expect(uniqueOwners([job, job, job])).toEqual(["a@a.test"]);
});
