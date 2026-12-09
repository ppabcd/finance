import { test } from "node:test";
import assert from "node:assert/strict";
import { MAX_SENDERS, isAllowedSender, senderRejection, seededSenderList, validSenderList } from "../src/senders.js";

test("sender lists are cleaned and deduplicated", () => {
  assert.deepEqual(validSenderList([" Alex@Gmail.com", "alex@gmail.com", "work@example.co.id"]),
    ["alex@gmail.com", "work@example.co.id"]);
});

test("bad sender lists are refused", () => {
  assert.equal(validSenderList([]), null);
  assert.equal(validSenderList("alex@gmail.com"), null);
  assert.equal(validSenderList(["not-an-address"]), null);
  assert.equal(validSenderList(["a@b.co,c@d.co"]), null);
  assert.equal(validSenderList([42]), null);
  assert.equal(validSenderList(Array.from({ length: MAX_SENDERS + 1 }, (_, i) => `u${i}@x.co`)), null);
});

test("binding seed splits on commas", () => {
  assert.deepEqual(seededSenderList("a@x.co,b@y.co"), ["a@x.co", "b@y.co"]);
  assert.deepEqual(seededSenderList(undefined), []);
});

test("any listed account may forward, Gmail tags and dots ignored", () => {
  const allowed = ["alex.b@gmail.com", "work@example.co.id"];
  const viaGmail = { envelopeFrom: "alexb+caf_=transaction=example.com@gmail.com", headerFrom: "Bank <receipts@bank.example>" };
  const viaWork = { envelopeFrom: "work@example.co.id", headerFrom: "Bank <receipts@bank.example>" };
  const stranger = { envelopeFrom: "spam@evil.test", headerFrom: "alex.b@gmail.com" };
  assert.equal(isAllowedSender(viaGmail, allowed), true);
  assert.equal(isAllowedSender(viaWork, allowed), true);
  assert.equal(isAllowedSender(stranger, allowed), false);
});

test("Gmail forwarding confirmation is let through only from Google", () => {
  const header = "Gmail Team <forwarding-noreply@google.com>";
  assert.equal(isAllowedSender({ envelopeFrom: "forwarding-noreply@google.com", headerFrom: header }, []), true);
  assert.equal(isAllowedSender({ envelopeFrom: "x@evil.test", headerFrom: header }, []), false);
  assert.equal(isAllowedSender({ envelopeFrom: "x@evilgoogle.com", headerFrom: header }, []), false);
  assert.equal(isAllowedSender({ envelopeFrom: "bounce@mail.google.com", headerFrom: header }, []), true);
});

test("addresses with a second @ or quoting match nothing", () => {
  const allowed = ["alex@gmail.com"];
  assert.equal(isAllowedSender({ envelopeFrom: "alex@gmail.com@evil.test", headerFrom: "" }, allowed), false);
  assert.equal(isAllowedSender({ envelopeFrom: "\"alex@gmail.com\"@evil.test", headerFrom: "" }, allowed), false);
});

test("a Cloudflare authentication result must vouch for the envelope domain", () => {
  const allowed = ["alex@gmail.com"];
  const forwarded = (results) => ({ envelopeFrom: "alex+caf_=transaction=example.com@gmail.com", headerFrom: "", authenticationResults: results });
  const spfPass = "i=2; mx.cloudflare.net; dkim=none; spf=pass (mx.cloudflare.net) smtp.mailfrom=alex+caf_=transaction=example.com@gmail.com";
  const dkimPass = "mx.cloudflare.net; dkim=pass header.d=gmail.com header.s=20230601; spf=softfail smtp.mailfrom=x@gmail.com";
  const spoofed = "mx.cloudflare.net; dkim=none; spf=fail smtp.mailfrom=alex@gmail.com; dmarc=fail header.from=gmail.com";
  const lookalike = "mx.cloudflare.net; dkim=pass header.d=gmail.com.evil.test; spf=pass smtp.mailfrom=a@evilgmail.com";
  assert.equal(isAllowedSender(forwarded(spfPass), allowed), true);
  assert.equal(isAllowedSender(forwarded(dkimPass), allowed), true);
  assert.equal(isAllowedSender(forwarded(spoofed), allowed), false);
  assert.equal(isAllowedSender(forwarded(lookalike), allowed), false);
  assert.equal(isAllowedSender(forwarded("other.example; spf=fail"), allowed), true, "only Cloudflare's own result counts");
});

test("Gmail forwards pass whichever way Cloudflare writes the SPF result", () => {
  const allowed = ["nama@gmail.com"];
  const envelopeFrom = "nama+caf_=transaction=example.tech@gmail.com";
  const forms = [
    `i=2; mx.cloudflare.net; dkim=pass header.d=example.co.id; spf=pass smtp.mailfrom="${envelopeFrom}"`,
    `mx.cloudflare.net; spf=pass smtp.mailfrom=<${envelopeFrom}>; dmarc=pass header.from=example.co.id`,
    `mx.cloudflare.net; spf=pass (mx.cloudflare.net: domain of ${envelopeFrom} designates 209.85.1.1 as permitted sender) smtp.helo=mail-sor-f41.google.com`,
    "mx.cloudflare.net; dkim=pass header.i=@gmail.com header.s=20230601; spf=neutral",
  ];
  for (const authenticationResults of forms) {
    assert.equal(isAllowedSender({ envelopeFrom, headerFrom: "", authenticationResults }, allowed), true, authenticationResults);
  }
});

test("the rejection says which check stopped the mail", () => {
  const allowed = ["nama@gmail.com"];
  const failed = "mx.cloudflare.net; spf=fail smtp.mailfrom=nama@gmail.com";
  assert.equal(senderRejection({ envelopeFrom: "x@evil.test", headerFrom: "" }, allowed), "Sender not on the allowed list");
  assert.equal(senderRejection({ envelopeFrom: "nama@gmail.com", headerFrom: "", authenticationResults: failed }, allowed),
    "Sender authentication not confirmed");
  assert.equal(senderRejection({ envelopeFrom: "nama@gmail.com", headerFrom: "" }, allowed), null);
});

test("a Google Workspace forward matches its listed address", () => {
  const forwarded = { envelopeFrom: "someone+caf_=transaction=relay.example@example.com", headerFrom: "Site <no@site.test>" };
  assert.equal(isAllowedSender(forwarded, ["someone@example.com"]), true);
  assert.equal(isAllowedSender({ envelopeFrom: "someone+other@example.com", headerFrom: "" }, ["someone@example.com"]), false);
});
