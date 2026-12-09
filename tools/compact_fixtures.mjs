// Writes <fixture>.receipt.json next to every templates/**/fixtures/*.eml: the receipt exactly as
// the relay Worker would seal it (worker/src/transactions.js), which the Swift tests then read.
// worker/test/fixtures.test.js fails when a .receipt.json no longer matches its .eml.
//   node tools/compact_fixtures.mjs
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { addressIn, normalizeAddress } from "../worker/src/mail.js";
import { parseHeaders } from "../worker/src/mime.js";
import { transactionPayload } from "../worker/src/transactions.js";

export const templatesFolder = fileURLToPath(new URL("../templates/", import.meta.url));
// Fixtures are sealed as if received at this moment, so their receipts never change.
const FIXTURE_RECEIVED_AT = 1765000000000;

export function fixtureEmails(folder = templatesFolder) {
  return readdirSync(folder, { recursive: true })
    .filter((path) => path.split(/[\\/]/).includes("fixtures") && path.endsWith(".eml"))
    .sort()
    .map((path) => join(folder, path));
}

export function fixtureReceipt(emlPath) {
  const raw = readFileSync(emlPath, "latin1");
  const head = raw.slice(0, /\r?\n\r?\n/.exec(raw)?.index ?? raw.length);
  const from = normalizeAddress(addressIn(parseHeaders(head).get("from") ?? ""));
  const payload = transactionPayload(raw, { from, domain: from.split("@")[1], rawTruncated: false });
  return `${JSON.stringify({ ...payload, receivedAt: FIXTURE_RECEIVED_AT }, null, 2)}\n`;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  for (const emlPath of fixtureEmails()) {
    writeFileSync(emlPath.replace(/\.eml$/, ".receipt.json"), fixtureReceipt(emlPath));
    console.log(`wrote ${emlPath.replace(/\.eml$/, ".receipt.json")}`);
  }
}
