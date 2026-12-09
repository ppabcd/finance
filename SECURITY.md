# Security policy

Finance keeps a ledger of its owner's bank transactions and relays their bank receipts, so security
reports are taken seriously.

## Reporting a vulnerability

Please **don't open a public issue**. Use GitHub's private vulnerability reporting instead:
**Security → Report a vulnerability** on this repository (a GitHub Security Advisory).

Include what you found, how to reproduce it, and what an attacker could do with it. Don't include
anyone's real transaction data; masked or made-up examples are enough.
You'll get an acknowledgement within a few days. Please give a reasonable time to fix the issue
before disclosing it publicly.

## In scope

- Reading the ledger, the ledger key or the relay keys without the owner's Touch ID / password
- Decrypting relayed receipts or Gmail confirmations without the Mac's private key
- Making the relay Worker accept mail from forwarding accounts or bank senders the owner didn't allow,
  or a forged bank receipt that passes as a listed bank's
- Reaching the Worker's API (stream, sender lists, acknowledgements) without the device token
- The Worker storing or logging readable mail, or keeping sealed copies beyond what the README says
- Making the app open anything other than Google's mail settings from a forwarding confirmation
- Anything that sends transaction data off the Mac other than as described in the README

## Out of scope

- Attacks that need an already compromised macOS user account with full disk access or root
- Other programs running as the same macOS user, beyond what the Keychain itself prevents
- A compromised Google or Cloudflare account of the owner
- Social engineering of the owner
- Issues in Cloudflare, Google, Apple or the banks' own services
