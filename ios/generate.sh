#!/usr/bin/env bash
# Generates FinanceiOS.xcodeproj (git-ignored) from project.yml. Needs xcodegen (brew install xcodegen).
# For device builds, SIGNING_TEAM_ID in ../signing.local (git-ignored, see signing.local.example)
# becomes DEVELOPMENT_TEAM in Signing.local.xcconfig (also git-ignored). Simulator builds need no team.
set -euo pipefail
cd "$(dirname "$0")"

TEAM_ID=""
if [ -f ../signing.local ]; then
  # Read as a KEY="value" line, never run as shell.
  TEAM_ID=$(grep -E '^SIGNING_TEAM_ID=' ../signing.local | tail -n 1 | cut -d= -f2- | tr -d '"' || true)
fi
if [ -n "$TEAM_ID" ]; then
  if ! [[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "error: SIGNING_TEAM_ID in ../signing.local isn't a 10-character team id" >&2
    exit 1
  fi
  printf '// Written by generate.sh from ../signing.local. Do not commit.\nDEVELOPMENT_TEAM = %s\n' "$TEAM_ID" > Signing.local.xcconfig
  echo "Device builds sign with team $TEAM_ID"
else
  rm -f Signing.local.xcconfig
  echo "note: no SIGNING_TEAM_ID in ../signing.local: simulator builds only"
fi

xcodegen generate --spec project.yml
