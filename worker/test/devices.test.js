import { test } from "node:test";
import assert from "node:assert/strict";
import { sha256Hex } from "../src/auth.js";
import { FakeSocket, PRIMARY_TOKEN, pairDevice, startRelay } from "./support/relay.js";

async function registration(relay, code, token = "new-token") {
  return relay.call("POST", "/v1/devices", {
    body: { pairingCode: code, name: "Phone", platform: "ios", tokenSha256: await sha256Hex(token) },
  });
}

async function newCode(relay) {
  return (await (await relay.call("POST", "/v1/pairings", { token: PRIMARY_TOKEN })).json()).code;
}

test("the primary token is accepted and listed as the current device", async () => {
  const relay = await startRelay();
  const response = await relay.call("GET", "/v1/devices", { token: PRIMARY_TOKEN });
  assert.equal(response.status, 200);
  const [primary] = await response.json();
  assert.deepEqual({ ...primary, lastSeenAt: typeof primary.lastSeenAt },
    { id: "primary", name: "Mac", platform: "macos", addedAt: null, lastSeenAt: "number", current: true });
});

test("missing or unknown tokens are refused on every endpoint", async () => {
  const relay = await startRelay();
  for (const path of ["/v1/devices", "/v1/transactions", "/v1/sync", "/v1/senders", "/v1/nothing"]) {
    assert.equal((await relay.call("GET", path)).status, 401, path);
    assert.equal((await relay.call("GET", path, { token: "wrong" })).status, 401, path);
  }
});

test("a registered device can use every existing endpoint", async () => {
  const relay = await startRelay();
  const phone = await pairDevice(relay);
  assert.equal((await relay.call("GET", "/v1/transactions", { token: phone.token })).status, 200);
  assert.deepEqual(await (await relay.call("GET", "/v1/senders", { token: phone.token })).json(), ["a@x.co"]);
  const delivery = { id: crypto.randomUUID(), kind: "transaction", receivedAt: Date.now(), expiresAt: Date.now() + 60_000, envelope: {} };
  await relay.inbox.fetch(new Request("https://inbox/deliver", { method: "POST", body: JSON.stringify(delivery) }));
  assert.deepEqual((await (await relay.call("GET", "/v1/transactions", { token: phone.token })).json()).map((d) => d.id), [delivery.id]);
  assert.equal((await relay.call("DELETE", `/v1/transactions/${delivery.id}`, { token: phone.token })).status, 204);
  assert.deepEqual(await (await relay.call("GET", "/v1/transactions", { token: PRIMARY_TOKEN })).json(), []);
  const devices = await (await relay.call("GET", "/v1/devices", { token: phone.token })).json();
  assert.deepEqual(devices.map((device) => [device.id, device.current]), [["primary", false], [phone.id, true]]);
  assert.equal(devices[1].tokenSha256, undefined);
});

test("an outside X-Finance-Device header is ignored", async () => {
  const relay = await startRelay();
  const phone = await pairDevice(relay);
  const spoofed = { "X-Finance-Device": "primary" };
  assert.equal((await relay.call("GET", "/v1/devices", { token: "wrong", headers: spoofed })).status, 401);
  const devices = await (await relay.call("GET", "/v1/devices", { token: phone.token, headers: spoofed })).json();
  assert.equal(devices.find((device) => device.current).id, phone.id);
});

test("a pairing code works once", async () => {
  const relay = await startRelay();
  const code = await newCode(relay);
  assert.match(code, /^[A-Za-z0-9_-]{43}$/);
  assert.equal((await registration(relay, code, "first")).status, 201);
  assert.equal((await registration(relay, code, "second")).status, 403);
  assert.equal((await registration(relay, "made-up", "third")).status, 403);
});

test("a pairing code expires after 10 minutes", async (t) => {
  const relay = await startRelay();
  const created = Date.now();
  const response = await relay.call("POST", "/v1/pairings", { token: PRIMARY_TOKEN });
  assert.equal(response.status, 201);
  const { code, expiresAt } = await response.json();
  assert.ok(expiresAt >= created + 10 * 60 * 1000);
  t.mock.method(Date, "now", () => expiresAt + 1);
  assert.equal((await registration(relay, code)).status, 403);
});

test("at most 3 pairing codes are outstanding; a 4th drops the oldest", async (t) => {
  const relay = await startRelay();
  let now = 1_000_000;
  t.mock.method(Date, "now", () => (now += 1));
  const codes = [];
  for (let index = 0; index < 4; index += 1) codes.push(await newCode(relay));
  assert.equal((await relay.ctx.storage.list({ prefix: "pairing:" })).size, 3);
  assert.equal((await registration(relay, codes[0], "a")).status, 403);
  assert.equal((await registration(relay, codes[1], "b")).status, 201);
  assert.equal((await registration(relay, codes[3], "c")).status, 201);
});

test("registration refuses bad input", async () => {
  const relay = await startRelay();
  const code = await newCode(relay);
  const good = { pairingCode: code, name: "Phone", platform: "ios", tokenSha256: await sha256Hex("t") };
  const bad = [
    { ...good, name: "" }, { ...good, name: "x".repeat(65) }, { ...good, platform: "windows" },
    { ...good, tokenSha256: good.tokenSha256.toUpperCase() }, { ...good, tokenSha256: "abc" },
    { ...good, pairingCode: 42 }, { ...good, tokenSha256: relay.env.DEVICE_TOKEN_SHA256 },
  ];
  for (const body of bad) assert.equal((await relay.call("POST", "/v1/devices", { body })).status, 400, JSON.stringify(body));
  assert.equal((await relay.call("POST", "/v1/devices", { body: "not json" })).status, 400);
  assert.equal((await relay.call("POST", "/v1/devices", { body: good })).status, 201, "the code survived bad attempts");
});

test("an 11th device is refused and its code kept", async () => {
  const relay = await startRelay();
  for (let index = 0; index < 10; index += 1) await pairDevice(relay);
  const code = await newCode(relay);
  assert.equal((await registration(relay, code, "eleventh")).status, 409);
  assert.equal((await relay.ctx.storage.list({ prefix: "pairing:" })).size, 1);
});

test("removing a device revokes its token and closes its sockets", async () => {
  const relay = await startRelay();
  const phone = await pairDevice(relay);
  const [phoneSocket, macSocket] = [new FakeSocket(), new FakeSocket()];
  relay.ctx.acceptWebSocket(phoneSocket, [phone.id]);
  relay.ctx.acceptWebSocket(macSocket, ["primary"]);
  assert.equal((await relay.call("DELETE", `/v1/devices/${phone.id}`, { token: PRIMARY_TOKEN })).status, 204);
  assert.equal((await relay.call("GET", "/v1/transactions", { token: phone.token })).status, 401);
  assert.equal(phoneSocket.closed?.code, 1008);
  assert.equal(macSocket.closed, null);
  assert.equal((await relay.ctx.storage.list({ prefix: "devtoken:" })).size, 0);
  assert.equal((await relay.call("DELETE", `/v1/devices/${phone.id}`, { token: PRIMARY_TOKEN })).status, 404);
  assert.equal((await relay.call("DELETE", "/v1/devices/primary", { token: PRIMARY_TOKEN })).status, 400);
});

test("lastSeenAt moves at most once a minute", async (t) => {
  const relay = await startRelay();
  let now = 5_000_000;
  t.mock.method(Date, "now", () => now);
  const phone = await pairDevice(relay);
  const seenAt = async () => (await (await relay.call("GET", "/v1/devices", { token: phone.token })).json())[1].lastSeenAt;
  assert.equal(await seenAt(), 5_000_000);
  now += 30_000;
  assert.equal(await seenAt(), 5_000_000);
  now += 31_000;
  assert.equal(await seenAt(), now);
});
