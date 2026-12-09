import { test } from "node:test";
import assert from "node:assert/strict";
import { base64ToBytes, bytesToBase64, sealForRecipient } from "../src/seal.js";

const INFO = {
  receipt: new TextEncoder().encode("finance receipt v1"),
  confirmation: new TextEncoder().encode("finance confirmation v1"),
};

// Mirrors what the Mac does with CryptoKit, so a format change on either side fails here first.
async function openAsRecipient(envelope, recipientKeys, purpose) {
  assert.equal(envelope.v, 1);
  const ephemeralPublicKey = base64ToBytes(envelope.epk);
  const recipientPublicKey = new Uint8Array(await crypto.subtle.exportKey("raw", recipientKeys.publicKey));
  const ephemeral = await crypto.subtle.importKey("raw", ephemeralPublicKey, { name: "X25519" }, false, []);
  const shared = await crypto.subtle.deriveBits({ name: "X25519", public: ephemeral }, recipientKeys.privateKey, 256);
  const hkdfKey = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
  const salt = new Uint8Array([...ephemeralPublicKey, ...recipientPublicKey]);
  const key = await crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt, info: INFO[purpose] }, hkdfKey, { name: "AES-GCM", length: 256 }, false, ["decrypt"],
  );
  const plaintext = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: base64ToBytes(envelope.nonce), additionalData: INFO[purpose] }, key, base64ToBytes(envelope.ct),
  );
  const inflated = new Blob([plaintext]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
  return JSON.parse(new TextDecoder().decode(await new Response(inflated).arrayBuffer()));
}

async function recipient() {
  const keys = await crypto.subtle.generateKey({ name: "X25519" }, true, ["deriveBits"]);
  const publicKey = bytesToBase64(new Uint8Array(await crypto.subtle.exportKey("raw", keys.publicKey)));
  return { keys, publicKey };
}

test("a sealed receipt opens with the recipient key only", async () => {
  const { keys, publicKey } = await recipient();
  const payload = { kind: "transaction", nodes: [{ t: "Total" }, { t: "Rp1.000,00" }] };
  const envelope = await sealForRecipient(payload, publicKey, "receipt");
  assert.deepEqual(await openAsRecipient(envelope, keys, "receipt"), payload);
  assert.doesNotMatch(JSON.stringify(envelope), /Total|1\.000/);

  const stranger = await crypto.subtle.generateKey({ name: "X25519" }, true, ["deriveBits"]);
  await assert.rejects(openAsRecipient(envelope, stranger, "receipt"));
});

test("a receipt can't be opened as a confirmation, nor the other way round", async () => {
  const { keys, publicKey } = await recipient();
  const receipt = await sealForRecipient({ nodes: [] }, publicKey, "receipt");
  const confirmation = await sealForRecipient({ raw: "x", receivedAt: 1 }, publicKey, "confirmation");
  await assert.rejects(openAsRecipient(receipt, keys, "confirmation"));
  await assert.rejects(openAsRecipient(confirmation, keys, "receipt"));
  assert.deepEqual(await openAsRecipient(confirmation, keys, "confirmation"), { raw: "x", receivedAt: 1 });
  await assert.rejects(sealForRecipient({}, publicKey, "code"));
});

test("a full-size email of incompressible bytes stays within the Mac's limits", async () => {
  const { keys, publicKey } = await recipient();
  let state = 1;
  const nextByte = () => ((state = (state * 1103515245 + 12345) >>> 0) >>> 16) & 0xff;
  const raw = Array.from({ length: 256 * 1024 }, () => String.fromCharCode(nextByte())).join("");
  const payload = { raw, receivedAt: 1 };
  const envelope = await sealForRecipient(payload, publicKey, "confirmation");
  assert.equal((await openAsRecipient(envelope, keys, "confirmation")).raw, raw);
  // RelayEnvelope.maximumInflatedBytes on the Mac; one WebSocket message for the sealed copy.
  assert.ok(new TextEncoder().encode(JSON.stringify(payload)).length < 2 * 1024 * 1024);
  assert.ok(envelope.ct.length < 1024 * 1024);
});
