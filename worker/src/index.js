// Finance relay, deployed into the owner's own Cloudflare account by the app.
//   email(): a bank receipt forwarded from one of the owner's Gmail accounts. It must come from a
//            listed forwarding account, and the bank itself from the transaction sender list
//            (transactions.js). It is reduced to its text, sealed for the Mac and kept ≤7 days or
//            until the Mac acknowledges it. Gmail's forwarding confirmation is the one other mail
//            let through: sealed whole, kept ≤10 minutes, so the app can show its code during setup.
//   fetch(): the Mac's authenticated WebSocket (/v1/stream), the catch-up list (/v1/transactions),
//            acknowledging a stored receipt (DELETE /v1/transactions/<id>) and the two sender
//            lists (/v1/senders and /v1/transaction-senders, GET or PUT).
// Mail is never stored or logged in readable form; only the sealed copy is.

import { DurableObject } from "cloudflare:workers";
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
    if (!(await isAuthorized(request, env))) return new Response("Unauthorized", { status: 401 });
    const { pathname } = new URL(request.url);
    if (pathname === "/v1/stream") return inbox(env).fetch(new Request("https://inbox/stream", request));
    if (pathname.startsWith("/v1/transactions")) return inbox(env).fetch(new Request(`https://inbox${pathname.slice(3)}`, request));
    if (pathname === "/v1/senders" || pathname === "/v1/transaction-senders") {
      return inbox(env).fetch(new Request(`https://inbox${pathname.slice(3)}`, request));
    }
    return new Response("Not found", { status: 404 });
  },
};

// One inbox per deployment: each owner runs their own Worker.
export class ReceiptInbox extends DurableObject {
  async fetch(request) {
    const { pathname } = new URL(request.url);
    const name = pathname.slice(1);
    if (pathname === "/stream") return this.openStream();
    if (pathname === "/transactions" && request.method === "GET") return Response.json(await this.pending("transaction"));
    if (pathname.startsWith("/transactions/") && request.method === "DELETE") return this.acknowledge(name.split("/")[1]);
    if (pathname === "/deliver") return this.deliver(await request.json());
    if (SENDER_LISTS[name] && request.method === "PUT") return this.replaceSenders(name, await request.json());
    if (SENDER_LISTS[name] && request.method === "GET") return Response.json(await this.senderList(name));
    return new Response("Not found", { status: 404 });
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

  async openStream() {
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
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
    for (const socket of this.ctx.getWebSockets()) socket.send(JSON.stringify(delivery));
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

  webSocketMessage() {} // the Mac only listens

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

async function isAuthorized(request, env) {
  const token = (request.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token || typeof env.DEVICE_TOKEN_SHA256 !== "string") return false;
  const presented = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token)));
  const expected = Uint8Array.from(env.DEVICE_TOKEN_SHA256.match(/../g) ?? [], (hex) => parseInt(hex, 16));
  return presented.length === expected.length && crypto.subtle.timingSafeEqual(presented, expected);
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
