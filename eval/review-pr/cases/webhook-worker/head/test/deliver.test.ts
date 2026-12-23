import { expect, test } from "vitest";
import { sign } from "../src/deliver.js";

test("sign is a hex sha256", () => {
  expect(sign("s", "p")).toMatch(/^[0-9a-f]{64}$/);
});
