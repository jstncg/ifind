#!/bin/bash
# Uses iFind beside the stand-in on every path, with a build of iFind on made-up data. PART=edges drags the edges of iFind instead, PART=popups opens dialogs in front of Messages,
# PART=crash ends the program of the page and lets the one that draws for it hang, PART=pointer moves the real pointer, PART=give copies and drags with it, PART=room opens Messages where iFind has too little room. SECOND="1280 800" adds a display of that size, which is not there.
# Usage: [PART=edges] mac/e2e/live/run-use.sh OUT_DIR [iFind.app]
set -euo pipefail
cd "$(dirname "$0")/../../.."
OUT="${1:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"
. mac/e2e/app.sh "${2:-}"; APP="$(cd "$APP" && pwd)"
LIVE="$PWD/mac/build/live"; [ -d "$LIVE/Standin.app" ] || bash mac/e2e/live/apps.sh
FIX="$PWD/fixtures/out/people"; [ -f "$FIX/chat.db" ] || python3 fixtures/make_fixture.py "$FIX" --people --filler 2000
[ "${PART:-}" != give ] || { FIX="$PWD/fixtures/out/give"; python3 fixtures/make_fixture.py "$FIX" --people --media --filler 1500 >/dev/null; }
quit() { [ -z "${DISPLAY2:-}" ] || kill "$DISPLAY2" 2>/dev/null || true; pkill -f "$LIVE/Standin.app" || true; pkill -f "$LIVE/Other.app" || true; pkill -f "^$APP/Contents/MacOS/iFind" || true; end_turn; }
. mac/e2e/live/turn.sh
pkill -f "^$APP/Contents/MacOS/iFind" || true # one that a broken run left behind would stand beside the same window
trap quit EXIT
[ -z "${SECOND:-}" ] || { "$LIVE/display" 300 $SECOND & DISPLAY2=$!; sleep 2; }
open -n -a "$LIVE/Standin.app" --args 620 220 800 600; open -n -a "$LIVE/Other.app" --args 150 120 1400 860; sleep 1.5
rm -f "$OUT/switch.log"
# In the background, as after an update and at login. IFIND_UNITS: else a second iFind prepares the model, and the test takes that one for this.
open -g -n -a "$APP" --env IFIND_UNITS=cpu --env IFIND_MESSAGES_APP=co.ryulabs.ifind.test.standin --env IFIND_SWITCH_LOG="$OUT/switch.log" --env IFIND_CHAT_DB="$FIX/chat.db" --env IFIND_ADDRESSBOOK="$FIX/AddressBook" --env IFIND_STORE="$FIX/insides.db" --args --quiet
sleep 4; FIND="$(pgrep -n -f "^$APP/Contents/MacOS/iFind")"
"$LIVE/${PART:-use}" "$FIND" "$LIVE/Standin.app" "$LIVE/Other.app" "$OUT"
