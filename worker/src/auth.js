// Who is calling. The original Mac's token is checked against the DEVICE_TOKEN_SHA256 secret (device
// "primary"); every other device was registered with a pairing code and is looked up in the Durable
// Object by the SHA-256 of its token. Only token hashes are ever stored or compared.

export const PRIMARY_DEVICE_ID = "primary";
// Set only by this Worker on requests it forwards to the Durable Object; any outside copy is dropped.
export const DEVICE_HEADER = "X-Finance-Device";
export const TOKEN_HASH_HEADER = "X-Finance-Token-Hash";

/// The calling device's id, or null when the bearer token belongs to no device.
export async function authenticatedDevice(request, env, inbox) {
  const token = (request.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const hash = await sha256Hex(token);
  const primaryHash = typeof env.DEVICE_TOKEN_SHA256 === "string" ? env.DEVICE_TOKEN_SHA256.toLowerCase() : "";
  if (sameHex(hash, primaryHash)) return PRIMARY_DEVICE_ID;
  const response = await inbox.fetch("https://inbox/auth", { headers: { [TOKEN_HASH_HEADER]: hash } });
  return response.ok ? (await response.json()).id : null;
}

/// The outside request, re-addressed to the Durable Object and carrying only the device id the
/// Worker itself established.
export function forwardedRequest(request, path, deviceId) {
  const headers = new Headers(request.headers);
  headers.delete(DEVICE_HEADER);
  headers.delete(TOKEN_HASH_HEADER);
  if (deviceId) headers.set(DEVICE_HEADER, deviceId);
  const body = request.method === "GET" || request.method === "HEAD" ? null : request.body;
  return new Request(`https://inbox${path}`, { method: request.method, headers, body, duplex: "half" });
}

export async function sha256Hex(text) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return [...digest].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

export function randomBase64url(byteCount) {
  const bytes = crypto.getRandomValues(new Uint8Array(byteCount));
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// Constant time for equal lengths, so a near-miss token hash takes as long as a wild one.
export function sameHex(presented, expected) {
  if (presented.length === 0 || presented.length !== expected.length) return false;
  let difference = 0;
  for (let index = 0; index < presented.length; index += 1) {
    difference |= presented.charCodeAt(index) ^ expected.charCodeAt(index);
  }
  return difference === 0;
}
