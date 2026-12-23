#!/bin/bash
# The real open panel of macOS, as iFind shows it from macOS 27.3 on, over a made-up folder "Messages" that is locked (chmod, in place of macOS). Shows windows for about 10 seconds.
# It opens the panel and closes it. AppKit lets no program press "Allow This Folder", and no other program sees what is in the panel: that takes a person, or a virtual Mac.
# It starts only when nobody has touched this Mac for 10 minutes. WAIT=1 waits for that.
# Usage: mac/e2e/live/access.sh OUT_DIR [iFind.app]
set -euo pipefail
cd "$(dirname "$0")/../../.."
OUT="${1:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"
. mac/e2e/app.sh "${2:-}"; APP="$(cd "$APP" && pwd)"
LIVE="$PWD/mac/build/live"; mkdir -p "$LIVE"; swiftc -O -o "$LIVE/tell" mac/e2e/live/tell.swift
FIX="$PWD/fixtures/out/live-access/Messages"; mkdir -p "$FIX"; chmod 755 "$FIX"
python3 fixtures/make_fixture.py "$FIX" --filler 300 >/dev/null; rm -rf "$FIX/../AddressBook"; mv "$FIX/AddressBook" "$FIX/.."; rm -f "$FIX/.."/store.db*
idle() { echo $(( $(ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print $NF; exit}') / 1000000000 )); }
until [ "$(idle)" -ge 600 ]; do [ -n "${WAIT:-}" ] || { echo "somebody used this Mac in the last 10 minutes"; exit 3; }; sleep 15; done
quit() { pkill -f "^$APP/Contents/MacOS/iFind" || true; chmod 755 "$FIX"; end_turn; }
. mac/e2e/live/turn.sh
trap quit EXIT
tell() { "$LIVE/tell" ifind "$1"; }
defaults delete co.ryulabs.ifind.tests access 2>/dev/null || true # as at the first start
chmod 000 "$FIX"
open -n -a "$APP" --env IFIND_MACOS=27.3 --env IFIND_MESSAGES_APP=co.ryulabs.ifind.test.standin --env IFIND_CHAT_DB="$FIX/chat.db" --env IFIND_ADDRESSBOOK="$FIX/../AddressBook" --env IFIND_STORE="$FIX/../store.db"
sleep 4
AT=$(tell "js (r => [r.left + r.width / 2, r.top + r.height / 2].join(' '))(document.querySelector('#gate [data-way=folder] .primary').getBoundingClientRect())")
tell state > "$OUT/before.json"; tell "click $AT"; sleep 3
tell panel > "$OUT/panel.json"; tell "shot $OUT/page.png" > /dev/null; tell state > "$OUT/during.json"
tell cancel; sleep 2
tell state > "$OUT/after.json"
python3 - "$OUT" "$(chmod 755 "$FIX"; cd "$FIX" && pwd -P)" <<'PY'
import json, os, sys
out, folder = sys.argv[1:3]
before, during, after, panel = [json.load(open(f"{out}/{n}.json")) for n in ("before", "during", "after", "panel")]
(x, _, w, _), (px, _, pw, _) = during["frame"], panel["frame"]
failed = 0
def check(name, ok, detail=""):
    global failed
    failed += not ok
    print("PASS " if ok else "FAIL ", name, "" if ok else detail)
check("the panel of macOS is there, in the Messages folder, with the button that the page names", panel["visible"] and os.path.realpath(panel["at"]) == folder and panel["button"] == "Allow This Folder", panel)
check("it lies over iFind", panel["above"], panel)
check("the welcome steps aside for it, a note at that window says what to click", not during["visible"], [during["frame"], panel["frame"]])
check("you close it: iFind is back in its place, with the keyboard", after["visible"] and after["key"] and after["frame"] == before["frame"], [before["frame"], after["frame"], after["key"]])
sys.exit(failed > 0)
PY
