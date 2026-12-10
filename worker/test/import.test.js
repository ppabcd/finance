import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { importedReceipt, templateSenders } from "../../tools/receipts_from_eml.mjs";

const fixture = readFileSync(new URL("../../templates/id/blu/fixtures/qris.eml", import.meta.url), "latin1");

test("an imported email gets the relay's sender checks", () => {
  const senders = templateSenders();
  assert.ok(senders.includes("receipts@blubybcadigital.id"));
  const authenticated = `Authentication-Results: mx.google.com; dkim=pass header.i=@blubybcadigital.id\r\n${fixture}`;
  const imported = importedReceipt(authenticated, senders);
  assert.equal(imported.receipt.domain, "blubybcadigital.id");
  assert.equal(imported.id, importedReceipt(authenticated, senders).id);
  assert.ok(imported.receipt.nodes.length > 0);
  assert.equal(importedReceipt(fixture, senders).rejection, "Bank sender authentication not confirmed");
  assert.equal(importedReceipt(authenticated, ["someone@else.id"]).rejection, "Sender not on the transaction list");
});
