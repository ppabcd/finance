import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { fixtureEmails, fixtureReceipt } from "../../tools/compact_fixtures.mjs";

// The Swift tests read templates/**/fixtures/*.receipt.json as if this Worker had sealed them.
// Regenerate with: node tools/compact_fixtures.mjs
test("every template fixture's receipt is what the Worker makes of its email", () => {
  const emails = fixtureEmails();
  assert.ok(emails.length > 0);
  for (const emlPath of emails) {
    const receiptPath = emlPath.replace(/\.eml$/, ".receipt.json");
    assert.ok(existsSync(receiptPath), `${receiptPath} is missing`);
    assert.equal(readFileSync(receiptPath, "utf8"), fixtureReceipt(emlPath), `${receiptPath} is stale`);
  }
});
