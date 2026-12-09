#!/usr/bin/env bash
# Build Finance.app
#   ./build.sh           -> checks, then dist/Finance.app
#   ./build.sh install   -> also copy to ~/Applications and launch it
#   ./build.sh dmg       -> also make dist/Finance-<version>.dmg (drag to Applications)
#   ./build.sh signing ["Your Name"] -> detect your certificates, write signing.local, stop
#   ADHOC_SIGNING=1 ./build.sh dmg   -> public release build, signed without a personal identity
set -euo pipefail
cd "$(dirname "$0")"

if [ "${1:-}" = "signing" ]; then
  exec tools/configure_signing.sh "${2:-}"
fi

# A release is built only from committed source, so the DMG matches a commit others can check.
if [ "${1:-}" = "dmg" ] && [ -n "$(git status --porcelain)" ]; then
  echo "error: uncommitted changes; commit or stash them before building a release DMG" >&2
  exit 1
fi

python3 tools/strict_check_swift.py
(cd worker && node --test "test/*.test.js")
swift test
# Universal: runs natively on Apple silicon and Intel Macs.
UNIVERSAL=(-c release --arch arm64 --arch x86_64)
swift build "${UNIVERSAL[@]}"
BINARY="$(swift build "${UNIVERSAL[@]}" --show-bin-path)/Finance"

APP="dist/Finance.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
# Which commit this build came from (with "-dirty" for local builds of uncommitted changes).
SOURCE_COMMIT="$(git rev-parse HEAD)"
if [ -n "$(git status --porcelain)" ]; then SOURCE_COMMIT="$SOURCE_COMMIT-dirty"; fi
/usr/libexec/PlistBuddy -c "Add :FinanceSourceCommit string $SOURCE_COMMIT" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"   # drawn by tools/make_icons.swift
# The relay Worker the app deploys into the owner's Cloudflare account.
mkdir -p "$APP/Contents/Resources/worker"
cp worker/src/*.js "$APP/Contents/Resources/worker/"
# Bank receipt templates (templates/<country>/<bank>/*.json), without their test fixtures.
(cd templates && find . -path '*/fixtures' -prune -o -name '*.json' -print) | while read -r template; do
  mkdir -p "$APP/Contents/Resources/templates/$(dirname "$template")"
  cp "templates/$template" "$APP/Contents/Resources/templates/$template"
done
# Signing identity comes from signing.local (git-ignored; see signing.local.example) or the environment:
#   SIGNING_TEAM_ID        Developer ID team, used for builds others can run and for notarization
#   DEVELOPMENT_IDENTITY   e.g. "Apple Development: Your Name", for local builds
# Without either, the app is signed ad-hoc. A stable identity keeps the Keychain trusting the app
# across rebuilds. Hardened runtime either way: no code injection, no unsigned libraries.
# ADHOC_SIGNING=1 ignores both, for public builds that shouldn't carry a personal certificate's name.
# Read as KEY="value" lines, never run as shell: only these three keys are taken.
if [ -f signing.local ]; then
  while IFS='=' read -r key value; do
    value="${value#\"}"
    value="${value%\"}"
    case "$key" in
      SIGNING_TEAM_ID|DEVELOPMENT_IDENTITY|NOTARY_PROFILE) printf -v "$key" '%s' "$value" ;;
    esac
  done < <(grep -E '^(SIGNING_TEAM_ID|DEVELOPMENT_IDENTITY|NOTARY_PROFILE)=' signing.local)
fi
if [ "${ADHOC_SIGNING:-}" = "1" ]; then
  SIGNING_TEAM_ID=""
  DEVELOPMENT_IDENTITY=""
fi
ENTITLEMENTS="Resources/Finance.entitlements"
IDENTITIES=$(security find-identity -v -p codesigning)
DEVELOPER_ID_HASH=""
DEVELOPMENT_HASH=""
if [ -n "${SIGNING_TEAM_ID:-}" ]; then
  DEVELOPER_ID_HASH=$(echo "$IDENTITIES" | awk -v team="($SIGNING_TEAM_ID)\"" 'index($0, "\"Developer ID Application:") && index($0, team) {print $2; exit}')
fi
if [ -n "${DEVELOPMENT_IDENTITY:-}" ]; then
  DEVELOPMENT_HASH=$(echo "$IDENTITIES" | awk -v name="\"$DEVELOPMENT_IDENTITY\"" 'index($0, name) {print $2; exit}')
fi
if [ -n "$DEVELOPER_ID_HASH" ]; then
  SIGNING_HASH="$DEVELOPER_ID_HASH"
  echo "Signing with Developer ID ($SIGNING_TEAM_ID)"
  codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$SIGNING_HASH" "$APP"
elif [ -n "$DEVELOPMENT_HASH" ]; then
  SIGNING_HASH="$DEVELOPMENT_HASH"
  echo "Signing as $DEVELOPMENT_IDENTITY (this Mac only; not notarizable)"
  codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$SIGNING_HASH" "$APP"
else
  SIGNING_HASH=""
  echo "note: no signing identity configured (see signing.local.example), signing ad-hoc"
  codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
  pkill -x Finance 2>/dev/null || true
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Finance.app"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/Finance.app"
  echo "Installed to ~/Applications/Finance.app"
fi

if [ "${1:-}" = "dmg" ]; then
  VERSION=$(defaults read "$PWD/Resources/Info.plist" CFBundleShortVersionString)
  DMG="dist/Finance-$VERSION.dmg"
  STAGING="dist/dmg-staging"
  rm -rf "$STAGING" "$DMG"
  mkdir -p "$STAGING"
  cp -R "$APP" "$STAGING/"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "Finance $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
  rm -rf "$STAGING"
  if [ -n "$DEVELOPER_ID_HASH" ]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID_HASH" "$DMG"
    # Credentials live in the Keychain: xcrun notarytool store-credentials "$NOTARY_PROFILE" ...
    NOTARY_PROFILE="${NOTARY_PROFILE:-finance}"
    if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
      echo "Notarizing (usually a few minutes)…"
      xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
      xcrun stapler staple "$DMG"
      spctl -a -t open --context context:primary-signature -vv "$DMG"
    else
      echo "warning: notary profile '$NOTARY_PROFILE' not found, DMG is signed but not notarized"
    fi
  elif [ -n "$SIGNING_HASH" ]; then
    codesign --force --timestamp=none --sign "$SIGNING_HASH" "$DMG"
    echo "warning: no Developer ID certificate: other Macs will need Privacy & Security → Open Anyway"
  fi
  hdiutil verify "$DMG" >/dev/null
  (cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
  # No in-app updater yet (see README): the DMG is not signed with a release key.
  echo "Built $DMG ($(du -h "$DMG" | cut -f1)), checksum in $DMG.sha256"
fi
