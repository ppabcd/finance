# Receipt templates

Finance reads bank and e-wallet receipts with templates: JSON files that describe a bank's
receipt formats. One engine (`Sources/Finance/Transactions/Templates/`) reads every template;
adding a bank means adding data and fixtures, not code.

```
templates/
  <country>/<bank>/<bank>.json                 the template
  <country>/<bank>/fixtures/<case>.eml         a masked receipt (never a real one)
  <country>/<bank>/fixtures/<case>.receipt.json   that receipt as the relay Worker seals it (generated)
  <country>/<bank>/fixtures/<case>.expected.json  what the app must read from it (written by hand)
```

## How a receipt is read

1. The relay Worker turns the email into its visible text, one node per piece of text between tags,
   each with the table cell it sits in: `{ "t": "Total", "row": 1, "col": 0, "cols": 1 }`.
   `row` numbers every `<tr>`, `col` is the cell's index, `cols` how many cells the row has.
2. The app picks templates whose `match.from` lists the sender and whose `match.dkimDomain` is the
   domain the Worker verified (DMARC or aligned DKIM, as Gmail recorded it).
3. In each template, the first variant whose `subject` matches and whose `requires` labels are all
   present is read. If a required field is missing or unreadable, the next variant is tried. A half-read
   transaction is never kept.

## Template reference

```json
{
  "schema": 1,
  "id": "id.blu",
  "bank": { "id": "blu", "name": "blu by BCA Digital", "country": "ID" },
  "match": { "from": ["receipts@blubybcadigital.id"], "dkimDomain": "blubybcadigital.id" },
  "locale": { "preset": "id-ID", "dateFormats": ["dd MMM yyyy HH:mm:ss"] },
  "layout": { "values": "following", "labels": [], "stopAt": ["Cheers ✨,"],
              "parties": { "columns": 3, "fromColumn": 0, "toColumn": 2 } },
  "variants": [ { "id": "qris", "kind": "expense", "subject": "^…$", "requires": ["…"], "fields": {} } ]
}
```

- `locale`: `preset` is `id-ID` (IDR, `1.234,56`, Asia/Jakarta, Indonesian month names) or `en-ID`
  (IDR, `1,234.56`, English month names). Override `currency`, `grouping`, `decimal`, `timeZone`,
  `language` or `dateFormats` (Unicode date patterns) as needed. A trailing `WIB`/`WITA`/`WIT` is ignored.
  Dates are tried in the template's language and then in English (BRI writes `Desember` in one receipt
  and `Dec` in the next). ` | ` and ` , ` between date and time are read as `, `, so write `dd MMM yyyy, HH:mm:ss`.
- `layout.values`:
  - `following`: the value is the nodes after the label, up to the next known label, within the same
    table row, at most 4 nodes (blu: `<div>Total</div><span>Rp</span><span>27.000</span><span>,00</span>`).
    This also reads sentences: `Your outgoing transfer of <b>Rp25.000</b> to <b>NAME</b> has been reversed.`
    with the labels `Your outgoing transfer of`, `to` and (in `layout.labels`) `has been reversed.`.
  - `sameRow`: the label is a row's first cell and the value its last cell (BCA: `Label | : | Value`).
    A cell holding several nodes (a name above an account number) gives a value of several lines.
- `layout.labels`: labels no field reads that must still end the value before them (`following` only).
- `layout.stopAt`: reading stops at the first node with one of these texts (where the footer starts).
- `layout.parties`: a "from → to" table without labels. Fields read it with `party` + `line`.
- `variants[].kind`: `expense`, `income`, `transfer-out` or `refund`.
- `variants[].subject`: a regular expression for the whole subject (`^…$`).
- `variants[].requires`: labels that tell this variant apart from the others. Labels always match the
  whole node text exactly: `Total` does not match `Total Bayar`.
- `variants[].layout`: replaces the template's `layout` for this variant, for a bank that sends tables
  and sentences from the same address (Bank Jago).
- `variants[].fields`: by name. `amount` (money) and `occurredAt` (date) are required in every variant.
  `counterparty`, `card`/`account` (the owner's own, shown as `instrument`), `reference` and `channel`
  are the transaction's main fields. Any other name is kept as an extra (`fee`, `total`, `billAmount`, …).
  - `type`: `money`, `date`, `text`, or `account`. An account keeps only its visible end: when it is
    masked (a run of `*`, `•` or `x`), the digits after the last mask (`0000xxxx01` → `01`, at most
    four); otherwise its last four digits (`Pocket • 000011112222` → `2222`; a lone `•` is no mask).
  - `labels`: tried in order. Or `labelPattern`: a regular expression for the label, where a named
    group `currency` sets the currency (`"^Nominal dalam (?<currency>[A-Z]{3})$"`).
  - `line` (0-based) with `labels`: one line of a value that holds several (Jago `To`: line 0 is the
    name, line 1 `BANK • 0000111122`).
  - `party`: `from` or `to`, with `line` (0-based) in that column of the party table.
  - `header`: `"date"` reads the email's Date header (RFC 2822) instead of the receipt text, for
    receipts that don't write when they happened. Use it with `"type": "date"`.
  - `optional`: true when some receipts don't have it. `empty`: values meaning "none", like `["-"]`.
  - `oneOf`: the only values this variant accepts. Any other value (BCA `Status`: `Failed`) means the
    variant doesn't fit, so no transaction is read. The field is still kept as an extra.

## Adding a bank

1. Collect several receipts of every kind the bank sends (payment, QRIS, transfer out, incoming
   transfer, refund, …) and look at their HTML (Gmail: ⋮ → Show original).
2. For each kind, write a **masked** fixture `fixtures/<case>.eml`. It keeps the real structure (MIME
   parts, transfer encoding, tags, tables, labels, the way amounts are split across tags), but every
   name, amount, account or card number, reference, address and date is replaced with an obviously fake
   value (`BUDI SANTOSO`, `TOKO CONTOH`, `0000 1111 22`, `000000000001`, `user@example.invalid`).
   **Never commit a real receipt, not even partly.**
3. Generate what the Worker would seal: `node tools/compact_fixtures.mjs`. Read the `.receipt.json`
   files to see the nodes your template works with.
4. Write `<bank>.json`, then `fixtures/<case>.expected.json` with what a person reads on the receipt:

   ```json
   { "source": "id.blu/qris", "kind": "expense", "amount": "27000", "currency": "IDR",
     "occurredAt": "2026-12-07T10:38:41+07:00", "channel": "QRIS", "reference": "ABCD EFGH IJK0",
     "counterparty": "WARUNG CONTOH, Tangerang", "extras": { "billAmount": "27000 IDR" } }
   ```

   Money extras are written `"<amount> <currency>"`, and absent fields are left out.
5. Run `swift test --filter TransactionTemplateTests` and `(cd worker && node --test "test/*.test.js")`.
   Every variant needs at least one fixture. A stale `.receipt.json` fails the Worker tests.
6. In the app, choose the bank (Settings → Banks), then save and import the Gmail filter again (Settings → Gmail).

## Using an agent to write a template

Copy the prompt below into Claude Code (or another coding agent) from this repository's folder.
Replace the bracketed parts. If the agent can open your mailbox (a Gmail connector or the browser),
it can collect the receipts itself. Otherwise, paste the HTML of a few receipts from Show original.

```text
Add a receipt template for [BANK NAME] ([COUNTRY CODE, e.g. id]) to this repository, following
templates/README.md exactly. Receipts come from [SENDER ADDRESS(ES)]; the kinds I know of are
[e.g. "payment", "incoming transfer", "refund"].

Source: [read 2–3 receipts of each kind from my Gmail, searching from:<sender> / the receipts I pasted below].

Rules:
- Privacy first. Real receipts are only for studying the structure. Nothing from them may be written to
  any file, commit or summary: no names, amounts, account or card numbers, references, addresses or
  dates. While studying, look at value *shapes* (digits as 9, letters as A/a) rather than values.
- For each kind and sub-format, note the HTML structure (label/value table or sentences), every label,
  the date/time format and time zone, the account/card masking, and fields that only sometimes appear.
- Write masked fixtures (templates/<country>/<bank>/fixtures/*.eml) that keep the real structure but use
  only fake values, then run `node tools/compact_fixtures.mjs`.
- Write <bank>.json (schema 1) and one *.expected.json per fixture. Use the existing templates as examples.
- Prefer exact labels and `requires` over loose subject patterns; never let one variant read another's receipt.
- If a format can't be described by the template schema, stop and tell me what is missing instead of
  changing the engine.
- Run `swift test`, `(cd worker && node --test "test/*.test.js")` and `python3 tools/strict_check_swift.py`.
- Show me a short summary of the formats found (shapes only) and the files added. Don't commit until I agree.
```
