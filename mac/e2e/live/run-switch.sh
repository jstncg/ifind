#!/bin/bash
# Measures the switch into and away from the stand-in with a build of iFind on made-up data.
# Usage: mac/e2e/live/run-switch.sh OUT_DIR [iFind.app] [ROUNDS] [--tab]
set -euo pipefail
cd "$(dirname "$0")/../../.."
OUT="${1:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"
ROUNDS="${3:-12}"
. mac/e2e/app.sh "${2:-}"
LIVE="$PWD/mac/build/live"; [ -d "$LIVE/Standin.app" ] || bash mac/e2e/live/apps.sh
FIX="$PWD/fixtures/out/people"; [ -f "$FIX/chat.db" ] || python3 fixtures/make_fixture.py "$FIX" --people --filler 2000
quit() { pkill -f "$LIVE/Standin.app" || true; pkill -f "$LIVE/Other.app" || true; [ -z "${FIND:-}" ] || kill "$FIND" 2>/dev/null || true; end_turn; }
. mac/e2e/live/turn.sh
trap quit EXIT
open -n -a "$LIVE/Standin.app" --args 620 220 800 600; open -n -a "$LIVE/Other.app" --args 150 120 1400 860; sleep 1.5
rm -f "$OUT/switch.log"
IFIND_MESSAGES_APP=co.ryulabs.ifind.test.standin IFIND_SWITCH_LOG="$OUT/switch.log" IFIND_CHAT_DB="$FIX/chat.db" IFIND_ADDRESSBOOK="$FIX/AddressBook" "$APP/Contents/MacOS/iFind" >/dev/null 2>&1 & FIND=$!
sleep 4
"$LIVE/switch" "$FIND" "$LIVE/Standin.app" "$LIVE/Other.app" "$ROUNDS" "$OUT/switch.json" ${4:-}
