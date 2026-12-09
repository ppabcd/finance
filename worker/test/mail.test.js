import { test } from "node:test";
import assert from "node:assert/strict";
import { normalizeAddress, topmostAuthenticationResults } from "../src/mail.js";

test("Gmail forwarding envelope senders normalize to the account", () => {
  assert.equal(normalizeAddress("Alex.B+caf_=transaction=example.com@gmail.com"), "alexb@gmail.com");
  assert.equal(normalizeAddress("someone+tag@example.com"), "someone+tag@example.com", "tags are Gmail-only");
  assert.equal(normalizeAddress("someone+caf_=transaction=relay.example@example.com"), "someone@example.com",
    "Google Workspace forwards carry the same forwarding tag");
  assert.equal(normalizeAddress("some.one+caf_=transaction=relay.example@example.com"), "some.one@example.com");
  assert.equal(normalizeAddress("some.one@example.com"), "some.one@example.com");
});

test("only the topmost authentication result is read, unfolded", () => {
  const raw = "ARC-Authentication-Results: i=2; mx.cloudflare.net;\r\n\tspf=pass smtp.mailfrom=a@x.co\r\n"
    + "Authentication-Results: mx.cloudflare.net; spf=pass smtp.mailfrom=forged@x.co\r\n\r\n"
    + "Authentication-Results: in the body";
  assert.equal(topmostAuthenticationResults(raw), "i=2; mx.cloudflare.net; spf=pass smtp.mailfrom=a@x.co");
  assert.equal(topmostAuthenticationResults("From: a@x.co\r\n\r\nbody"), "");
});

test("addresses that aren't one plain local@domain normalize to nothing", () => {
  assert.equal(normalizeAddress("alex@gmail.com@evil.test"), "");
  assert.equal(normalizeAddress("\"alex@gmail.com\"@evil.test"), "");
  assert.equal(normalizeAddress("@gmail.com"), "");
});
