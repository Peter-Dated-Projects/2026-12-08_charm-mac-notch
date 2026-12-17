import assert from "node:assert/strict";
import { test } from "node:test";
import { parseMinutes } from "./minutes.ts";

test("empty uses the remembered length", () => {
  assert.deepEqual(parseMinutes(undefined), {});
  assert.deepEqual(parseMinutes("  "), {});
});

test("whole minutes in range pass", () => {
  assert.deepEqual(parseMinutes("25"), { minutes: 25 });
  assert.deepEqual(parseMinutes(" 1 "), { minutes: 1 });
  assert.deepEqual(parseMinutes("1439"), { minutes: 1439 });
});

test("anything else is rejected", () => {
  for (const text of ["0", "1440", "-5", "2.5", "1e2", "lots", "25m"]) assert.equal(parseMinutes(text), "invalid", text);
});
