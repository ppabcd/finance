// Seals a payload so only the Mac can open it: the JSON is deflated (raw DEFLATE), then
// ephemeral X25519 key agreement with the Mac's public key, HKDF-SHA256 and AES-256-GCM.
// The Mac mirrors this with CryptoKit (RelayEnvelope.swift). Each purpose has its own HKDF info,
// which is also the AES-GCM associated data, so a receipt can't be opened as a confirmation or
// the other way round.

export const ENVELOPE_VERSION = 1;
const INFO = {
  receipt: new TextEncoder().encode("finance receipt v1"),
  confirmation: new TextEncoder().encode("finance confirmation v1"),
};
const NONCE_BYTES = 12;

export async function sealForRecipient(payload, recipientPublicKeyBase64, purpose) {
  const info = INFO[purpose];
  if (!info) throw new Error(`unknown envelope purpose ${purpose}`);
  const recipientPublicKey = base64ToBytes(recipientPublicKeyBase64);
  const ephemeral = await crypto.subtle.generateKey({ name: "X25519" }, true, ["deriveBits"]);
  const ephemeralPublicKey = new Uint8Array(await crypto.subtle.exportKey("raw", ephemeral.publicKey));
  const messageKey = await deriveMessageKey(ephemeral.privateKey, { recipientPublicKey, ephemeralPublicKey, info });
  const nonce = crypto.getRandomValues(new Uint8Array(NONCE_BYTES));
  const plaintext = await deflateRaw(new TextEncoder().encode(JSON.stringify(payload)));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData: info }, messageKey, plaintext);
  return {
    v: ENVELOPE_VERSION,
    epk: bytesToBase64(ephemeralPublicKey),
    nonce: bytesToBase64(nonce),
    ct: bytesToBase64(new Uint8Array(ciphertext)),
  };
}

async function deriveMessageKey(ephemeralPrivateKey, { recipientPublicKey, ephemeralPublicKey, info }) {
  const recipient = await crypto.subtle.importKey("raw", recipientPublicKey, { name: "X25519" }, false, []);
  const sharedSecret = await crypto.subtle.deriveBits({ name: "X25519", public: recipient }, ephemeralPrivateKey, 256);
  const hkdfKey = await crypto.subtle.importKey("raw", sharedSecret, "HKDF", false, ["deriveKey"]);
  const salt = new Uint8Array([...ephemeralPublicKey, ...recipientPublicKey]);
  return crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt, info },
    hkdfKey,
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt"],
  );
}

export async function deflateRaw(bytes) {
  const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream("deflate-raw"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

export function base64ToBytes(base64) {
  return Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
}

export function bytesToBase64(bytes) {
  let binary = "";
  for (let start = 0; start < bytes.length; start += 8192) {
    binary += String.fromCharCode(...bytes.subarray(start, start + 8192));
  }
  return btoa(binary);
}
