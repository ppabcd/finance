// The sync record store: opaque records the owner's devices keep in step through. The relay only
// holds ciphertext under ids it can't read. A global seq orders every write, so a device pulls what
// changed since the seq it last saw, and a write only lands on the version its author had seen.
// Durable Object storage caps a value at 128 KiB, so record values are kept in chunks.

import { RequestError } from "./requests.js";

export const MAX_SYNC_BODY_BYTES = 8 * 1024 * 1024;
export const MAX_VALUE_LENGTH = 1024 * 1024;
const MAX_CHANGES = 100;
const MAX_RESPONSE_LENGTH = 4 * 1024 * 1024;
const CHUNK_LENGTH = 100_000;
const DEFAULT_LIMIT = 200;
const MAX_LIMIT = 500;
const LATEST_KEY = "sync:latest";
const RECORD_ID = /^[0-9a-f]{64}$/;
const BASE64 = /^[A-Za-z0-9+/]+={0,2}$/;
const recordKey = (id) => `sync:rec:${id}`;
const chunkKey = (id, index) => `sync:chunk:${id}:${index}`;
const feedKey = (seq) => `sync:feed:${String(seq).padStart(16, "0")}`;

/// `since` and `limit` from a pull's query string.
export function pullWindow(searchParams) {
  const since = wholeNumber(searchParams.get("since") ?? "0");
  const limit = wholeNumber(searchParams.get("limit") ?? String(DEFAULT_LIMIT));
  if (since === null || limit === null || limit < 1 || limit > MAX_LIMIT) throw new RequestError(400, "Bad since or limit");
  return { since, limit };
}

function wholeNumber(text) {
  const number = /^\d{1,16}$/.test(text) ? Number(text) : NaN;
  return Number.isSafeInteger(number) ? number : null;
}

/// Records written after `since`, oldest first, stopping early to keep the response near 4 MiB.
export async function pullRecords(storage, { since, limit }) {
  const feed = await storage.list({ prefix: "sync:feed:", start: feedKey(since + 1), limit: limit + 1 });
  const ids = [...feed.values()];
  const records = [];
  let length = 64;
  let more = ids.length > limit;
  for (const id of ids.slice(0, limit)) {
    const record = await storedRecord(storage, id);
    const recordLength = JSON.stringify(record).length + 1;
    if (records.length > 0 && length + recordLength > MAX_RESPONSE_LENGTH) {
      more = true;
      break;
    }
    records.push(record);
    length += recordLength;
  }
  return { records, latest: (await storage.get(LATEST_KEY)) ?? 0, more };
}

async function storedRecord(storage, id) {
  const meta = await storage.get(recordKey(id));
  if (!meta) return { id, seq: 0, value: null };
  if (meta.isTombstone) return { id, seq: meta.seq, value: null };
  const keys = Array.from({ length: meta.chunks }, (_, index) => chunkKey(id, index));
  const chunks = await storage.get(keys);
  return { id, seq: meta.seq, value: keys.map((key) => chunks.get(key)).join("") };
}

/// The changes of a push, checked before anything is written.
export function validChanges(body) {
  const changes = body?.changes;
  if (!Array.isArray(changes) || changes.length === 0 || changes.length > MAX_CHANGES) {
    throw new RequestError(400, `Expected 1–${MAX_CHANGES} changes`);
  }
  return changes.map(validChange);
}

function validChange(change) {
  const { id, base, value } = change ?? {};
  if (typeof value === "string" && value.length > MAX_VALUE_LENGTH) throw new RequestError(413, "Value too large");
  const isValid = typeof id === "string" && RECORD_ID.test(id)
    && Number.isSafeInteger(base) && base >= 0
    && (value === null || (typeof value === "string" && BASE64.test(value)));
  if (!isValid) throw new RequestError(400, "Bad change");
  return { id, base, value };
}

/// Applies each change whose base is the record's current seq; the rest come back as conflicts
/// with the stored record. All of it lands at once or not at all.
export async function applyChanges(storage, changes) {
  return storage.transaction(async (txn) => {
    let latest = (await txn.get(LATEST_KEY)) ?? 0;
    const applied = [];
    const conflicts = [];
    for (const change of changes) {
      const previous = await txn.get(recordKey(change.id));
      if ((previous?.seq ?? 0) !== change.base) {
        conflicts.push(await storedRecord(txn, change.id));
        continue;
      }
      latest += 1;
      await writeRecord(txn, { ...change, seq: latest }, previous);
      applied.push({ id: change.id, seq: latest });
    }
    if (applied.length > 0) await txn.put(LATEST_KEY, latest);
    return { applied, conflicts, latest };
  });
}

// Tombstones keep their record and feed entry, so devices that were away still learn of the delete.
async function writeRecord(txn, { id, seq, value }, previous) {
  const chunks = value === null ? [] : splitIntoChunks(value);
  const entries = { [recordKey(id)]: { seq, chunks: chunks.length, isTombstone: value === null }, [feedKey(seq)]: id };
  chunks.forEach((chunk, index) => { entries[chunkKey(id, index)] = chunk; });
  const stale = previous ? [feedKey(previous.seq)] : [];
  for (let index = chunks.length; index < (previous?.chunks ?? 0); index += 1) stale.push(chunkKey(id, index));
  if (stale.length > 0) await txn.delete(stale);
  await txn.put(entries);
}

function splitIntoChunks(value) {
  const chunks = [];
  for (let start = 0; start < value.length; start += CHUNK_LENGTH) chunks.push(value.slice(start, start + CHUNK_LENGTH));
  return chunks.length > 0 ? chunks : [""];
}
