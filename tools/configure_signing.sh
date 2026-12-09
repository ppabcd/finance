#!/usr/bin/env bash
# Finds your code signing certificates and writes signing.local (git-ignored) for build.sh.
# Usage: ./build.sh signing [name filter]   e.g. ./build.sh signing "Jane Doe"
#        (or: tools/configure_signing.sh [name filter])
# The team ID is read from the Developer ID certificate itself, so nothing has to be typed.
set -euo pipefail
cd "$(dirname "$0")/.."

FILTER="${1:-}"
IDENTITIES=$(security find-identity -v -p codesigning | grep -E '"(Developer ID Application|Apple Development): ' \
  | grep -F -- "$FILTER" || true)
if [ -z "$IDENTITIES" ]; then
  echo "No Developer ID or Apple Development certificate in your Keychain."
  echo "Builds will be signed ad-hoc. Create one in Xcode → Settings → Accounts → Manage Certificates."
  exit 0
fi

choose() {
  local kind="$1" matches count
  matches=$(echo "$IDENTITIES" | grep "\"$kind: " | sed -E 's/.*"(.*)"/\1/' || true)
  count=$(echo -n "$matches" | grep -c '^' || true)
  if [ "$count" -le 1 ]; then
    echo "$matches"
    return
  fi
  echo "Several $kind certificates found:" >&2
  echo "$matches" | nl -w2 -s') ' >&2
  if [ ! -t 0 ]; then
    echo "Pass part of the name to pick one, e.g. ./build.sh signing \"Your Name\"" >&2
    exit 1
  fi
  read -r -p "Use which one? [1-$count] " pick
  echo "$matches" | sed -n "${pick}p"
}

DEVELOPER_ID=$(choose "Developer ID Application")
DEVELOPMENT=$(choose "Apple Development")
TEAM_ID=$(echo "$DEVELOPER_ID" | sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p')

# build.sh reads these as plain KEY="value" lines, so a value may not carry quotes or shell syntax.
for value in "$DEVELOPMENT" "${NOTARY_PROFILE:-finance}"; do
  case "$value" in
    *[\"\$\`\\]*) echo "error: unexpected character in \"$value\"" >&2; exit 1 ;;
  esac
done

cat > signing.local <<EOF
# Written by tools/configure_signing.sh. Git-ignored: your identity stays on this Mac.
SIGNING_TEAM_ID="$TEAM_ID"
DEVELOPMENT_IDENTITY="$DEVELOPMENT"
NOTARY_PROFILE="${NOTARY_PROFILE:-finance}"
EOF

echo "Wrote signing.local"
echo "  Developer ID team:    ${TEAM_ID:-none (builds run only on this Mac)}"
echo "  Development identity: ${DEVELOPMENT:-none}"
if [ -n "$TEAM_ID" ]; then
  echo "For notarized DMGs, store credentials once:"
  echo "  xcrun notarytool store-credentials finance --apple-id YOUR_APPLE_ID --team-id $TEAM_ID"
fi
