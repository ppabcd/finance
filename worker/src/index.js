// Finance relay, deployed into the owner's own Cloudflare account by the app.
//   email(): a bank receipt forwarded from one of the owner's Gmail accounts. It must come from a
//            listed forwarding account, and the bank itself from the transaction sender list
//            (transactions.js). It is reduced to its text, sealed for the Mac and kept ≤7 days or
//            until the Mac acknowledges it. Gmail's forwarding confirmation is the one other mail
//            let through: sealed whole, kept ≤10 minutes, so the app can show its code during setup.
//   fetch(): for any paired device (auth.js): the WebSocket (/v1/stream), the catch-up list
//            (/v1/transactions), acknowledging a stored receipt (DELETE /v1/transactions/<id>), the
//            two sender lists (/v1/senders and /v1/transaction-senders, GET or PUT), pairing and
//            device management (/v1/pairings, /v1/devices; devices.js) and the sync record store
//            (/v1/sync; sync.js). Registering a device (POST /v1/devices) needs a pairing code instead.
// Mail is never stored or logged in readable form; only the sealed copy is.

import { DurableObject } from "cloudflare:workers";
import { DEVICE_HEADER, TOKEN_HASH_HEADER, authenticatedDevice, forwardedRequest } from "./auth.js";
import {
  createPairing, deviceForTokenHash, listDevices, noteDeviceSeen, registerDevice, removeDevice,
} from "./devices.js";
import { RequestError, readJsonBody } from "./requests.js";
import { MAX_SYNC_BODY_BYTES, applyChanges, pullRecords, pullWindow, validChanges } from "./sync.js";
import { bytesToLatin1, topmostAuthenticationResults } from "./mail.js";
import { isGmailForwardingConfirmation, senderRejection, seededSenderList, validSenderList } from "./senders.js";
import { sealForRecipient } from "./seal.js";
import { TRANSACTION_LIFETIME_MS, bankSenderCheck, transactionPayload } from "./transactions.js";

// Only this much of an email is sealed for the Mac. Some bank receipts reach ~90 KB with the
// details past 60 KB, so the cap leaves them room.
const MAX_RAW_BYTES = 256 * 1024;
const CONFIRMATION_LIFETIME_MS = 10 * 60 * 1000;
// Pending deliveries kept at once; beyond this the oldest go, so a flood can't pile up on the Mac.
const KINDS = {
  confirmation: { prefix: "confirm:", limit: 5 },
  transaction: { prefix: "txn:", limit: 500 },
};
const SENDER_LISTS = {
  senders: { binding: "ALLOWED_SENDERS", storageKey: "allowedSenders", seedKey: "seededFrom" },
  "transaction-senders": { binding: "TRANSACTION_SENDERS", storageKey: "transactionSenders", seedKey: "transactionSeededFrom" },
};
const DELIVERY_ID = /^[0-9a-f-]{36}$/;
const MAX_REGISTRATION_BYTES = 4096;
// Outside paths under /v1 the Worker passes on to the Durable Object, without the /v1.
const RELAYED_PATH = /^\/v1\/(stream|transactions(\/.*)?|senders|transaction-senders|pairings|devices(\/[^/]+)?|sync)$/;

export default {
  async email(message, env) {
    const allowedSenders = await (await inbox(env).fetch("https://inbox/senders")).json();
    const { raw, truncated } = await readRaw(message.raw);
    const senders = {
      envelopeFrom: message.from,
      headerFrom: message.headers.get("from") ?? "",
      authenticationResults: topmostAuthenticationResults(raw),
    };
    const rejection = senderRejection(senders, allowedSenders);
    if (rejection) {
      // Seen only in the owner's own Worker logs; the result header holds addresses and IPs, no mail content.
      if (rejection.includes("authentication")) console.log(rejection, senders.authenticationResults);
      message.setReject(rejection);
      return;
    }
    const receivedAt = Date.now();
    // Only the Worker sees the envelope sender, so it alone vouches for Gmail's forwarding confirmation.
    if (isGmailForwardingConfirmation(senders)) {
      await deliverConfirmation(raw, env, receivedAt);
      return;
    }
    await deliverTransaction(message, env, { raw, truncated, receivedAt });
  },

  async fetch(request, env) {
    const { pathname, search } = new URL(request.url);
    // The pairing code in the body is the credential here; the Durable Object checks it.
    if (pathname === "/v1/devices" && request.method === "POST") {
      return inbox(env).fetch(forwardedRequest(request, "/devices", null));
    }
    const deviceId = await authenticatedDevice(request, env, inbox(env));
    if (!deviceId) return new Response("Unauthorized", { status: 401 });
    if (!RELAYED_PATH.test(pathname)) return new Response("Not found", { status: 404 });
    return inbox(env).fetch(forwardedRequest(request, `${pathname.slice(3)}${search}`, deviceId));
  },
};

// One inbox per deployment: each owner runs their own Worker.
export class ReceiptInbox extends DurableObject {
  recentlySeen = new Map();

  async fetch(request) {
    const deviceId = request.headers.get(DEVICE_HEADER);
    try {
      if (deviceId) await noteDeviceSeen(this.ctx.storage, deviceId, this.recentlySeen);
      return await this.respond(request, deviceId);
    } catch (error) {
      if (error instanceof RequestError) return new Response(error.message, { status: error.status });
      throw error;
    }
  }

  async respond(request, deviceId) {
    const { pathname } = new URL(request.url);
    const name = pathname.slice(1);
    if (pathname === "/auth") return this.resolveDevice(request.headers.get(TOKEN_HASH_HEADER));
    if (pathname === "/devices" && request.method === "POST") return this.register(request);
    if (pathname === "/deliver") return this.deliver(await request.json());
    if (SENDER_LISTS[name] && request.method === "GET") return Response.json(await this.senderList(name));
    if (!deviceId) return new Response("Forbidden", { status: 403 });
    if (pathname === "/stream") return this.openStream(deviceId);
    if (pathname === "/transactions" && request.method === "GET") return Response.json(await this.pending("transaction"));
    if (pathname.startsWith("/transactions/") && request.method === "DELETE") return this.acknowledge(name.split("/")[1]);
    if (SENDER_LISTS[name] && request.method === "PUT") return this.replaceSenders(name, await request.json());
    return this.respondToDeviceOrSync(request, deviceId);
  }

  async respondToDeviceOrSync(request, deviceId) {
    const { pathname, searchParams } = new URL(request.url);
    const route = `${request.method} ${pathname.replace(/^\/devices\/.+$/, "/devices/<id>")}`;
    if (route === "POST /pairings") return Response.json(await createPairing(this.ctx.storage, deviceId), { status: 201 });
    if (route === "GET /devices") return Response.json(await listDevices(this.ctx.storage, deviceId));
    if (route === "DELETE /devices/<id>") return this.unregister(pathname.split("/")[2]);
    if (route === "GET /sync") return Response.json(await pullRecords(this.ctx.storage, pullWindow(searchParams)));
    if (route === "POST /sync") return this.pushRecords(request, deviceId);
    return new Response("Not found", { status: 404 });
  }

  async resolveDevice(tokenHash) {
    const id = await deviceForTokenHash(this.ctx.storage, tokenHash);
    return id ? Response.json({ id }) : new Response("Unauthorized", { status: 401 });
  }

  async register(request) {
    const body = await readJsonBody(request, MAX_REGISTRATION_BYTES, 400);
    const primaryHash = (this.env.DEVICE_TOKEN_SHA256 ?? "").toLowerCase();
    return Response.json({ id: await registerDevice(this.ctx.storage, body, primaryHash) }, { status: 201 });
  }

  async unregister(id) {
    await removeDevice(this.ctx.storage, id);
    this.recentlySeen.delete(id);
    for (const socket of this.ctx.getWebSockets(id)) closeQuietly(socket, 1008, "Device removed");
    return new Response(null, { status: 204 });
  }

  async pushRecords(request, deviceId) {
    const changes = validChanges(await readJsonBody(request, MAX_SYNC_BODY_BYTES));
    const { applied, conflicts, latest } = await applyChanges(this.ctx.storage, changes);
    if (applied.length > 0) this.announceSync(latest, deviceId);
    return Response.json({ applied, conflicts });
  }

  // The author already has its own changes; every other open device pulls.
  announceSync(latest, authorId) {
    const message = JSON.stringify({ kind: "sync", latest });
    for (const socket of this.ctx.getWebSockets()) {
      if (!this.ctx.getTags(socket).includes(authorId)) sendQuietly(socket, message);
    }
  }

  // A new deploy carries the list the owner just entered: it replaces whatever an older deploy
  // stored. Edits made through PUT then last until the next deploy.
  async senderList(name) {
    const { binding, storageKey, seedKey } = SENDER_LISTS[name];
    const seed = seededSenderList(this.env[binding]);
    const seedText = seed.join(",");
    if ((await this.ctx.storage.get(seedKey)) !== seedText) {
      await this.ctx.storage.put({ [storageKey]: seed, [seedKey]: seedText });
      return seed;
    }
    return (await this.ctx.storage.get(storageKey)) ?? seed;
  }

  async replaceSenders(name, value) {
    const senders = validSenderList(value);
    if (!senders) return new Response("Expected 1–20 email addresses", { status: 400 });
    await this.ctx.storage.put(SENDER_LISTS[name].storageKey, senders);
    return Response.json(senders);
  }

  // The Mac has stored the receipt itself, so the sealed copy can go before its 7 days are up.
  async acknowledge(id) {
    if (!DELIVERY_ID.test(id ?? "")) return new Response("Bad id", { status: 400 });
    await this.ctx.storage.delete(`${KINDS.transaction.prefix}${id}`);
    return new Response(null, { status: 204 });
  }

  async openStream(deviceId) {
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, [deviceId]);
    const pending = [...(await this.pending("confirmation")), ...(await this.pending("transaction"))];
    for (const delivery of pending) server.send(JSON.stringify(delivery));
    return new Response(null, { status: 101, webSocket: client });
  }

  async deliver(delivery) {
    const kind = KINDS[delivery.kind];
    if (!kind) return new Response("Unknown kind", { status: 400 });
    await this.ctx.storage.put(`${kind.prefix}${delivery.id}`, delivery);
    await this.dropOldestBeyondLimit(kind);
    const alarm = await this.ctx.storage.getAlarm();
    if (alarm === null || delivery.expiresAt < alarm) await this.ctx.storage.setAlarm(delivery.expiresAt);
    for (const socket of this.ctx.getWebSockets()) sendQuietly(socket, JSON.stringify(delivery));
    return new Response(null, { status: 204 });
  }

  async dropOldestBeyondLimit({ prefix, limit }) {
    const stored = [...(await this.ctx.storage.list({ prefix }))];
    if (stored.length <= limit) return;
    const oldestFirst = stored.sort(([, a], [, b]) => a.receivedAt - b.receivedAt);
    await this.ctx.storage.delete(oldestFirst.slice(0, stored.length - limit).map(([key]) => key));
  }

  async pending(kindName) {
    const stored = await this.ctx.storage.list({ prefix: KINDS[kindName].prefix });
    return [...stored.values()].filter((delivery) => delivery.expiresAt > Date.now());
  }

  async alarm() {
    const now = Date.now();
    const stored = [];
    for (const { prefix } of Object.values(KINDS)) stored.push(...(await this.ctx.storage.list({ prefix })));
    await this.ctx.storage.delete(stored.filter(([, delivery]) => delivery.expiresAt <= now).map(([key]) => key));
    const remaining = stored.map(([, delivery]) => delivery.expiresAt).filter((expiresAt) => expiresAt > now);
    if (remaining.length > 0) await this.ctx.storage.setAlarm(Math.min(...remaining));
  }

  webSocketMessage() {} // devices only listen

  webSocketClose(socket) {
    socket.close(1000, "closing");
  }
}

// Gmail mails a code and a link to a new forwarding address; the Mac reads them out of the sealed mail.
async function deliverConfirmation(raw, env, receivedAt) {
  const envelope = await sealForRecipient({ raw, receivedAt }, env.RECIPIENT_PUBLIC_KEY, "confirmation");
  const delivery = {
    id: crypto.randomUUID(), kind: "confirmation", receivedAt, expiresAt: receivedAt + CONFIRMATION_LIFETIME_MS, envelope,
  };
  await inbox(env).fetch("https://inbox/deliver", { method: "POST", body: JSON.stringify(delivery) });
}

async function deliverTransaction(message, env, { raw, truncated, receivedAt }) {
  const transactionSenders = await (await inbox(env).fetch("https://inbox/transaction-senders")).json();
  const check = bankSenderCheck(message.headers.get("from") ?? "", raw, transactionSenders);
  if (check.rejection) {
    message.setReject(check.rejection);
    return;
  }
  const payload = { ...transactionPayload(raw, { ...check, rawTruncated: truncated }), receivedAt };
  const envelope = await sealForRecipient(payload, env.RECIPIENT_PUBLIC_KEY, "receipt");
  const delivery = {
    id: crypto.randomUUID(), kind: "transaction", receivedAt, expiresAt: receivedAt + TRANSACTION_LIFETIME_MS, envelope,
  };
  await inbox(env).fetch("https://inbox/deliver", { method: "POST", body: JSON.stringify(delivery) });
}

function inbox(env) {
  return env.INBOX.get(env.INBOX.idFromName("inbox"));
}

// A socket that is closing must not keep the others from hearing the news.
function sendQuietly(socket, message) {
  try {
    socket.send(message);
  } catch {
    // Its device catches up from /v1/transactions or /v1/sync when it reconnects.
  }
}

function closeQuietly(socket, code, reason) {
  try {
    socket.close(code, reason);
  } catch {
    // Already closed.
  }
}

async function readRaw(stream) {
  const reader = stream.getReader();
  const chunks = [];
  let size = 0;
  while (size < MAX_RAW_BYTES) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    size += value.length;
  }
  await reader.cancel();
  const bytes = new Uint8Array(size);
  chunks.reduce((offset, chunk) => (bytes.set(chunk, offset), offset + chunk.length), 0);
  return { raw: bytesToLatin1(bytes.subarray(0, MAX_RAW_BYTES)), truncated: size > MAX_RAW_BYTES };
}
