import { test } from "node:test";
import assert from "node:assert/strict";
import { UnreadableMail, decodeHeader, decodeText, parameter, quotedPrintableBytes, readableParts } from "../src/mime.js";

const latin1 = (text) => Array.from(new TextEncoder().encode(text), (byte) => String.fromCharCode(byte)).join("");

test("quoted-printable joins soft breaks and decodes UTF-8", () => {
  const bytes = quotedPrintableBytes("Cheers =E2=9C=A8,=\r\n done =3D ok");
  assert.equal(decodeText(bytes, "utf-8"), "Cheers ✨, done = ok");
});

test("windows-1252 maps its C1 range, latin1 does not", () => {
  const bytes = Uint8Array.from([0x80, 0x20, 0xa9, 0x20, 0x93, 0x61, 0x94]);
  assert.equal(decodeText(bytes, "cp1252"), "€ © “a”");
  assert.equal(decodeText(bytes, "iso-8859-1"), "\u0080 © \u0093a\u0094");
});

test("charsets Node and Workers might decode differently are refused", () => {
  assert.throws(() => decodeText(new Uint8Array([0x41]), "shift_jis"), UnreadableMail);
});

test("nested multipart yields its text parts in order, decoded", () => {
  const raw = [
    "Content-Type: multipart/mixed; boundary=\"outer\"", "", "--outer",
    "Content-Type: multipart/alternative; boundary=inner", "", "--inner",
    "Content-Type: text/plain; charset=utf-8", "", "Total Rp1.000", "--inner",
    "Content-Type: text/html; charset=\"UTF-8\"", "Content-Transfer-Encoding: base64", "",
    btoa(latin1("<p>Tgl & Jam ✨</p>")), "--inner--", "--outer",
    "Content-Type: image/png", "Content-Transfer-Encoding: base64", "", "iVBORw0KGgo=", "--outer--", "",
  ].join("\r\n");
  const parts = readableParts(raw);
  assert.deepEqual(parts.map((part) => part.type), ["text/plain", "text/html"]);
  assert.equal(parts[0].text.trim(), "Total Rp1.000");
  assert.equal(parts[1].text.trim(), "<p>Tgl & Jam ✨</p>");
});

test("unknown transfer encodings and boundaryless multiparts are unreadable", () => {
  assert.throws(() => readableParts("Content-Transfer-Encoding: x-uuencode\r\n\r\nbody"), UnreadableMail);
  assert.throws(() => readableParts("Content-Type: multipart/mixed\r\n\r\nbody"), UnreadableMail);
});

test("encoded-word subjects decode, and adjacent words join without the space", () => {
  assert.equal(decodeHeader("=?UTF-8?B?VHJhbnNha3NpbXU=?= =?UTF-8?Q?_Berhasil_=E2=9C=A8?="), "Transaksimu Berhasil ✨");
  assert.equal(decodeHeader("Info Transaksi Masuk ke blu Kamu "), "Info Transaksi Masuk ke blu Kamu ");
  assert.equal(decodeHeader("=?x-unknown?Q?abc?="), "=?x-unknown?Q?abc?=");
});

test("header parameters read quoted and bare values", () => {
  assert.equal(parameter("text/html; charset=\"Cp1252\"", "charset"), "Cp1252");
  assert.equal(parameter("multipart/related; type=text/html; boundary=abc", "boundary"), "abc");
  assert.equal(parameter("text/plain", "charset"), "");
});
