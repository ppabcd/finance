import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  bankSenderCheck, googleAuthenticationResults, isAlignedPass, transactionPayload,
} from "../src/transactions.js";

// A blu QRIS receipt with made-up people, amounts and references, as Gmail forwards it.
const bluQris = readFileSync(new URL("./fixtures/blu-qris.eml", import.meta.url), "latin1");
const bluFrom = "blu by BCA Digital <receipts@blubybcadigital.id>";

test("a listed bank whose DKIM Gmail confirmed passes", () => {
  assert.deepEqual(bankSenderCheck(bluFrom, bluQris, ["receipts@blubybcadigital.id"]),
    { from: "receipts@blubybcadigital.id", domain: "blubybcadigital.id" });
});

test("senders off the transaction list are refused", () => {
  assert.equal(bankSenderCheck(bluFrom, bluQris, ["bca@bca.co.id"]).rejection, "Sender not on the transaction list");
  assert.equal(bankSenderCheck("", bluQris, ["receipts@blubybcadigital.id"]).rejection, "Sender not on the transaction list");
});

test("Gmail's own result counts, not a forged one further down", () => {
  const forged = [
    "Authentication-Results: mx.google.com; dkim=fail header.i=@blubybcadigital.id",
    "Authentication-Results: mx.google.com; dkim=pass header.i=@blubybcadigital.id",
    "", "body",
  ].join("\r\n");
  assert.equal(bankSenderCheck(bluFrom, forged, ["receipts@blubybcadigital.id"]).rejection,
    "Bank sender authentication not confirmed");
  assert.match(googleAuthenticationResults(bluQris), /^mx\.google\.com;/);
});

test("alignment: DMARC for the From domain, or DKIM from it or a parent; SPF alone isn't enough", () => {
  assert.equal(isAlignedPass("mx.google.com; dmarc=pass (p=none) header.from=bca.co.id", "bca.co.id"), true);
  assert.equal(isAlignedPass("mx.google.com; dmarc=pass header.from=evil.test", "bca.co.id"), false);
  assert.equal(isAlignedPass("mx.google.com; dkim=pass header.d=bca.co.id", "mail.bca.co.id"), true);
  assert.equal(isAlignedPass("mx.google.com; dkim=pass header.i=@notbca.co.id", "bca.co.id"), false);
  assert.equal(isAlignedPass("mx.google.com; dkim=pass header.d=sendgrid.net", "bca.co.id"), false);
  assert.equal(isAlignedPass("mx.google.com; spf=pass smtp.mailfrom=bca.co.id", "bca.co.id"), false);
});

test("a receipt is sealed as its text nodes, labels next to their values", () => {
  const payload = transactionPayload(bluQris, { from: "receipts@blubybcadigital.id", domain: "blubybcadigital.id", rawTruncated: false });
  assert.equal(payload.kind, "transaction");
  assert.equal(payload.subject, "Transaksimu Pakai blu Berhasil");
  assert.equal(payload.date, "Mon, 7 Dec 2026 10:38:44 +0700 (WIB)");
  assert.equal(payload.raw, undefined);
  assert.equal(payload.truncated, false);
  const texts = payload.nodes.map((node) => node.t);
  assert.deepEqual(texts.slice(texts.indexOf("Total"), texts.indexOf("Total") + 4), ["Total", "Rp", "27.000", ",00"]);
  assert.equal(texts[texts.indexOf("No. Ref blu") + 1], "ABCD EFGH IJK0");
  const merchant = payload.nodes.find((node) => node.t === "WARUNG CONTOH, Tangerang");
  assert.deepEqual([merchant.col, merchant.cols], [2, 3]);
  assert.ok(texts.every((text) => !/<[a-z/!]/i.test(text)), "no markup reaches the Mac");
});

test("a receipt that can't be reduced is sealed raw", () => {
  const raw = "From: x@bank.test\r\nSubject: Mutasi\r\nContent-Type: text/html; charset=shift_jis\r\n\r\n<p>x</p>";
  const payload = transactionPayload(raw, { from: "x@bank.test", domain: "bank.test", rawTruncated: true });
  assert.equal(payload.raw, raw);
  assert.equal(payload.nodes, undefined);
  assert.equal(payload.truncated, true);
  assert.equal(payload.subject, "Mutasi");
});
