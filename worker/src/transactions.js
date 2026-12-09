// Bank and e-wallet receipts, the mail this relay exists for. Nothing here knows any bank.
// The Worker checks that the receipt really comes from a listed sender, reduces it to its visible text (html.js), and seals that for the Mac, where templates read it.
// When the email can't be reduced, the raw email is sealed instead so nothing is lost.

import { htmlTextNodes, plainTextNodes } from "./html.js";
import { addressIn, normalizeAddress } from "./mail.js";
import { decodeHeader, readableParts, splitEntity } from "./mime.js";

export const TRANSACTION_LIFETIME_MS = 7 * 24 * 60 * 60 * 1000;
const GOOGLE_AUTHSERV_ID = "mx.google.com";

/// Why a receipt is turned away, or null with the sender's verified address and domain.
/// Mail reaches the Worker through Gmail forwarding, so the envelope (checked in senders.js) is the
/// owner's own Gmail. Whether the bank itself sent it is what Gmail recorded when the mail arrived:
/// the topmost Authentication-Results from mx.google.com, which Gmail adds above any older headers.
export function bankSenderCheck(headerFrom, raw, transactionSenders) {
  const from = normalizeAddress(addressIn(headerFrom));
  if (!from || !transactionSenders.map(normalizeAddress).includes(from)) {
    return { rejection: "Sender not on the transaction list" };
  }
  const domain = from.split("@")[1];
  if (!isAlignedPass(googleAuthenticationResults(raw), domain)) {
    return { rejection: "Bank sender authentication not confirmed" };
  }
  return { from, domain };
}

export function googleAuthenticationResults(raw) {
  const head = raw.slice(0, /\r?\n\r?\n/.exec(raw)?.index ?? raw.length).replace(/\r?\n[ \t]+/g, " ");
  for (const line of head.split(/\r?\n/)) {
    const match = /^(?:arc-)?authentication-results:\s*(?:i=\d+\s*;\s*)?(.*)$/i.exec(line.slice(0, 4096));
    if (match && match[1].split(";")[0].trim().toLowerCase() === GOOGLE_AUTHSERV_ID) return match[1];
  }
  return "";
}

// DMARC passing for the From domain, or a passing DKIM signature from that domain or a parent of it.
// SPF alone doesn't count: it vouches for the envelope sender, which can differ from From.
export function isAlignedPass(results, domain) {
  const aligned = (signer) => signer === domain || domain.endsWith(`.${signer}`);
  return results.toLowerCase().split(";").map((clause) => clause.trim()).some((clause) => {
    if (clause.startsWith("dmarc=pass")) return /header\.from=([^\s;]+)/.exec(clause)?.[1] === domain;
    if (!clause.startsWith("dkim=pass")) return false;
    const signer = /header\.(?:d=|i=[^@\s]*@)([^\s;]+)/.exec(clause)?.[1];
    return Boolean(signer) && aligned(signer);
  });
}

/// What is sealed for the Mac: headers it shows, plus either the text nodes or the raw email.
export function transactionPayload(raw, { from, domain, rawTruncated }) {
  const { headers } = splitEntity(raw);
  const mail = {
    kind: "transaction",
    from,
    domain,
    subject: decodeHeader(headers.get("subject") ?? ""),
    date: headers.get("date") ?? "",
  };
  try {
    const body = readableBody(raw);
    return { ...mail, nodes: body.nodes, truncated: body.truncated || rawTruncated };
  } catch {
    return { ...mail, raw, truncated: rawTruncated };
  }
}

function readableBody(raw) {
  const parts = readableParts(raw);
  const html = parts.find((part) => part.type === "text/html");
  const plain = parts.find((part) => part.type === "text/plain");
  const body = html ? htmlTextNodes(html.text) : plain ? plainTextNodes(plain.text) : null;
  if (!body || body.nodes.length === 0) throw new Error("no readable text");
  return body;
}
