#!/bin/bash
# Signs a new iFind.dmg for the updates, with the key in the keychain of this Mac. Prints two attributes for the <enclosure> of the appcast: sparkle:edSignature="…" length="…"
# Usage: mac/key/sign.sh iFind.dmg        mac/key/sign.sh --public: our public half, for PUBLIC in build.sh        mac/key/sign.sh --make: once, on one Mac
# The program is built anew when it changes, always with the same name and certificate: so macOS knows it, and asks nobody.
set -euo pipefail
FILE=""; case "${1:-}" in --make | --public) DO="${1#--}" ;; ?*) DO=sign FILE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) sed -n '2,3p' "$0"; exit 2 ;; esac
cd "$(dirname "$0")"; TOOL="$HOME/Library/Caches/co.ryulabs.ifind.build/key-$(shasum key.swift | cut -c1-12)"
WHO="$(security find-identity -p codesigning -v | awk -F'"' '/Developer ID Application/ {print $2; exit}')"; [ -n "$WHO" ] || { echo "This needs the Developer ID certificate." >&2; exit 1; }
[ -x "$TOOL" ] || { mkdir -p "${TOOL%/*}"; swiftc -O -target arm64-apple-macosx26.0 key.swift -o "$TOOL.new"; codesign --force --options runtime --identifier co.ryulabs.ifind.key --sign "$WHO" "$TOOL.new" 2>/dev/null; mv "$TOOL.new" "$TOOL"; }
OURS="$(sed -n 's/^FEED=.* PUBLIC=\([^ ]*\) .*/\1/p' ../build.sh)" # what every iFind knows. Signed with another key, a new version would be refused by all of them
case "$DO" in
  make) [ -z "$OURS" ] || { echo "build.sh has a public key already. With a new one, everybody who has iFind today would refuse each new version." >&2; exit 1; } ;;
  sign) [ "$("$TOOL" public)" = "$OURS" ] || { echo "The key on this Mac is not the one in build.sh." >&2; exit 1; } ;;
esac
exec "$TOOL" "$DO" ${FILE:+"$FILE"}
