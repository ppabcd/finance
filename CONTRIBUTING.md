# Contributing

Thanks for helping. Bug reports, ideas and pull requests are all welcome.
Security issues go through private reporting instead: see [SECURITY.md](SECURITY.md).

## Code rules (required)

Every pull request must pass the strict code check. The **Checks** workflow runs it, with all tests,
on each pull request, and a pull request that fails it isn't merged. Run it yourself first:

```sh
python3 tools/strict_check_swift.py        # strict check only
swift test                                 # Swift tests
(cd worker && node --test "test/*.test.js")  # Worker tests
./build.sh                                 # all of the above, then a release build
```

The rules (KR001–KR005), for Swift:

- **Files** at most 300 lines, split by behaviour, not by type.
- **Functions** at most 30 lines, nesting at most 2 levels, at most 3 parameters.
- **Names** reveal intent. Vague names (`data`, `info`, `manager`, `helper`, `utils`…) and
  mechanics names (`run`, `handle`, `process`…) are rejected; say what the thing is or does.
- **English** code and comments. Comments only explain *why*, never restate *what*.

The Worker (`worker/`, JavaScript) isn't covered by the checker yet; keep it to the same rules by hand.
Don't silence the checker: if a rule seems wrong for a case, say so in the pull request.

## Real data never goes in the repository

Finance handles bank transactions. **No real receipt, email, name, amount, account or card number,
reference, address or date may appear in any file, commit, issue, pull request or screenshot**, not
even partly. Fixtures are masked by hand (`BUDI SANTOSO`, `TOKO CONTOH`, `0000 1111 22`,
`user@example.invalid`), keeping only the structure of the real email. Screenshots, if any, use the
masked fixtures (`swift run Finance --simulate-receipt …`). A pull request with real data is closed
and its history rewritten.

## Adding or fixing a bank template

1. Follow [templates/README.md](templates/README.md): a masked `fixtures/<case>.eml` per receipt kind,
   `node tools/compact_fixtures.mjs` to generate the `.receipt.json` files, the template, and one
   hand-written `.expected.json` per fixture.
2. Run `swift test --filter TransactionTemplateTests` and the Worker tests (a stale `.receipt.json`
   fails them).
3. Add the bank to the table in the README.

No engine change should be needed. If a bank's format can't be described by the template schema,
open an issue describing what is missing (in shapes, not values) before changing the engine.

## Before you open a pull request

- Keep the security model intact: no secrets outside the Keychain, nothing sent off the Mac or kept
  in the Worker that the README doesn't describe, no new third-party dependencies without discussion.
- Changes to the sealed-envelope format must change both `worker/src/seal.js` and
  `Sources/Finance/Relay/Domain/RelayEnvelope.swift`, with new interop fixtures sealed by the Worker
  code under a throwaway key.

## Contributor License Agreement

Finance is released under the AGPL-3.0 and is also offered under a commercial license.
To keep both possible, every contribution needs this agreement. Confirm it by ticking the box in the
pull request template.

By submitting a contribution to this project, you agree that:

1. **You may contribute it.** The contribution is your original work, or you otherwise have the right
   to submit it, and it doesn't knowingly infringe anyone else's rights.
2. **License to the maintainer.** You grant the project maintainer (GitHub @ppabcd) a perpetual,
   worldwide, non-exclusive, royalty-free, irrevocable license to use, copy, modify, sublicense and
   distribute your contribution, under the AGPL-3.0 and under other licenses, including commercial ones.
3. **Patents.** You grant the same parties a matching license to any of your patent claims that your
   contribution necessarily infringes.
4. **You keep your copyright.** This is a license, not a transfer: you remain free to use your own
   contribution however you like.
5. **Public under the AGPL.** Your contribution will always also be available under the AGPL-3.0.
