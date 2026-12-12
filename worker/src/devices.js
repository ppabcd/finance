// The owner's other devices, kept in the Durable Object. A device joins with a one-time pairing code
// that an already-paired device created and showed in a QR code; it brings the SHA-256 of a token it
// made itself, so the relay never sees the token. Removing a device drops its token at once.

import { PRIMARY_DEVICE_ID, randomBase64url, sha256Hex } from "./auth.js";
import { RequestError } from "./requests.js";

const PAIRING_LIFETIME_MS = 10 * 60 * 1000;
const MAX_PAIRINGS = 3;
// Besides the primary Mac.
export const MAX_DEVICES = 10;
const SEEN_INTERVAL_MS = 60 * 1000;
const MAX_NAME_LENGTH = 64;
const MAX_CODE_LENGTH = 128;
const PLATFORMS = new Set(["ios", "android", "macos"]);
const TOKEN_HASH = /^[0-9a-f]{64}$/;
const DEVICE_ID = /^[0-9a-f-]{36}$/;
const PRIMARY_SEEN_KEY = "seen:primary";
const deviceKey = (id) => `device:${id}`;
const tokenKey = (hash) => `devtoken:${hash}`;
const pairingKey = (hash) => `pairing:${hash}`;

/// A new pairing code. Only its hash is stored; the oldest outstanding codes make room for it.
export async function createPairing(storage, createdBy) {
  const now = Date.now();
  const outstanding = [...(await storage.list({ prefix: "pairing:" }))];
  const live = outstanding.filter(([, pairing]) => pairing.expiresAt > now)
    .sort(([, a], [, b]) => a.expiresAt - b.expiresAt);
  const expired = outstanding.filter(([, pairing]) => pairing.expiresAt <= now);
  const dropped = [...expired, ...live.slice(0, Math.max(0, live.length - (MAX_PAIRINGS - 1)))];
  if (dropped.length > 0) await storage.delete(dropped.map(([key]) => key));
  const code = randomBase64url(32);
  const expiresAt = now + PAIRING_LIFETIME_MS;
  await storage.put(pairingKey(await sha256Hex(code)), { expiresAt, createdBy });
  return { code, expiresAt };
}

/// Registers a device for a valid pairing code, consuming the code. Returns the new device id.
export async function registerDevice(storage, body, primaryTokenHash) {
  const registration = validRegistration(body);
  const codeKey = pairingKey(await sha256Hex(registration.pairingCode));
  return storage.transaction(async (txn) => {
    const pairing = await txn.get(codeKey);
    if (!pairing || pairing.expiresAt <= Date.now()) throw new RequestError(403, "Pairing code not accepted");
    if ((await txn.list({ prefix: "device:" })).size >= MAX_DEVICES) throw new RequestError(409, "Too many devices");
    const { tokenSha256 } = registration;
    if (tokenSha256 === primaryTokenHash || (await txn.get(tokenKey(tokenSha256)))) {
      throw new RequestError(400, "Token already registered");
    }
    const id = crypto.randomUUID();
    const now = Date.now();
    const device = { id, name: registration.name, platform: registration.platform, tokenSha256, addedAt: now, lastSeenAt: now };
    await txn.put({ [deviceKey(id)]: device, [tokenKey(tokenSha256)]: id });
    await txn.delete(codeKey);
    return id;
  });
}

function validRegistration(body) {
  const { pairingCode, name, platform, tokenSha256 } = body ?? {};
  const nameLength = typeof name === "string" ? [...name.trim()].length : 0;
  const isValid = typeof pairingCode === "string" && pairingCode.length > 0 && pairingCode.length <= MAX_CODE_LENGTH
    && nameLength >= 1 && nameLength <= MAX_NAME_LENGTH
    && PLATFORMS.has(platform)
    && typeof tokenSha256 === "string" && TOKEN_HASH.test(tokenSha256);
  if (!isValid) throw new RequestError(400, "Bad device registration");
  return { pairingCode, name: name.trim(), platform, tokenSha256 };
}

/// The id of the registered device whose token hashes to `hash`, or null.
export async function deviceForTokenHash(storage, hash) {
  if (!TOKEN_HASH.test(hash ?? "")) return null;
  const id = await storage.get(tokenKey(hash));
  if (!id || !(await storage.get(deviceKey(id)))) return null;
  return id;
}

export async function listDevices(storage, currentId) {
  const primary = {
    id: PRIMARY_DEVICE_ID, name: "Mac", platform: "macos", addedAt: null,
    lastSeenAt: (await storage.get(PRIMARY_SEEN_KEY)) ?? null,
  };
  const registered = [...(await storage.list({ prefix: "device:" })).values()].sort((a, b) => a.addedAt - b.addedAt);
  return [primary, ...registered].map(({ id, name, platform, addedAt, lastSeenAt }) => (
    { id, name, platform, addedAt, lastSeenAt, current: id === currentId }
  ));
}

export async function removeDevice(storage, id) {
  if (id === PRIMARY_DEVICE_ID) throw new RequestError(400, "The primary device can't be removed");
  const device = DEVICE_ID.test(id ?? "") ? await storage.get(deviceKey(id)) : undefined;
  if (!device) throw new RequestError(404, "Unknown device");
  await storage.delete([deviceKey(id), tokenKey(device.tokenSha256)]);
}

/// Records that a device was just heard from, writing at most once a minute per device.
export async function noteDeviceSeen(storage, deviceId, recentlySeen) {
  const now = Date.now();
  if (now - (recentlySeen.get(deviceId) ?? 0) < SEEN_INTERVAL_MS) return;
  recentlySeen.set(deviceId, now);
  if (deviceId === PRIMARY_DEVICE_ID) {
    await storage.put(PRIMARY_SEEN_KEY, now);
    return;
  }
  const device = await storage.get(deviceKey(deviceId));
  if (device && now - (device.lastSeenAt ?? 0) >= SEEN_INTERVAL_MS) await storage.put(deviceKey(deviceId), { ...device, lastSeenAt: now });
}
