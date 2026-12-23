#!/bin/bash
# How long after its start can iFind search the newest texts, and all of them? In the test build, without a window.
# Usage: mac/e2e/start-times.sh FIXTURE_DIR [iFind.app] [slow]   FIXTURE_DIR: python3 fixtures/make_fixture.py DIR --filler 170000
# slow: iFind and its page run at the lowest priority, on the slow cores of an Apple chip. That stands for an old Mac, on a Mac with nothing else to do.
# IFIND_UNITS=cpu: without the Neural Engine, as in the first minutes after an install and on every Mac with a chip of Intel.
set -euo pipefail
cd "$(dirname "$0")/../.."
FIX="$(cd "${1:?fixture dir}" && pwd)"; . mac/e2e/app.sh "${2:-}"; WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT; RUN=()
echo '[{"wait": "window.__loadMs > 0", "timeout": 100}, {"expect": "window.__errors.length === 0", "name": "start", "detail": "JSON.stringify([performance.timeOrigin, window.__firstMs ?? window.__loadMs, window.__loadMs, window.__test.size()])"}]' > "$WORK/steps.json"
if [ "${3:-}" = slow ]; then RUN=(/usr/sbin/taskpolicy -c background); (for _ in $(seq 200); do
  page=$(launchctl print "pid/$(pgrep -f "$WORK/out" | head -1)" 2>/dev/null | awk '/com.apple.WebKit.WebContent/ && $1 ~ /^[1-9][0-9]*$/ {print $1; exit}'); [ -z "$page" ] || { /usr/sbin/taskpolicy -b -p "$page"; break; }; sleep 0.02; done) & fi
at=$(python3 -c 'import time; print(time.time() * 1000)')
IFIND_STORE="$WORK/insides.db" IFIND_CHAT_DB="$FIX/chat.db" IFIND_ADDRESSBOOK="$FIX/AddressBook" ${RUN[@]+"${RUN[@]}"} "$APP/Contents/MacOS/iFind" --e2e "$WORK/steps.json" --out "$WORK/out" >/dev/null 2>&1
python3 -I -c 'import json, os, sys; o, first, all_, n = json.loads(json.load(open(sys.argv[1]))["results"][0]["detail"]); s = float(sys.argv[2]); print(f"{n} texts, load {os.getloadavg()[0]:.0f}{sys.argv[3]}: the newest after {(o + first - s) / 1000:.1f} s, all after {(o + all_ - s) / 1000:.1f} s")' "$WORK/out/report.json" "$at" "${3:+, on the slow cores}"
