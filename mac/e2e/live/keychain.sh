#!/bin/bash
# The real login keychain, with the very code of mac/Keys.swift that people run, in a small program with an id of its own and a made-up key. The test build of iFind keeps keys in memory, so only this shows
# what macOS does. For a Mac that nobody uses: one line lets another program ask for the key, and macOS asks about that on the screen for five seconds.
# Usage: IFIND_SIGN="<identity>" mac/e2e/live/keychain.sh     Without a certificate macOS takes each build for another program, so there is nothing to test.
set -euo pipefail
cd "$(dirname "$0")/../../.."
ID="${IFIND_SIGN:-$(security find-identity -p codesigning -v | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')}"; [ -n "$ID" ] && [ "$ID" != - ] || { echo "this needs a certificate"; exit 2; }
W="$(cd "$(mktemp -d)" && pwd -P)"; NAME=co.ryulabs.ifind.keychain-test bad=0; trap '"$W/one.app/Contents/MacOS/t" remove "$W/store" >/dev/null 2>&1 || true; rm -rf "$W"' EXIT
is() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: got [$2], not [$3]"; bad=1; fi; }
cat > "$W/main.swift" <<'SWIFT'
import AppKit
import WebKit
func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }
enum Insides { // the store of iFind, here a file
    static let file = URL(fileURLWithPath: CommandLine.arguments[2])
    static func kept() -> [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:] }
    static func keep(_ new: [String: String], now: Bool = false) { try! JSONEncoder().encode(kept().merging(new) { $1 }).write(to: file) }
}
final class Ask { static let shared = Ask(); func escape() {} }
switch CommandLine.arguments[1] {
case "store": print(Keys.store(Key(typed: "made-up-key-of-nobody"), "mistral"))
case "read": switch Keys.read("mistral") { case .key(let key): print(String(decoding: key.bytes, as: UTF8.self)); case .gone: print("gone"); case .no: print("no") }
case "gone": print(Keys.isGone("mistral"))
default: Keys.remove(); print("removed")
}
SWIFT
app() { # NAME: a program of the same maker, with other code each time and at another place, as after an update that brings a new name
  mkdir -p "$W/$1.app/Contents/MacOS"; (cat "$W/main.swift"; echo "let version = \"$1\"; if version.isEmpty { print(version) }") > "$W/$1.swift"; mkdir "$W/$1"; cp "$W/$1.swift" "$W/$1/main.swift"
  swiftc -target arm64-apple-macosx26.0 mac/Keys.swift "$W/$1/main.swift" -o "$W/$1.app/Contents/MacOS/t" 2>/dev/null
  echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>$NAME</string><key>CFBundleExecutable</key><string>t</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>" > "$W/$1.app/Contents/Info.plist"
  codesign --force --options runtime --sign "$ID" "$W/$1.app" 2>/dev/null
}
app one & app two & wait
run() { perl -e 'alarm 5; exec @ARGV' "$W/$1.app/Contents/MacOS/t" "$2" "${3:-$W/store}" 2>/dev/null || echo "no answer in 5 seconds"; } # macOS asks on the screen when it waits
is "a key goes into the keychain" "$(run one store)" true
is "and comes back" "$(run one read)" made-up-key-of-nobody
is "after an update too, and macOS asks nothing" "$(run two read)" made-up-key-of-nobody
is "a second key takes the place of the first" "$(run two store) $(run one read)" "true made-up-key-of-nobody"
is "it stands there once" "$(security dump-keychain 2>/dev/null | grep -c "\"svce\"<blob>=\"$NAME\"")" 1
is "it is not in iCloud" "$(security find-generic-password -s "$NAME" 2>&1 | grep -c login.keychain)" 1
is "without the store of iFind nobody can open it" "$(run one read "$W/nothing")" no
is "another program does not get it without a question of macOS" "$(perl -e 'alarm 5; exec @ARGV' security find-generic-password -s "$NAME" -w 2>/dev/null || echo "no answer")" "no answer"
is "Remove takes it out, also the one that the program before put there" "$(run one store) $(run two remove) $(run one gone) $(run one read)" "true removed true gone"
exit $bad
