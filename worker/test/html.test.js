import { test } from "node:test";
import assert from "node:assert/strict";
import { htmlTextNodes, plainTextNodes } from "../src/html.js";

const texts = (html) => htmlTextNodes(html).nodes.map((node) => node.t);

test("every tag ends a node; head, styles, scripts and comments are dropped", () => {
  const html = "<html><head><title>x</title><style>.a{color:red}</style></head><body>"
    + "<!--[if mso]><table><tr><td>MSO only</td></tr></table><![endif]-->"
    + "<div>Total</div><div><span>Rp</span><span><span>27.000</span></span><span>,00</span></div>"
    + "<script>alert(1)</script><mj-raw>ABCD EFGH</mj-raw></body></html>";
  assert.deepEqual(texts(html), ["Total", "Rp", "27.000", ",00", "ABCD EFGH"]);
});

test("entities decode, whitespace collapses and zero-width padding goes", () => {
  assert.deepEqual(texts("<p>Tgl &amp; Jam\n   Transaksi</p><p>&#8203;&zwnj;</p><p>&#x2022;&#x2022; 0001&nbsp;</p>"),
    ["Tgl & Jam Transaksi", "•• 0001"]);
  assert.deepEqual(texts("<p>a < b &unknown; c</p>"), ["a < b &unknown; c"]);
});

test("nodes carry the row and column of the innermost table cell", () => {
  const html = "<table><tr><td><div>Hai</div></td></tr><tr><td>"
    + "<table><tr><td><span>BUDI</span><br><span>bluAccount</span></td><td><img src=x></td><td><span>WARUNG</span></td></tr></table>"
    + "<div>Lokasi</div></td></tr></table><p>outside</p>";
  assert.deepEqual(htmlTextNodes(html).nodes, [
    { t: "Hai", row: 1, col: 0, cols: 1 },
    { t: "BUDI", row: 3, col: 0, cols: 3 },
    { t: "bluAccount", row: 3, col: 0, cols: 3 },
    { t: "WARUNG", row: 3, col: 2, cols: 3 },
    { t: "Lokasi", row: 2, col: 0, cols: 1 },
    { t: "outside" },
  ]);
});

test("an unclosed head doesn't swallow the email", () => {
  assert.deepEqual(texts("<head><meta charset=utf-8><body><p>Nominal</p>"), ["Nominal"]);
});

test("huge emails stop at the node limit and say so", () => {
  const { nodes, truncated } = htmlTextNodes("<p>x</p>".repeat(3000));
  assert.equal(nodes.length, 2000);
  assert.equal(truncated, true);
});

test("plain text becomes one node per non-empty line", () => {
  assert.deepEqual(plainTextNodes("Halo,\r\n\r\n  Nominal   Rp1.000 \r\nTotal").nodes.map((node) => node.t),
    ["Halo,", "Nominal Rp1.000", "Total"]);
});
