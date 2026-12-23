#!/bin/bash
# What iFind keeps, and where (SECURITY.md, "What iFind keeps"). The test build reads made-up chats with words in them that stand nowhere else on this Mac: in a text, a name, a document and a search.
# Afterwards they may stand in the folder of iFind and nowhere else: in no log, no setting, no cache and no temporary file. And the chats and contacts are the same as before, byte for byte.
# Usage: mac/e2e/keeps.sh iFind.app TESTS.app     the app that people run, and the same one built for tests (mac/build.sh --tests). Shows no window. About 40 seconds.
set -uo pipefail
cd "$(dirname "$0")/../.."
APP="${1:-mac/build/iFind.app}" TESTS="${2:-mac/build/tests/iFind.app}" bad=0
for a in "$APP" "$TESTS"; do [ -x "$a/Contents/MacOS/iFind" ] || { echo "no app at $a"; exit 2; }; done
mkdir -p fixtures/out; work="$(cd "$(mktemp -d fixtures/out/keeps.XXXXXX)" && pwd -P)"; trap 'rm -rf "$work"' EXIT
is() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: got [$2], not [$3]"; bad=1; fi; }
word() { python3 -c 'import random; print("q" + "".join(random.choices("bcdfghjklmnpqrstvwxz", k=17)))'; } # letters that nobody writes, new each time
TEXT=$(word) NAME=$(word) PAPER=$(word) SEARCH=$(word) GIVEN=$(word) HERE=$(word)
temp="$(getconf DARWIN_USER_TEMP_DIR)" id=co.ryulabs.ifind.tests

python3 fixtures/make_fixture.py "$work/chats" --media --filler 200 >/dev/null
echo "the paper says $PAPER" > "$work/chats/Attachments/paper.txt"; echo "somebody takes this out: $GIVEN" > "$work/chats/Attachments/given.txt"
xattr -w com.apple.quarantine "0081;00000000;Messages;" "$work/chats/Attachments/given.txt" # the mark that macOS puts on what comes from others
sqlite3 "$work/chats/chat.db" "UPDATE message SET text = 'dinner at $TEXT', attributedBody = NULL WHERE ROWID = (SELECT max(message_id) FROM chat_message_join);
  INSERT INTO attachment (guid, filename, mime_type, transfer_name, total_bytes) VALUES ('KEEPS-1', '$work/chats/Attachments/paper.txt', 'text/plain', 'paper.txt', 40), ('KEEPS-2', '$work/chats/Attachments/given.txt', 'text/plain', 'given.txt', 40);
  INSERT INTO message_attachment_join SELECT (SELECT max(message_id) FROM chat_message_join), ROWID FROM attachment WHERE guid LIKE 'KEEPS-%';"
sqlite3 "$work/chats/AddressBook/AddressBook-v22.abcddb" "UPDATE ZABCDRECORD SET ZLASTNAME = '$NAME' WHERE Z_PK = (SELECT min(Z_PK) FROM ZABCDRECORD);"
given=$(sqlite3 "$work/chats/chat.db" "SELECT ROWID FROM attachment WHERE guid = 'KEEPS-2'") pdf=$(sqlite3 "$work/chats/chat.db" "SELECT min(ROWID) FROM attachment WHERE mime_type = 'application/pdf'")
all() { find "$work/chats" -type f -exec shasum {} + | LC_ALL=C sort; }; was="$(all)"
cat > "$work/steps.json" <<JSON
[{"wait": "window.__test && window.__loadMs > 0", "timeout": 60}, {"readAll": true}, {"type": "$SEARCH"}, {"sleep": 0.5}, {"type": "$TEXT"}, {"sleep": 1}, {"expect": "window.__test.results().some((r) => r.text.includes('$TEXT'))", "name": "it finds the text by its word"},
 {"js": "window.__test.tabs('files')"}, {"sleep": 1.5}, {"js": "[['openFile', $pdf], ['copyFile', $given]].map(([kind, id]) => window.webkit.messageHandlers.ifind.postMessage({ kind, id })).length"}, {"sleep": 1}]
JSON
run() { # STEPS [STORE CHATS]
  local store="$work/${2:-store}" chats="$work/${3:-chats}"
  IFIND_UNITS=cpu IFIND_STORE="$store/insides.db" IFIND_CHAT_DB="$chats/chat.db" IFIND_ADDRESSBOOK="$chats/AddressBook" sandbox-exec -p '(version 1)(allow default)(deny lsopen)(deny appleevent-send)' \
    "$TESTS/Contents/MacOS/iFind" --e2e "$work/$1.json" --out "$store/out" > "$store.said" 2>/dev/null; echo "$? $(tail -1 "$store.said")"
}
touch "$work/start"; since="$(date '+%Y-%m-%d %H:%M:%S')"; logger "iFind test $HERE"
mkdir "$work/store"
is "the run came to its end" "$(run steps)" "0 e2e: 1 passed, 0 failed"

is "it only reads: chats, files and contacts are the same, byte for byte" "$(diff <(echo "$was") <(all | grep -vE 'chat\.db-(shm|wal)$|abcddb-(shm|wal)$') | grep -c '^[<>]')" 0
is "what it read inside a document lies in its store" "$(cat "$work"/store/insides.db* | grep -ac "$PAPER" | sed 's/^[1-9][0-9]*$/yes/')" yes
is "that is for this user only" "$(stat -f %Lp "$work"/store/insides.db* | sort -u)" 600
is "and stays out of the backups" "$(xattr -p com.apple.metadata:com_apple_backup_excludeItem "$work/store" 2>/dev/null | grep -ac com.apple.backupd)" 1

# Where else a program can leave something. The words in there, as macOS writes them: in UTF-8 or in UTF-16.
cat > "$work/look.py" <<'PY'
import os, sys
start, words, places, work = os.stat(sys.argv[1]).st_mtime, sys.argv[2].split(), sys.argv[3:], os.path.dirname(sys.argv[1])
for place in places:
    for folder, inner, files in [("", [], [place])] if os.path.isfile(place) else os.walk(place, onerror=lambda e: None):
        inner[:] = [d for d in inner if os.path.realpath(os.path.join(folder, d)) != work] # not the made-up files of this test itself, when this repository lies in the temporary folder
        for name in files:
            path = os.path.join(folder, name)
            try:
                if os.lstat(path).st_ctime < start - 1 or not os.path.isfile(path): continue # a copy has the date of the original, and a change time of its own
                data = open(path, "rb").read(200_000_000)
            except OSError: continue
            if any(w.encode() in data or w.encode("utf-16-le") in data for w in words): print(path)
PY
look() { python3 -I "$work/look.py" "$work/start" "$@"; }
is "the search for these words finds one that is there" "$(look "$PAPER" "$work/chats/Attachments" | wc -l | tr -d ' ')" 1
defaults export $id "$work/settings.plist" 2>/dev/null; plutil -convert xml1 "$work/settings.plist" 2>/dev/null
is "none of them in its settings, caches or temporary files" "$(look "$TEXT $NAME $PAPER $SEARCH" "$work/settings.plist" ~/Library/{Caches,HTTPStorages,WebKit,"Saved Application State","Application Support",Logs}/*"$id"* "$(getconf DARWIN_USER_CACHE_DIR)$id" "$temp")" ""
mine="$(look "$GIVEN" "$temp")"
is "a file that somebody takes out lies in the temporary folder once" "$(grep -c . <<< "$mine") $(basename "$mine")" "1 given.txt"
is "in a folder for this user only, and it keeps the mark of a download" "$(stat -f %Lp "$(dirname "$mine")") $(xattr -p com.apple.quarantine "$mine" 2>/dev/null | cut -d';' -f3)" "700 Messages"
rm -rf "$(dirname "${mine:-$work/none/x}")"

# The log of the system, of all programs since the start: also of the ones that draw the page.
log show --start "$since" --info --debug --style compact --predicate "process != 'log' AND (eventMessage CONTAINS '$HERE' OR eventMessage CONTAINS '$TEXT' OR eventMessage CONTAINS '$NAME' OR eventMessage CONTAINS '$PAPER' OR eventMessage CONTAINS '$SEARCH')" > "$work/log" 2>/dev/null
if grep -q "$HERE" "$work/log"; then is "none of them in the log of the system" "$(grep -E "$TEXT|$NAME|$PAPER|$SEARCH" "$work/log" | cut -c1-160)" ""; else echo "SKIP  the log of the system: this user may not read it"; fi
# What somebody deletes in Messages, or takes back. Messages takes a deleted text out of its chat at once, and keeps its row for some weeks. A text that was taken back keeps its row, without words.
ask() { sqlite3 "$work/${2:-store}/insides.db" "$1"; }; numbers=$(ask "SELECT name FROM sqlite_master WHERE name LIKE 'meaning_%'")
count() { ask "SELECT (SELECT count(*) FROM $numbers), (SELECT count(*) FROM inside)" "${1:-store}"; }; both() { ask "SELECT (SELECT count(*) FROM $numbers WHERE guid IN ('$deleted', '$unsent')), (SELECT count(*) FROM inside WHERE key LIKE 'KEEPS-%')"; }
later() { local t; for t in missed_meaning missed_inside; do ask "UPDATE $t SET at = at - ${2:-90000} WHERE key != ' looks'; UPDATE $t SET at = at + ${3:-0} WHERE key = ' looks'" "${1:-store}"; done; } # a day goes by, or so many seconds and looks
echo '[{"wait": "!!window.__test", "timeout": 60}, {"readAll": true}, {"expect": "true", "name": "read"}]' > "$work/again.json"; ended="0 e2e: 1 passed, 0 failed" before=$(count)
# First the database of Messages on a new Mac: iCloud fills it for days, and the rows can be there before their chats. Nothing of that is deleted, and a photo that is only in iCloud could not be read again.
filling() { # NAME SQL [SQL]: the database is like that, a day goes by, and then it is like that
  cp -R "$work/chats" "$work/$1.chats"; cp -R "$work/store" "$work/$1"; sqlite3 "$work/$1.chats/chat.db" "CREATE TABLE away AS SELECT * FROM chat_message_join; $2"; local one two
  one=$(run again "$1" "$1.chats"); later "$1"; sqlite3 "$work/$1.chats/chat.db" "${3:-}"; two=$(run again "$1" "$1.chats"); echo "$one, $two, $(count "$1")" > "$work/$1.result"
}
filling empty "DELETE FROM chat_message_join; DELETE FROM message_attachment_join; DELETE FROM attachment; DELETE FROM message" & A=$!
filling chatless "DELETE FROM chat_message_join" & B=$!
filling partly "DELETE FROM chat_message_join WHERE message_id % 3 = 0" "INSERT INTO chat_message_join SELECT * FROM away WHERE message_id % 6 = 0" & C=$!
filling paused "DELETE FROM chat_message_join WHERE message_id % 3 = 0" & D=$!
filling few "DELETE FROM chat_message_join WHERE message_id % 30 = 0" "INSERT INTO chat_message_join SELECT * FROM away WHERE message_id % 60 = 0" & E=$!
wait $A $B $C $D $E
later few; is "nor when only a few are missing, some come, and then iCloud rests for a day" "$(run again few few.chats), $(count few)" "$ended, $before"
few=$(ask "SELECT (SELECT count(*) FROM missed_meaning WHERE key NOT LIKE ' %'), (SELECT count(*) FROM missed_inside WHERE key NOT LIKE ' %')" few)
later few 2700000 -1; is "nor a month after some came back, when it has not looked on ten days since then" "$(run again few few.chats), $(count few), $([ "${few%|*}" -gt 0 ] && echo "some are missing")" "$ended, $before, some are missing"
later few 90000 10; later few 2700000; is "nor after ten looks, when the Mac was off for a month then" "$(run again few few.chats), $(count few)" "$ended, $before"
later few 90000 10; is "but after ten looks without such a pause they go" "$(run again few few.chats), $(count few)" "$ended, $((${before%|*} - ${few%|*}))|$((${before#*|} - ${few#*|}))"
one=$(ask "SELECT guid FROM $numbers ORDER BY guid LIMIT 1" few); sqlite3 "$work/few.chats/chat.db" "DELETE FROM chat_message_join WHERE message_id = (SELECT ROWID FROM message WHERE guid = '$one')"; later few 1800000; run again few few.chats >/dev/null; later few
is "and then all is as before: what somebody deletes goes after a day, also when the Mac was off for three weeks before" "$(run again few few.chats), $(ask "SELECT count(*) FROM $numbers WHERE guid = '$one'" few)" "$ended, 0"
is "a new database of Messages, without any rows: iFind keeps all that it has" "$(cat "$work/empty.result")" "$ended, $ended, $before"
is "nor does it lose anything while the rows are there and their chats are not" "$(cat "$work/chatless.result")" "$ended, $ended, $before"
is "nor while a third is still missing, and more of it comes a day later" "$(cat "$work/partly.result")" "$ended, $ended, $before"
is "nor while a third is missing and iCloud rests for a day" "$(cat "$work/paused.result")" "$ended, $ended, $before"
later paused 90000; ask "INSERT INTO inside (kind, key, guid, tries) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000) SELECT 'file', 'KEEPS-NEW-' || i, 'x', 0 FROM n" paused
sqlite3 "$work/paused.chats/chat.db" "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000) INSERT INTO attachment (guid) SELECT 'KEEPS-NEW-' || i FROM n; INSERT INTO message_attachment_join SELECT (SELECT min(message_id) FROM chat_message_join), ROWID FROM attachment WHERE guid LIKE 'KEEPS-NEW-%'"
is "nor when so much is new since then that the missing ones are few" "$(run again paused paused.chats), $(count paused)" "$ended, ${before%|*}|$((${before#*|} + 2000))"
later chatless 2600000 20; is "nor when the Mac was off for a month after many days of use, and looks for the first time" "$(run again chatless chatless.chats), $(count chatless)" "$ended, $before"
ask "DELETE FROM missed_meaning WHERE key NOT LIKE ' %'; DELETE FROM missed_inside WHERE key NOT LIKE ' %'" chatless; later chatless 90000 20; run again chatless chatless.chats >/dev/null; later chatless 2500000; run again chatless chatless.chats >/dev/null; later chatless 180000 # one look, 29 days without any, and two more
is "nor do the looks of ordinary days before count" "$(run again chatless chatless.chats), $(count chatless)" "$ended, $before"
later chatless 0 10; is "but after a month with ten looks, and none of it is back, all of it goes: somebody has deleted it" "$(run again chatless chatless.chats), $(count chatless)" "$ended, 0|0"
deleted=$(sqlite3 "$work/chats/chat.db" "SELECT guid FROM message WHERE ROWID = (SELECT max(message_id) FROM chat_message_join)")
unsent=$(ask "SELECT guid FROM $numbers WHERE guid != '$deleted' ORDER BY guid LIMIT 1"); there=$(both)
sqlite3 "$work/chats/chat.db" "DELETE FROM chat_message_join WHERE message_id = (SELECT max(message_id) FROM chat_message_join); UPDATE message SET text = NULL, attributedBody = NULL WHERE guid = '$unsent';"
is "somebody deletes one text and takes one back, and iFind starts: one look proves nothing yet" "$(run again), $there, $(both), $(count)" "$ended, 2|2, 2|2, $before"
later; is "a day later both are gone from its store, with the words inside the file, and all else is there" "$(run again), $(both), $(count)" "$ended, 0|0, $(awk -F'|' '{print $1 - 2 "|" $2 - 2}' <<< "$before")"
# Somebody edits a text while iFind runs, and unsends another one.
edited=$(ask "SELECT guid FROM $numbers ORDER BY guid LIMIT 1") taken=$(ask "SELECT guid FROM $numbers ORDER BY guid LIMIT 1 OFFSET 1"); print() { ask "SELECT hex(v) FROM $numbers WHERE guid = '$edited'" | shasum | cut -c1-12; }; old=$(print)
cat > "$work/edit.json" <<JSON
[{"wait": "!!window.__test", "timeout": 60}, {"readAll": true}, {"sql": "UPDATE message SET text = 'the piano teacher moved to Lisbon', date_edited = 7 WHERE guid = '$edited'; UPDATE message SET text = NULL, attributedBody = NULL, date_edited = 8 WHERE guid = '$taken';"}, {"readAll": true}, {"expect": "true", "name": "read"}]
JSON
is "an edited text gets new numbers at once, and an unsent one loses them at once" "$(run edit), $([ "$old" != "$(print)" ] && echo new), $(ask "SELECT group_concat(guid) FROM $numbers WHERE guid IN ('$edited', '$taken')"), $(count)" "$ended, new, $edited, $(awk -F'|' '{print $1 - 3 "|" $2 - 2}' <<< "$before")"
edits() { ask "SELECT group_concat(guid) FROM (SELECT guid FROM edits WHERE guid IN ('$edited', '$taken') ORDER BY guid = '$taken')"; }; sqlite3 "$work/chats/chat.db" "UPDATE message SET text = 'the piano teacher moved to Porto', date_edited = 9 WHERE guid = '$edited'"
is "edited once more while iFind is off: only the time of that edit stays, and of the unsent one nothing" "$(run again), $(edits), $(ask "SELECT max(at) FROM edits WHERE guid = '$edited'")" "$ended, $edited, 9"
sqlite3 "$work/chats/chat.db" "DELETE FROM chat_message_join WHERE message_id = (SELECT ROWID FROM message WHERE guid = '$edited')"; one=$(run again); there=$(edits); later
is "and that goes with the text, when somebody deletes it" "$one, $there, $(run again), $(edits), $(ask "SELECT count(*) FROM $numbers WHERE guid = '$edited'")" "$ended, $edited, $ended, , 0"
is "also from the file itself" "$(cat "$work"/store/insides.db* | grep -ac "$PAPER")" 0
is "the app that people run cannot write a log" "$(nm -u "$APP/Contents/MacOS/iFind" | grep -E '_NSLog|_os_log|_syslog|_asl_|_vprintf|_printf|_puts$|\$ss5print|\$ss10debugPrint|\$ss4dump')" ""
is "and has no last words, which macOS would put into a crash report" "$(grep -nE 'fatalError|preconditionFailure|try!|NSException' mac/*.swift)" ""

[ $bad = 0 ] && echo "keeps: only in its own folder" || echo "keeps: FAILED"
exit $bad
