// Just enough MIME to find an email's readable body for the transaction route: headers, nested
// multipart, quoted-printable/base64 and a few charsets. Anything else throws, and the caller then
// seals the raw email instead. The raw email is latin1 text: one character per byte.

const MAX_DEPTH = 5;
const MAX_PARTS = 50;
const MAX_HEADER_VALUE = 998;
// The C1 range of windows-1252; every other byte maps to the same code point as latin1.
const WINDOWS_1252_C1 = "€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ";

export class UnreadableMail extends Error {}

export function splitEntity(entity) {
  const match = /\r?\n\r?\n/.exec(entity);
  const head = match ? entity.slice(0, match.index) : entity;
  const body = match ? entity.slice(match.index + match[0].length) : "";
  return { headers: parseHeaders(head), body };
}

// Unfolded header values by lowercased name; the first occurrence wins.
export function parseHeaders(head) {
  const headers = new Map();
  for (const line of head.replace(/\r?\n[ \t]+/g, " ").split(/\r?\n/)) {
    const colon = line.indexOf(":");
    if (colon <= 0) continue;
    const name = line.slice(0, colon).trim().toLowerCase();
    if (!headers.has(name)) headers.set(name, line.slice(colon + 1).trim().slice(0, MAX_HEADER_VALUE));
  }
  return headers;
}

/// The leaf parts of an email in order, each as { type, charset, text } with text decoded.
export function readableParts(raw) {
  const parts = [];
  collect(splitEntity(raw), 0, parts);
  return parts;
}

function collect(entity, depth, parts) {
  if (depth > MAX_DEPTH || parts.length >= MAX_PARTS) throw new UnreadableMail("too deeply nested");
  const contentType = entity.headers.get("content-type") ?? "text/plain";
  const type = contentType.split(";")[0].trim().toLowerCase();
  if (type.startsWith("multipart/")) {
    for (const child of multipartChildren(entity.body, parameter(contentType, "boundary"))) {
      collect(splitEntity(child), depth + 1, parts);
    }
    return;
  }
  if (!type.startsWith("text/")) return;
  const charset = (parameter(contentType, "charset") || "us-ascii").toLowerCase();
  const encoding = (entity.headers.get("content-transfer-encoding") ?? "7bit").toLowerCase();
  parts.push({ type, charset, text: decodeText(transferDecoded(entity.body, encoding), charset) });
}

function multipartChildren(body, boundary) {
  if (!boundary) throw new UnreadableMail("multipart without a boundary");
  const delimiter = `--${boundary}`;
  const children = [];
  let start = body.indexOf(delimiter);
  while (start !== -1 && !body.startsWith(`${delimiter}--`, start)) {
    const contentStart = body.indexOf("\n", start) + 1;
    if (contentStart === 0) break;
    const next = body.indexOf(`\n${delimiter}`, contentStart);
    const contentEnd = next === -1 ? body.length : next;
    children.push(body.slice(contentStart, contentEnd).replace(/\r$/, ""));
    start = next === -1 ? -1 : next + 1;
  }
  return children;
}

export function parameter(headerValue, name) {
  const match = new RegExp(`(?:^|;)\\s*${name}\\s*=\\s*(?:"([^"]*)"|([^;\\s]*))`, "i").exec(headerValue);
  return match ? (match[1] ?? match[2]) : "";
}

function transferDecoded(body, encoding) {
  if (encoding === "quoted-printable") return quotedPrintableBytes(body);
  if (encoding === "base64") return base64Bytes(body);
  if (["7bit", "8bit", "binary"].includes(encoding)) return latin1Bytes(body);
  throw new UnreadableMail(`transfer encoding ${encoding}`);
}

export function quotedPrintableBytes(text) {
  const joined = text.replace(/=\r?\n/g, "");
  const bytes = new Uint8Array(joined.length);
  let length = 0;
  for (let index = 0; index < joined.length; index += 1) {
    const hex = joined[index] === "=" ? joined.slice(index + 1, index + 3) : "";
    if (/^[0-9A-Fa-f]{2}$/.test(hex)) {
      bytes[length++] = parseInt(hex, 16);
      index += 2;
    } else {
      bytes[length++] = joined.charCodeAt(index) & 0xff;
    }
  }
  return bytes.subarray(0, length);
}

function base64Bytes(text) {
  try {
    return latin1Bytes(atob(text.replace(/[^A-Za-z0-9+/=]/g, "")));
  } catch {
    throw new UnreadableMail("bad base64");
  }
}

function latin1Bytes(text) {
  return Uint8Array.from(text, (character) => character.charCodeAt(0) & 0xff);
}

/// Only charsets decoded the same way in Node and in Workers; others make the mail unreadable here.
export function decodeText(bytes, charset) {
  if (["utf-8", "utf8", "us-ascii", "ascii"].includes(charset)) return new TextDecoder("utf-8").decode(bytes);
  if (["iso-8859-1", "latin1", "l1"].includes(charset)) return singleByteText(bytes, (byte) => String.fromCharCode(byte));
  if (["windows-1252", "cp1252"].includes(charset)) {
    return singleByteText(bytes, (byte) => (byte >= 0x80 && byte < 0xa0 ? WINDOWS_1252_C1[byte - 0x80] : String.fromCharCode(byte)));
  }
  throw new UnreadableMail(`charset ${charset}`);
}

function singleByteText(bytes, character) {
  let text = "";
  for (const byte of bytes) text += character(byte);
  return text;
}

// RFC 2047 encoded words (=?charset?B|Q?text?=); the space between two of them is dropped.
export function decodeHeader(value) {
  return value
    .replace(/(\?=)\s+(?==\?)/g, "$1")
    .replace(/=\?([^?\s]+)\?([BbQq])\?([^?\s]*)\?=/g, (word, charset, kind, text) => {
      try {
        const bytes = kind.toUpperCase() === "B" ? base64Bytes(text) : quotedPrintableBytes(text.replaceAll("_", " "));
        return decodeText(bytes, charset.toLowerCase().split("*")[0]);
      } catch {
        return word;
      }
    });
}
