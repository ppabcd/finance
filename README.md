<p align="center"><img src="docs/icon.png" alt="" width="128"></p>

# Finance

A native macOS app that keeps a private ledger of your bank transactions, built from the receipt
emails your banks already send you. Swift, no third-party dependencies, no cloud service of ours.

- **Automatic**: Gmail forwards your banks' receipt emails; each one shows up in the ledger seconds later.
- **Readable**: templates read the amount, date, counterparty, channel and reference of each receipt.
- **Private**: everything runs in **your own Cloudflare account** and on your Mac. There is no shared
  server, no account to create, no cloud AI reading your mail, and no analytics.
- **Native**: a regular Mac window with month totals and the transaction list, plus a menu bar glance
  at this month's spending.

SPDX-License-Identifier: AGPL-3.0-only

## What Finance is, and isn't

Finance **is** a personal ledger of money in and out of your own accounts, as your banks' receipts
describe it, with month totals, your own categories, and transfers between your own accounts kept
out of both. An optional assistant answers questions about your money, writes monthly reports,
categorizes transactions and reads receipts no template knows, with the models and MCP tools you choose.

Finance **is not** a budgeting app, a bank connection (it never logs in to a bank), a bookkeeping or
tax tool, or a sync service. It only knows what your banks email you, and only from the moment you
set it up. It works with the banks that have a template (see below); others can be added as data.

## How it works

```
bank ──receipt email──▶ your Gmail ──filter: forward──▶ transaction@your-domain
                                                          │  (Cloudflare Email Routing)
                                                          ▼
                                     your Email Worker + Durable Object (in your Cloudflare account)
                                     checks the sender, reduces the email to its text, seals it
                                                          │  WebSocket, end-to-end encrypted
                                                          ▼
                                     Finance on your Mac: opens it, reads it with a template,
                                     stores it in an encrypted ledger, then tells the Worker to delete it
```

1. A Gmail filter you import forwards only the receipt senders of the banks you chose.
2. Cloudflare Email Routing hands mail for the relay address to the Worker Finance deployed for you.
3. The Worker accepts only mail forwarded by your listed Gmail accounts (checked against Cloudflare's
   SPF/DKIM result), and only receipts whose bank sender is on your list and passed DMARC or aligned DKIM
   when Gmail received them. Anything else is rejected.
4. It reduces the email to its visible text, encrypts that to your Mac's public key and pushes it over
   an authenticated WebSocket. If the Mac is offline, the sealed copy waits (at most 7 days).
5. Finance opens it, reads it with the bank's template, stores it in the ledger and acknowledges it,
   which deletes the sealed copy from Cloudflare.

Reading happens on the Mac, from JSON templates in [`templates/`](templates/README.md), so better
templates fix older receipts too (the ↻ button reads every stored receipt again).

## Privacy and security model

- **Your infrastructure only.** The relay is a Worker in your Cloudflare account. Nothing goes to the
  authors of Finance or to any other third party. Templates read your receipts, not a model: the
  optional assistant (below) is off until you turn it on, and you choose where it runs.
- **What the Worker sees.** Each forwarded email passes through the Worker's memory while it checks
  the sender and extracts the text. It never logs or stores readable mail. It stores only the
  **sealed** copy (X25519 + HKDF-SHA256 + AES-256-GCM, to a key only your Mac holds), for at most
  7 days, and deletes it as soon as the Mac confirms it stored the receipt. Gmail's forwarding
  confirmation is kept sealed for 10 minutes. A rejection reason (and, for failed sender
  authentication, the authentication header, which has addresses but no mail content) can appear in
  your own Worker logs.
- **What the Worker keeps besides.** The two sender lists (your forwarding Gmail accounts, your banks'
  receipt senders), your Mac's public key and a SHA-256 hash of its device token. With more devices
  paired: each one's name, platform, token hash and when it was added and last seen, plus the sync
  records (below), which are ciphertext under ids it can't read.
- **On the Mac.** The ledger is one file, `~/Library/Application Support/Finance/ledger.sealed`,
  encrypted with AES-256-GCM under a key kept in the login Keychain. The relay's private key and device
  token are in the Keychain too. The file alone (a backup, another user) reveals nothing.
- **Touch ID lock** (on by default): the ledger is shown, in the window and the menu bar glance, only
  after Touch ID or your Mac password. It locks again after 5 idle minutes, on sleep, screen saver,
  screen lock and user switch. Turning the lock off needs Touch ID too, and the choice is kept in the
  Keychain, not in preferences. Receipts that arrive while locked are still recorded.
- **Not in screenshots.** The window and the popover are excluded from screenshots, screen recordings
  and screen sharing. Hardened runtime.
- **Cloudflare API tokens** are used for setup and not stored, unless you tick "Keep on this Mac for
  24 hours". **Relay Updates** (optional) keeps a separate, limited token (Workers Scripts edit, Zone
  read) in the Keychain until you turn it off, so a newer Worker can be deployed by itself; a token
  Cloudflare refuses is removed.
- **What Gmail and Cloudflare see.** Google already has your bank emails; forwarding them sends a
  copy through Cloudflare Email Routing to your Worker. If that is more exposure than you want, don't
  use Finance.

- **The assistant** (optional, off by default; Settings → Assistant). You list models in priority
  order; when one can't answer (quota used up, rate limit, refused key, outage, no network) the next
  one tries. **Apple Intelligence** and **Ollama** run on this Mac. **Anthropic, OpenAI, DeepSeek,
  OpenRouter** or another OpenAI-compatible endpoint receive what a request needs: amounts, dates,
  kinds, categories and counterparty names, and, for a receipt no template reads, that email's text.
  Before anything leaves the Mac, runs of eight or more digits (account, card and phone numbers) are
  cut to their last four; your own account and card digits and bank references are never sent.
  API keys are typed in the app and kept in the Keychain, one item per entry. Settings, MCP server
  tokens, the conversation and monthly reports are in `assistant.sealed`, encrypted like the ledger,
  and dropped from memory when the app locks. Only HTTPS endpoints, or plain HTTP to localhost.
- **MCP servers** you add give the assistant more tools; the model chooses which to call. Tools a
  server marks read-only run at once; every other call shows its arguments and waits for **Allow
  Once / Always Allow / Deny**. A stdio server is a program run with your rights: add only ones you trust.
  HTTP servers that need a login use **Sign In**: OAuth 2.1 in your browser with PKCE and a one-time
  state, the redirect caught on 127.0.0.1 only, the token bound to that server (RFC 8707). Tokens are
  kept in the Keychain, refreshed when they expire, and removed with **Sign Out**.

Found a vulnerability? See [SECURITY.md](SECURITY.md).

## Requirements

- macOS 14 or later, Apple silicon or Intel.
- A domain on Cloudflare (the free plan is enough) with **Email Routing** turned on.
- A Gmail (or Google Workspace) account that receives your bank receipts.
- To build: Xcode command line tools (Swift 5.10+) and Node 20+ (for the Worker tests).

## Build and install from source

There are no prebuilt releases yet.

```sh
./build.sh signing    # optional: finds your certificates, writes git-ignored signing.local
./build.sh            # strict check + Worker tests + Swift tests + release build -> dist/Finance.app
./build.sh install    # also installs to ~/Applications and opens it
./build.sh dmg        # also builds a DMG; notarizes it when a Developer ID and notary profile are set
swift tools/make_icons.swift   # redraws the app icon from code
```

Signing identities and team IDs are never hard-coded: they come from `signing.local` (see
[`signing.local.example`](signing.local.example)) or the environment. Without either, the app is
signed ad-hoc, which works but makes the Keychain ask again after every rebuild. If you fork the app,
change the bundle ID in `Resources/Info.plist` and the Keychain service names
(`id.rezajuliandri.finance.*`), so your build doesn't share data with this one.

To try the app without a relay or a real email, a debug build can record a masked fixture into a
throwaway ledger (temporary file, key in memory):

```sh
swift run Finance --simulate-receipt templates/id/blu/fixtures/qris.receipt.json
```

## iOS

An iPhone app (iOS 17+, bundle ID `id.rezajuliandri.finance.ios`) lives in [`ios/`](ios/). It
compiles the platform-neutral parts of `Sources/Finance` (ledger, templates, relay protocol, Keychain,
lock) together with its own SwiftUI screens in `ios/Sources`, in the same module. The Xcode project
is generated from `ios/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is not
committed:

```sh
brew install xcodegen
ios/generate.sh       # writes ios/FinanceiOS.xcodeproj (git-ignored)
xcodebuild -project ios/FinanceiOS.xcodeproj -scheme FinanceiOS -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
python3 tools/strict_check_swift.py ios   # same strict rules for ios/Sources
```

Simulator builds need no signing. For a device, `generate.sh` reads `SIGNING_TEAM_ID` from
`signing.local` and writes it to `ios/Signing.local.xcconfig` (git-ignored), so the team ID is never
committed. On the simulator, enroll Face ID (Features → Face ID) to get past the lock.

The iPhone shows the ledger (months, days, details, categories, own transfers, delete), locks with
Face ID or the passcode whenever it leaves the screen, and keeps the ledger in the same sealed file
under complete file protection. It takes pending receipts off the relay when it comes to the
foreground and holds the relay's WebSocket open only while it is in front: no background modes.
Relay and Cloudflare setup, Gmail setup, bank choice, receipt import and the assistant are Mac-only.
Pairing with the Mac (a QR code) and ledger sync are on their way; the pairing screen is already
there.

## First-run setup

1. **Relay** (Settings → Relay → Set Up with Cloudflare…). Enter your domain, the relay address
   (`transaction@your-domain` by default) and the Gmail accounts that will forward receipts. Paste a
   short-lived Cloudflare API token with exactly these permissions (the app shows the steps, and can
   copy a prompt for a browser AI agent that stops before creating the token and never reads it):
   - Account · Workers Scripts · Edit
   - Zone · Email Routing Rules · Edit
   - Zone · Zone · Read
   - Zone · Zone Settings · Read

   limited to your account and that one zone, expiring tomorrow. Finance deploys the Worker
   (`finance-relay`) and its Durable Object, publishes it on workers.dev, and routes the address to it.
   It never turns Email Routing on for you, because that rewrites MX records.
2. **Gmail forwarding** (Settings → Gmail). In each Gmail account, add the relay address as a
   forwarding address. Gmail mails a confirmation to it: Finance shows its code (and a link) in that
   tab and above the ledger for 10 minutes. Enter the code in Gmail.
3. **Banks** (Settings → Banks). Choose the banks whose receipts to record. This sets the Worker's
   bank sender list.
4. **Gmail filter** (Settings → Gmail → Save Gmail Filter File…). Import it in Gmail: Settings →
   Filters → Import filters. From then on, receipts from the chosen banks are forwarded.

The sender lists can be changed any time from the app, with only the Mac's device token.

### Devices and sync

A paired device shows a QR code with a one-time pairing code; the new device registers with it
(`POST /v1/devices`) and gets its own token, so it can be removed on its own (`DELETE /v1/devices/<id>`)
without touching the others. Codes last 10 minutes and work once; at most 3 are outstanding and at
most 10 devices besides the first Mac. Every device can take receipts, and the ledger is kept in step
through `/v1/sync`: encrypted records with a version number each, where a write only lands on the
version its device last saw, and the others are told over their open connection to pull.

### Keeping the relay up to date

When a new version of Finance carries a newer Worker, the window shows **Update Relay…**, which needs
only a new API token (address, keys and lists stay). Or turn on **Relay Updates** in Settings → Relay
with a limited token (Account · Workers Scripts · Edit and Zone · Zone · Read) and it happens by itself.

## Supported banks

| Bank | Country | Receipt sender | Receipt kinds |
|------|---------|----------------|---------------|
| BCA (myBCA) | ID | bca@bca.co.id | QRIS, transfer to BCA, transfer to other banks, virtual account, pocket, lifestyle |
| blu by BCA Digital | ID | receipts@blubybcadigital.id | card, QRIS, transfer out, transfer in, refund |
| BRI (BRImo) | ID | bankbri@bri.co.id | transfer to BRI, transfer to other banks, QRIS |
| Bank Jago | ID | noreply@jago.com | transfer, payment, partner, e-wallet top-up, debit card, reversal |

Templates live in [`templates/`](templates/). Adding a bank is data, not code: see
[templates/README.md](templates/README.md), which also has a prompt for a coding agent. Fixtures are
always masked: never commit a real receipt.

## Limitations

- Only banks with a template are read. A receipt no template can read is kept and counted as
  "not read"; it is read again when a template is added or fixed.
- Only what banks email is recorded: no balances, no history from before setup, nothing a bank
  doesn't send a receipt for.
- Gmail forwarding only (Google Workspace included). Other mail providers aren't supported yet.
- Receipts are recorded while Finance runs. Meanwhile the Worker keeps them for up to 7 days; turn on
  Open at Login (Settings → General) so nothing expires.
- One Mac per relay: setting up again on another Mac replaces the key.
- No export or budgets yet. Categories are yours to edit (Settings → Categories).
- Readings and categories from a model can be wrong: readings are marked for review.
- **No automatic app updates** in this version: update by pulling and building again. The relay
  Worker has its own update path (above).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Code follows strict rules, checked by
`tools/strict_check_swift.py` (run by `build.sh` and CI): files ≤300 lines split by behaviour,
functions ≤30 lines, nesting ≤2, ≤3 parameters, intent-revealing names, English code and comments.

## License

Finance is licensed under the **GNU Affero General Public License v3.0** ([LICENSE](LICENSE)).
You may use, modify and share it, including commercially, as long as any modified version you
distribute or run as a network service is also released under the AGPL-3.0 with its source.

**Commercial license.** If you want to use Finance, or code from it, in a product without releasing
your source under the AGPL, a commercial license is available. Contact
[@ppabcd on GitHub](https://github.com/ppabcd).

Contributions are accepted under the terms in [CONTRIBUTING.md](CONTRIBUTING.md).
