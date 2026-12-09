// Turns an email's HTML into its visible text nodes, in order, each with the table cell it sits in:
// { t, row, col, cols } where row numbers every <tr> in the email, col is the cell's index in that
// row and cols is how many cells the row has. Nodes outside any row carry only t. Every tag ends a
// node, so "<span>Rp</span><span>1.000</span>" stays two nodes; the Mac joins what belongs together.
// One linear pass with indexOf: no regex runs over the whole document, so input size can't blow up time.

const SKIPPED = new Set(["head", "style", "script", "title", "template", "noscript", "xml"]);
const MAX_NODES = 2000;
const MAX_NODE_LENGTH = 2000;
const NAMED_ENTITIES = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " ", zwnj: "", zwj: "", shy: "" };

export function htmlTextNodes(html) {
  const reader = new NodeCollector();
  let index = 0;
  while (index < html.length && !reader.full) {
    const open = html.indexOf("<", index);
    const textEnd = open === -1 ? html.length : open;
    reader.text(html.slice(index, textEnd));
    if (open === -1) break;
    index = reader.markup(html, open);
  }
  return reader.result();
}

class NodeCollector {
  nodes = [];
  pending = "";
  tables = [];
  rowCells = [];
  full = false;

  text(fragment) {
    this.pending += fragment;
  }

  // Reads the markup at `open` and returns where reading continues.
  markup(html, open) {
    const next = html[open + 1] ?? "";
    if (html.startsWith("<!--", open)) return this.after(html, "-->", open + 4);
    if (!/[A-Za-z/!?]/.test(next)) {
      this.pending += "<";
      return open + 1;
    }
    const close = html.indexOf(">", open);
    if (close === -1) return html.length;
    this.flush();
    const tag = tagName(html.slice(open + 1, close));
    if (!tag.closing && SKIPPED.has(tag.name)) return skipElement(html, tag.name, close + 1);
    this.structure(tag);
    return close + 1;
  }

  after(html, marker, from) {
    const end = html.indexOf(marker, from);
    return end === -1 ? html.length : end + marker.length;
  }

  structure({ name, closing }) {
    const table = this.tables.at(-1);
    if (name === "table") {
      if (closing) this.tables.pop();
      else this.tables.push({ row: 0, col: -1 });
    } else if (name === "tr" && !closing && table) {
      this.rowCells.push(0);
      Object.assign(table, { row: this.rowCells.length, col: -1 });
    } else if ((name === "td" || name === "th") && !closing && table?.row) {
      table.col += 1;
      this.rowCells[table.row - 1] = table.col + 1;
    }
  }

  flush() {
    const text = decodeEntities(this.pending).replace(/[​-‍⁠﻿]/g, "").replace(/\s+/g, " ").trim();
    this.pending = "";
    if (!text) return;
    const table = this.tables.at(-1);
    const node = { t: text.slice(0, MAX_NODE_LENGTH) };
    if (table?.row) Object.assign(node, { row: table.row, col: Math.max(table.col, 0) });
    this.nodes.push(node);
    this.full = this.nodes.length >= MAX_NODES;
  }

  result() {
    this.flush();
    for (const node of this.nodes) if (node.row) node.cols = this.rowCells[node.row - 1];
    return { nodes: this.nodes, truncated: this.full };
  }
}

function tagName(inside) {
  const closing = inside.startsWith("/");
  const name = /^[A-Za-z][A-Za-z0-9:-]*/.exec(closing ? inside.slice(1) : inside)?.[0] ?? "";
  return { name: name.toLowerCase(), closing };
}

function skipElement(html, name, from) {
  const pattern = new RegExp(`</${name}\\s*>`, "gi");
  pattern.lastIndex = from;
  const match = pattern.exec(html);
  // An unclosed element is read on rather than swallowing the rest of the email.
  return match ? match.index + match[0].length : from;
}

export function decodeEntities(text) {
  return text.replace(/&(#\d{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z]{2,8});/g, (entity, body) => {
    if (body[0] !== "#") return NAMED_ENTITIES[body.toLowerCase()] ?? entity;
    const code = body[1] === "x" || body[1] === "X" ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
    return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : entity;
  });
}

/// Plain-text bodies become one node per non-empty line.
export function plainTextNodes(text) {
  const lines = text.split(/\r?\n/).map((line) => line.replace(/\s+/g, " ").trim()).filter(Boolean);
  return { nodes: lines.slice(0, MAX_NODES).map((line) => ({ t: line.slice(0, MAX_NODE_LENGTH) })), truncated: lines.length > MAX_NODES };
}
