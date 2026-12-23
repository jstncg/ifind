#!/bin/bash
# What can happen to the chats while iFind runs, for mac/e2e/states.json. It touches only the made-up chats of that part, which run.sh put into fixtures/out/run-states.
# Usage: mac/e2e/states.sh lock|damage|remove|empty|back
set -euo pipefail
cd "$(dirname "$0")/../../fixtures/out"; [ -d run-states ] || { echo "no made-up chats in $PWD/run-states"; exit 1; }
wipe() { rm -f run-states/chat.db run-states/chat.db-wal run-states/chat.db-shm; }
case "$1" in
  lock) cp run-states/chat.db run-states/good.db; chmod 000 run-states; (sleep 16; chmod 755 run-states) > /dev/null 2>&1 & ;; # as macOS does it: the folder is there, and nobody may look into it. It opens again by itself
  damage) wipe; head -c 8000 /dev/zero | tr '\0' x > run-states/chat.db ;;
  remove) wipe ;;
  empty) wipe; sqlite3 run-states/good.db .schema | grep -v sqlite_sequence | sqlite3 run-states/chat.db ;;
  back) wipe; cp run-states/good.db run-states/chat.db ;;
  *) exit 64 ;;
esac
