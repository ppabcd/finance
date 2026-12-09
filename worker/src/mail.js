// The few header facts the Worker still reads itself: who forwarded the mail and how the receiving
// server judged it. Everything else in the email is read on the Mac (see MailMessage.swift).

const LATIN1_CHUNK = 8192;

export function bytesToLatin1(bytes) {
  let text = "";
  for (let start = 0; start < bytes.length; start += LATIN1_CHUNK) {
    text += String.fromCharCode(...bytes.subarray(start, start + LATIN1_CHUNK));
  }
  return text;
}

// Header values are cut to this before any pattern runs on them, so a crafted header can't make
// the regexes below take time in proportion to its length squared.
const MAX_HEADER_VALUE = 998;

export function addressIn(headerValue) {
  const header = headerValue.slice(0, MAX_HEADER_VALUE);
  const bracketed = /<([^<>]+)>/.exec(header);
  return (bracketed ? bracketed[1] : header).trim();
}

// Gmail forwards with an envelope sender like name+caf_=transaction=example.com@gmail.com and ignores dots.
// Anything but one plain local@domain (quoted parts, a second "@") normalizes to "", which no list holds.
export function normalizeAddress(address) {
  const parts = address.trim().toLowerCase().split("@");
  if (parts.length !== 2 || parts.some((part) => part === "" || /["\\\s]/.test(part))) return "";
  const [localPart, domain] = parts;
  // Google adds "+caf_=…" when it forwards, for Gmail and Google Workspace domains alike.
  const forwarder = localPart.split("+caf_=")[0];
  const isGmail = domain === "gmail.com" || domain === "googlemail.com";
  // Other +tags and dots are folded only for Gmail: elsewhere they may name a different mailbox.
  return isGmail ? `${forwarder.split("+")[0].replaceAll(".", "")}@${domain}` : `${forwarder}@${domain}`;
}

// The first (ARC-)Authentication-Results header, unfolded: the one the receiving server added last.
export function topmostAuthenticationResults(raw) {
  const head = raw.slice(0, /\r?\n\r?\n/.exec(raw)?.index ?? raw.length);
  const match = /^(?:arc-)?authentication-results:[ \t]*(.*(?:\r?\n[ \t].*)*)/im.exec(head);
  return match ? match[1].replace(/\r?\n[ \t]+/g, " ") : "";
}
