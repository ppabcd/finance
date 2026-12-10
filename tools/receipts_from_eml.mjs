// Turns bank emails saved as .eml (Gmail: ⋮ → Download message) into one file that Finance reads
// with File → Import Receipts…, so receipts from before the relay was set up can be added.
// Each email gets exactly the relay Worker's checks: the sender must be a template's sender and
// Gmail's Authentication-Results must show DKIM or DMARC passing for its domain. Anything else is
// skipped and named. The output holds receipt text unencrypted: import it, then delete it.
// The input may also be one JSON file holding an array of raw emails.
//   node tools/receipts_from_eml.mjs <folder with .eml files | emails.json> <output.json>
import { createHash } from "node:crypto";
import { readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { parseHeaders } from "../worker/src/mime.js";
import { bankSenderCheck, transactionPayload } from "../worker/src/transactions.js";

const templatesFolder = fileURLToPath(new URL("../templates/", import.meta.url));

/// Every sender a bundled template reads.
export function templateSenders(folder = templatesFolder) {
  return readdirSync(folder, { recursive: true })
    .filter((path) => path.endsWith(".json") && !path.split(/[\\/]/).includes("fixtures"))
    .flatMap((path) => JSON.parse(readFileSync(join(folder, path), "utf8")).match?.from ?? []);
}

/// The receipt the relay would have sealed, keyed by the email's Message-ID, or why it was skipped.
export function importedReceipt(raw, senders) {
  const headers = parseHeaders(raw.slice(0, /\r?\n\r?\n/.exec(raw)?.index ?? raw.length));
  const check = bankSenderCheck(headers.get("from") ?? "", raw, senders);
  if (check.rejection) return { rejection: check.rejection };
  const receivedAt = Date.parse(headers.get("date") ?? "");
  const key = headers.get("message-id") ?? raw;
  return {
    id: createHash("sha256").update(key).digest("hex").slice(0, 32),
    receipt: { ...transactionPayload(raw, { ...check, rawTruncated: false }), receivedAt: Number.isNaN(receivedAt) ? undefined : receivedAt },
  };
}

/// [name, raw email] pairs from a folder of .eml files or a JSON array of raw emails.
function rawEmails(input) {
  if (!statSync(input).isDirectory()) {
    return JSON.parse(readFileSync(input, "utf8")).map((raw, index) => [`email ${index + 1}`, raw]);
  }
  return readdirSync(input).filter((file) => file.endsWith(".eml")).sort()
    .map((name) => [name, readFileSync(join(input, name), "latin1")]);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [input, output] = process.argv.slice(2);
  if (!input || !output) throw new Error("usage: node tools/receipts_from_eml.mjs <folder | emails.json> <output.json>");
  const senders = templateSenders();
  const imported = [];
  const skipped = {};
  for (const [name, raw] of rawEmails(input)) {
    const result = importedReceipt(raw, senders);
    if (result.rejection) skipped[result.rejection] = [...(skipped[result.rejection] ?? []), name];
    else imported.push(result);
  }
  for (const [reason, names] of Object.entries(skipped)) console.log(`skipped ${names.length}: ${reason}`);
  writeFileSync(output, JSON.stringify({ kind: "finance-receipts", version: 1, receipts: imported }), { mode: 0o600 });
  console.log(`${imported.length} receipts written`);
}
