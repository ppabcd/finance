import { test } from "node:test";
import assert from "node:assert/strict";
import { FakeSocket, PRIMARY_TOKEN, pairDevice, startRelay } from "./support/relay.js";

const recordId = (n) => n.toString(16).padStart(64, "0");
const value = (text) => Buffer.from(text).toString("base64");

async function push(relay, changes, token = PRIMARY_TOKEN) {
  const response = await relay.call("POST", "/v1/sync", { token, body: { changes } });
  return { status: response.status, body: response.status === 200 ? await response.json() : null };
}

async function pull(relay, query = "", token = PRIMARY_TOKEN) {
  return (await relay.call("GET", `/v1/sync${query}`, { token })).json();
}

test("an empty store pulls nothing", async () => {
  const relay = await startRelay();
  assert.deepEqual(await pull(relay), { records: [], latest: 0, more: false });
});

test("pull returns records after since, oldest first, limit and more", async () => {
  const relay = await startRelay();
  const changes = [1, 2, 3].map((n) => ({ id: recordId(n), base: 0, value: value(`r${n}`) }));
  const { body } = await push(relay, changes);
  assert.deepEqual(body, { applied: [1, 2, 3].map((n) => ({ id: recordId(n), seq: n })), conflicts: [] });
  assert.deepEqual((await pull(relay, "?since=1")).records.map((r) => r.seq), [2, 3]);
  const limited = await pull(relay, "?since=0&limit=2");
  assert.deepEqual([limited.records.map((r) => r.id), limited.latest, limited.more], [[recordId(1), recordId(2)], 3, true]);
  assert.equal((await pull(relay, "?since=2&limit=1")).more, false);
  assert.deepEqual((await pull(relay, "?since=3")).records, []);
  assert.equal((await pull(relay)).records[0].value, value("r1"));
});

test("a write on a stale base comes back as a conflict with the stored record", async () => {
  const relay = await startRelay();
  await push(relay, [{ id: recordId(1), base: 0, value: value("first") }]);
  const { body } = await push(relay, [
    { id: recordId(1), base: 0, value: value("stale") },
    { id: recordId(2), base: 5, value: value("never existed") },
    { id: recordId(3), base: 0, value: value("new") },
  ]);
  assert.deepEqual(body.applied, [{ id: recordId(3), seq: 2 }]);
  assert.deepEqual(body.conflicts, [
    { id: recordId(1), seq: 1, value: value("first") },
    { id: recordId(2), seq: 0, value: null },
  ]);
  assert.deepEqual((await push(relay, [{ id: recordId(1), base: 1, value: value("second") }])).body.applied, [{ id: recordId(1), seq: 3 }]);
});

test("a rewritten record appears once in the feed, at its new seq", async () => {
  const relay = await startRelay();
  await push(relay, [{ id: recordId(1), base: 0, value: value("a") }, { id: recordId(2), base: 0, value: value("b") }]);
  await push(relay, [{ id: recordId(1), base: 1, value: value("a2") }]);
  const { records, latest } = await pull(relay);
  assert.deepEqual(records, [{ id: recordId(2), seq: 2, value: value("b") }, { id: recordId(1), seq: 3, value: value("a2") }]);
  assert.equal(latest, 3);
  assert.equal((await relay.ctx.storage.list({ prefix: "sync:feed:" })).size, 2);
});

test("tombstones are kept and their chunks dropped", async () => {
  const relay = await startRelay();
  await push(relay, [{ id: recordId(1), base: 0, value: value("gone soon") }]);
  assert.deepEqual((await push(relay, [{ id: recordId(1), base: 1, value: null }])).body.applied, [{ id: recordId(1), seq: 2 }]);
  assert.deepEqual((await pull(relay)).records, [{ id: recordId(1), seq: 2, value: null }]);
  assert.equal((await relay.ctx.storage.list({ prefix: "sync:chunk:" })).size, 0);
  assert.deepEqual((await push(relay, [{ id: recordId(1), base: 2, value: value("back") }])).body.applied, [{ id: recordId(1), seq: 3 }]);
});

test("a ~300 KB value is chunked under 128 KiB and round-trips", async () => {
  const relay = await startRelay();
  const big = Buffer.alloc(225_000, 7).toString("base64");
  assert.ok(big.length >= 300_000);
  await push(relay, [{ id: recordId(1), base: 0, value: big }]);
  assert.equal((await pull(relay)).records[0].value, big);
  assert.equal((await relay.ctx.storage.list({ prefix: "sync:chunk:" })).size, 3);
  await push(relay, [{ id: recordId(1), base: 1, value: value("small") }]);
  assert.deepEqual([...(await relay.ctx.storage.list({ prefix: "sync:chunk:" })).keys()], [`sync:chunk:${recordId(1)}:0`]);
  assert.equal((await pull(relay)).records[0].value, value("small"));
});

test("a pull stops near 4 MiB with more, but always carries one record", async () => {
  const relay = await startRelay();
  const megabyte = "A".repeat(1_000_000);
  await push(relay, [1, 2, 3, 4, 5].map((n) => ({ id: recordId(n), base: 0, value: megabyte })));
  const first = await pull(relay);
  assert.deepEqual([first.records.length, first.more, first.latest], [4, true, 5]);
  const rest = await pull(relay, "?since=4");
  assert.deepEqual([rest.records.length, rest.more], [1, false]);
});

test("pushes and pulls outside the limits are refused", async () => {
  const relay = await startRelay();
  const tooBig = { id: recordId(1), base: 0, value: "A".repeat(1024 * 1024 + 4) };
  assert.equal((await push(relay, [tooBig])).status, 413);
  assert.equal((await push(relay, [])).status, 400);
  assert.equal((await push(relay, Array.from({ length: 101 }, (_, n) => ({ id: recordId(n), base: 0, value: "AA==" })))).status, 400);
  for (const change of [{ id: "ABC", base: 0, value: null }, { id: recordId(1), base: -1, value: null },
    { id: recordId(1), base: 0, value: "not base64!" }, { id: recordId(1), base: 1.5, value: null }]) {
    assert.equal((await push(relay, [change])).status, 400, JSON.stringify(change));
  }
  const nineMegabytes = JSON.stringify({ changes: Array.from({ length: 9 }, (_, n) => ({ id: recordId(n), base: 0, value: "A".repeat(1_000_000) })) });
  assert.equal((await relay.call("POST", "/v1/sync", { token: PRIMARY_TOKEN, body: nineMegabytes })).status, 413);
  for (const query of ["?since=-1", "?since=x", "?limit=0", "?limit=501"]) {
    assert.equal((await relay.call("GET", `/v1/sync${query}`, { token: PRIMARY_TOKEN })).status, 400, query);
  }
  assert.equal((await pull(relay)).latest, 0, "nothing was written");
});

test("applied changes are announced to every socket but the author's", async () => {
  const relay = await startRelay();
  const phone = await pairDevice(relay);
  const [mac, phoneA, phoneB] = [new FakeSocket(), new FakeSocket(), new FakeSocket()];
  relay.ctx.acceptWebSocket(mac, ["primary"]);
  relay.ctx.acceptWebSocket(phoneA, [phone.id]);
  relay.ctx.acceptWebSocket(phoneB, [phone.id]);
  await push(relay, [{ id: recordId(1), base: 0, value: value("x") }]);
  assert.deepEqual([mac.received, phoneA.received, phoneB.received], [[], [{ kind: "sync", latest: 1 }], [{ kind: "sync", latest: 1 }]]);
  await push(relay, [{ id: recordId(1), base: 0, value: value("conflict only") }], phone.token);
  assert.equal(mac.received.length, 0, "nothing applied, nothing announced");
  phoneB.close(1000, "gone");
  await push(relay, [{ id: recordId(2), base: 0, value: value("y") }], phone.token);
  assert.deepEqual([mac.received, phoneA.received.length], [[{ kind: "sync", latest: 2 }], 1]);
});
