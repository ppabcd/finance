// Runs the Worker and its Durable Object in Node: "cloudflare:workers" is mapped to a stub, storage
// is an in-memory fake that enforces Cloudflare's per-value and per-call limits, and WebSockets are
// recorded instead of opened.

import { registerHooks } from "node:module";
import { sha256Hex } from "../../src/auth.js";

const DURABLE_OBJECT_STUB = "export class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }";
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier !== "cloudflare:workers") return nextResolve(specifier, context);
    return { url: `data:text/javascript,${encodeURIComponent(DURABLE_OBJECT_STUB)}`, shortCircuit: true };
  },
});
const { default: worker, ReceiptInbox } = await import("../../src/index.js");

const MAX_VALUE_BYTES = 128 * 1024;
const MAX_KEYS_PER_CALL = 128;

export class MemoryStorage {
  entries = new Map();
  alarm = null;

  async get(keys) {
    if (!Array.isArray(keys)) return structuredClone(this.entries.get(keys));
    if (keys.length > MAX_KEYS_PER_CALL) throw new Error("too many keys");
    return new Map(keys.filter((key) => this.entries.has(key)).map((key) => [key, structuredClone(this.entries.get(key))]));
  }

  async put(keyOrEntries, value) {
    const pairs = typeof keyOrEntries === "string" ? [[keyOrEntries, value]] : Object.entries(keyOrEntries);
    if (pairs.length > MAX_KEYS_PER_CALL) throw new Error("too many keys");
    for (const [, stored] of pairs) {
      if (JSON.stringify(stored).length > MAX_VALUE_BYTES) throw new Error("value over 128 KiB");
    }
    for (const [key, stored] of pairs) this.entries.set(key, structuredClone(stored));
  }

  async delete(keys) {
    if (!Array.isArray(keys)) return this.entries.delete(keys);
    if (keys.length > MAX_KEYS_PER_CALL) throw new Error("too many keys");
    return keys.filter((key) => this.entries.delete(key)).length;
  }

  async list({ prefix = "", start = "", limit = Infinity } = {}) {
    const keys = [...this.entries.keys()].filter((key) => key.startsWith(prefix) && key >= start).sort().slice(0, limit);
    return new Map(keys.map((key) => [key, structuredClone(this.entries.get(key))]));
  }

  async transaction(body) {
    const snapshot = new Map(this.entries);
    try {
      return await body(this);
    } catch (error) {
      this.entries = snapshot;
      throw error;
    }
  }

  async getAlarm() { return this.alarm; }
  async setAlarm(time) { this.alarm = time; }
}

export class FakeSocket {
  received = [];
  closed = null;

  send(message) {
    if (this.closed) throw new Error("socket closed");
    this.received.push(JSON.parse(message));
  }

  close(code, reason) {
    this.closed = { code, reason };
  }
}

class FakeContext {
  storage = new MemoryStorage();
  sockets = [];

  acceptWebSocket(socket, tags = []) { this.sockets.push({ socket, tags }); }
  getWebSockets(tag) {
    return this.sockets.filter((entry) => tag === undefined || entry.tags.includes(tag)).map((entry) => entry.socket);
  }
  getTags(socket) { return this.sockets.find((entry) => entry.socket === socket)?.tags ?? []; }
}

export const PRIMARY_TOKEN = "primary-token";

/// A fresh Worker + Durable Object pair, and `call` to send it outside requests.
export async function startRelay() {
  const ctx = new FakeContext();
  const env = { DEVICE_TOKEN_SHA256: await sha256Hex(PRIMARY_TOKEN), ALLOWED_SENDERS: "a@x.co", TRANSACTION_SENDERS: "b@y.co" };
  const inbox = new ReceiptInbox(ctx, env);
  env.INBOX = {
    idFromName: () => "inbox",
    get: () => ({ fetch: (input, init) => inbox.fetch(input instanceof Request ? input : new Request(input, init)) }),
  };
  const call = (method, path, options = {}) => worker.fetch(outsideRequest(method, path, options), env);
  return { ctx, env, inbox, call };
}

function outsideRequest(method, path, { token, body, headers = {} }) {
  const allHeaders = { ...headers };
  if (token) allHeaders.authorization = `Bearer ${token}`;
  const text = body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body);
  return new Request(`https://relay.example${path}`, { method, headers: allHeaders, body: text });
}

let tokenCounter = 0;

/// Pairs a new device through the outside API and returns its id and token.
export async function pairDevice(relay, { name = "Phone", platform = "ios" } = {}) {
  const { code } = await (await relay.call("POST", "/v1/pairings", { token: PRIMARY_TOKEN })).json();
  const token = `device-token-${(tokenCounter += 1)}`;
  const response = await relay.call("POST", "/v1/devices", {
    body: { pairingCode: code, name, platform, tokenSha256: await sha256Hex(token) },
  });
  if (response.status !== 201) throw new Error(`pairing failed: ${response.status}`);
  return { id: (await response.json()).id, token };
}
