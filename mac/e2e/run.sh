#!/bin/bash
# The scripted checks of the page, in the real app on made-up data, all at the same time. Shows no window.
# Usage: mac/e2e/run.sh [OUT_DIR] [iFind.app]   (default: e2e-out/<time>, and a new build). WEB=1 uses the web/ folder here instead of the one in the app.
# AT_ONCE=6: not more parts than that at a time, for a small Mac. GitHub's has 3 cores and 7 GB.
# ONLY="people media" runs only these parts. The part "quick" has the few checks for a small change, and runs only when it is named. LIMIT: how many seconds a part may take.
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-e2e-out/$(date +%Y%m%d-%H%M%S)}"; mkdir -p "$OUT"
. mac/e2e/app.sh "${2:-}"
[ -z "${WEB:-}" ] || export IFIND_WEB="$PWD/web"
export IFIND_APPEARANCE="${IFIND_APPEARANCE:-dark}" # some checks read colors, and a Mac can be in light mode
# A test opens nothing on the screen of whoever sits here. All openings go through `Outside` in main.swift, and macOS refuses the rest.
if grep -nE "NSWorkspace\.shared\.(open\(|activateFileViewer|selectFile)" mac/*.swift | grep -v "if !testing"; then echo "FAIL  only Outside may open something"; exit 1; fi
for p in ${ONLY:-}; do grep -q "part $p --" mac/e2e/run.sh || { echo "FAIL  there is no part $p"; exit 1; }; done
LOCK='(version 1)(allow default)(deny lsopen)(deny appleevent-send)(deny mach-lookup (global-name-regex #"[Ff]inder"))'
# A test build never looks at the chats of this Mac: without a path to made-up ones, with the real path, and with a variable of the old name it ends at once.
for set in A=1 "IFIND_CHAT_DB=$HOME/Library/Messages/chat.db IFIND_ADDRESSBOOK=/tmp" "IFIND_CHAT_DB=/tmp/none.db" "IFIND_CHAT_DB=/tmp/none.db IFIND_ADDRESSBOOK=/tmp FIND_CHAT_DB=/tmp/none.db"; do
  code=0; env -u IFIND_CHAT_DB -u IFIND_ADDRESSBOOK $set perl -e 'alarm 10; exec @ARGV' sandbox-exec -p "$LOCK(deny file-read* (subpath \"$HOME/Library/Messages\"))" "$APP/Contents/MacOS/iFind" --quiet > "$OUT/no-chats.txt" 2>&1 || code=$?
  [ $code = 64 ] || { echo "FAIL  a test build without made-up chats has to end at once ($set): $code"; exit 1; }
done
export IFIND_MACOS=27.2 # the same on every Mac
if [ -n "${AT_ONCE:-}" ]; then free="$(mktemp -u)"; mkfifo "$free"; exec 9<>"$free"; rm "$free"; printf "%${AT_ONCE}s" >&9; fi # so many letters lie in there, and each part takes one while it runs
part() { # NAME FIXTURE-OPTIONS
  [[ " ${ONLY:-$1} " == *" $1 "* ]] || return 0
  [ -z "${AT_ONCE:-}" ] || IFS= read -rn1 -u9
  local name="$1" fix="$PWD/fixtures/out/run-$1" db=chat.db steps="mac/e2e/$1.json" store="$PWD/fixtures/out/run-$1/insides.db" code=0; shift
  # The ways to give iFind access from macOS 27.3 on. The chats lie in a folder "Messages". It is locked, and so are its photos and Contacts: chmod, in place of macOS.
  if [[ "$name" == way-* ]]; then
    fix="$fix/Messages"; mkdir -p "$fix"; chmod -R u+rwX "$fix"
  fi
  python3 fixtures/make_fixture.py "$fix" "$@" >/dev/null; rm -f "$store"*
  if [[ "$name" == way-* ]]; then
    export IFIND_MACOS=27.3
    case "$name" in # what iFind remembers from before
      way-forgot) export IFIND_HAD=folder IFIND_UPTIME=1000 IFIND_LOGIN=1 ;; # else a Mac that has just started, as GitHub's, shows "One moment"
      way-wait) export IFIND_HAD=yes IFIND_UPTIME=60 IFIND_LOGIN=1 IFIND_KEPT='["wifi password","address"]'; rm -f "$fix/missing"; db=missing/chat.db ;;
      way-login) export IFIND_HAD=yes IFIND_UPTIME=1000 IFIND_LOGIN=1; rm -f "$fix/missing"; db=missing/chat.db ;;
      way-settings) export IFIND_PICK="cancel useless" ;;
      # Only Contacts is locked, and macOS hands the cards over: all checks of people.json once more.
      way-names) python3 fixtures/cards.py "$fix" > "$store.vcf"; export IFIND_CARDS="$store.vcf"; mkdir -p "$OUT"; steps="$OUT/way-names.json"
        python3 -c 'import json, sys; json.dump([{"wait": "Object.keys(window.__test?.faces() ?? {}).some((k) => k.startsWith(\"Maya\")) && window.__loadMs > 0", "timeout": 30}, {"questions": 1, "name": "macOS 27.3: one question about Contacts, and the names come by themselves"}, {"expect": "window.__test.close().length > 0", "name": "and so do the people of the start page"}, {"shot": "7-start"}] + [s if "ZFIRSTNAME" not in s.get("sql", "") else {"sql": f"SELECT writefile({sys.argv[2]!r}, replace(readfile({sys.argv[2]!r}), \";Nora;\", \";Norah;\"));".replace("\"", chr(39))} for s in json.load(open("mac/e2e/people.json"))], open(sys.argv[1], "w"))' "$steps" "$store.vcf" ;;
      way-folder) mv "$fix"/made/* "$fix/Attachments/"; sqlite3 "$fix/chat.db" "UPDATE attachment SET filename = replace(filename, '/made/', '/Attachments/');" ;;
    esac
    # As the lock of macOS 27.3.1: the photos and files can be seen, but not listed and not opened.
    [ "$name" = way-before ] || { chmod 000 "$fix/Attachments"/* "$fix/AddressBook"; chmod 311 "$fix/Attachments"; }
    case "$name" in way-names) chmod -R u+rwX "$fix/Attachments" ;; way-wait | way-login | way-before) ;; *) chmod 000 "$fix" ;; esac
  fi
  [ "$name" != gate ] || { rm -f "$fix/missing"; db=missing/chat.db; }
  # In the middle stand 5,200 rows that belong to no chat, more than one portion of the reader.
  [ "$name" != first ] || sqlite3 "$fix/chat.db" "UPDATE message SET ROWID = ROWID + 100000 WHERE ROWID > 7000; UPDATE chat_message_join SET message_id = message_id + 100000 WHERE message_id > 7000;
    UPDATE message_attachment_join SET message_id = message_id + 100000 WHERE message_id > 7000;
    WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5200) INSERT INTO message (ROWID, guid, text, date, service) SELECT 7000 + i, 'GONE-' || i, 'gone', 0, 'iMessage' FROM n;"
  # Every second photo and PDF is only in iCloud, and one of them belongs to two texts.
  [ "$name" != icloud ] || sqlite3 "$fix/chat.db" "UPDATE attachment SET filename = filename || '.gone' WHERE (mime_type LIKE 'image/%' OR mime_type = 'application/pdf') AND ROWID % 2 = 0;
    INSERT INTO message_attachment_join SELECT (SELECT max(ROWID) FROM message), max(ROWID) FROM attachment WHERE filename LIKE '%.gone';"
  # Somebody sends HTML in everything that iFind shows: texts, names, a group, files, and the title of a page.
  if [ "$name" = hostile ]; then
    local bad="<b class=evil>evilword</b><img class=evil src=x onerror=\"window.pwned=1\"><script class=evil>window.pwned=1</script>"
    sqlite3 "$fix/chat.db" "UPDATE message SET text = '$bad', attributedBody = NULL WHERE ROWID IN (SELECT ROWID FROM message WHERE length(text) > 5 ORDER BY ROWID DESC LIMIT 40);
      UPDATE chat SET display_name = '$bad' WHERE style = 43; UPDATE attachment SET transfer_name = replace('$bad', '/', '') || '.pdf' WHERE mime_type = 'application/pdf';"
    sqlite3 "$fix/AddressBook/AddressBook-v22.abcddb" "UPDATE ZABCDRECORD SET ZFIRSTNAME = '$bad', ZLASTNAME = 'Evelyn';"
    sqlite3 "$fix/insides.db" "ATTACH '$fix/chat.db' AS c; CREATE TABLE inside (seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, key TEXT UNIQUE, guid TEXT, title TEXT, site TEXT, body TEXT, labels TEXT, tries INTEGER); PRAGMA user_version = 2;
      INSERT INTO inside SELECT NULL, 'link', guid, guid, '$bad', '$bad', '$bad', '', 0 FROM c.message WHERE payload_data IS NOT NULL;
      INSERT INTO inside SELECT NULL, 'file', a.guid, m.guid, '$bad', '$bad', '$bad', '$bad', 0 FROM c.attachment a JOIN c.message_attachment_join j ON j.attachment_id = a.ROWID JOIN c.message m ON m.ROWID = j.message_id WHERE a.mime_type = 'application/pdf';"
  fi
  mkdir -p "$OUT/$name"; rm -f "$OUT/$name/report.json"
  [ "$name" != whole ] || { steps="$OUT/whole.json"; python3 -I - > "$steps" <<'PY'
import json
wrong = lambda which, name: {"expect": f"window.__way.count.chats > 100 && !window.__way.wrong.{which}.length", "name": name, "detail": f"JSON.stringify(window.__way.count) + ' ' + window.__way.wrong.{which}.length + ': ' + window.__way.wrong.{which}.slice(0, 12).join(' | ')"}
print(json.dumps([{"wait": "window.__test && window.__loadMs > 0 && window.__test.size() > 4000", "timeout": 60}, {"js": "(() => {%s})()" % open("mac/e2e/whole.js").read()},
    {"js": "(window.__way = window.__whole(150, %s), 1)" % open("mac/e2e/search-queries.json").read()}, *[{"js": "window.__way.next(10)"}] * 15, {"js": "window.__way.ask()"}, {"sleep": 1}, {"js": "window.__way.ask()"},
    wrong("missing", "every text with the typed words is in the list, in all chats and in the chosen one"),
    wrong("order", "the very words first, side by side, then close together, then as the beginning of a word, and in each group the newest first"),
    wrong("row", "every chat that has the words stands in the row"),
    wrong("scroll", "in the chosen chat one scrolls to the last text that has them, and its number in the row is the one that the heading shows after a click"),
    wrong("found", "a typo, half a word, a name, a number and an emoji find what they mean, somewhere in the list"),
    {"expect": "window.__errors.length === 0", "name": "no page errors", "detail": "JSON.stringify(window.__errors)"}]))
PY
  }
  # macOS prepares models for the Neural Engine one after the other, for all programs. A test that ends while it waits leaves its job in that line, and then every part with photos
  # waits for minutes. So only `media` uses it, the way that people get. IFIND_UNITS=cpu: not even that one.
  local units=cpu app="$APP"; [ "$name" != media ] || units=all
  # macOS keeps what it prepared once for each app id. While `media` waits there, every other test with a photo would stand behind it, also those of another checkout: so it has an id of its own.
  if [ "$name" = media ]; then
    app="$OUT/media.app"; rm -rf "$app"; cp -Rc "$APP" "$app"; plutil -replace CFBundleIdentifier -string co.ryulabs.ifind.tests.media "$app/Contents/Info.plist"; codesign --force --sign - "$app" 2>/dev/null
  fi
  IFIND_READ_ERROR="$([ "$name" != first ] || echo 1)" IFIND_UNITS="${IFIND_UNITS:-$units}" IFIND_STORE="$store" IFIND_CHAT_DB="$fix/$db" IFIND_ADDRESSBOOK="$fix/AddressBook" perl -e 'alarm shift; exec @ARGV' "${LIMIT:-600}" sandbox-exec -p "$LOCK" "$app/Contents/MacOS/iFind" --e2e "$steps" --out "$OUT/$name" -AppleShowScrollBars "${BARS:-WhenScrolling}" > "$OUT/$name.txt" 2>/dev/null || code=$?
  [[ "$name" != way-* ]] || chmod -R u+rwX "$fix" # open again, also after a failure: else nobody can delete this folder
  [ -z "${AT_ONCE:-}" ] || printf " " >&9
  [ $code != 142 ] || echo "FAIL  $name did not end in ${LIMIT:-600} seconds. A page with an error in it never starts the checks." >> "$OUT/$name.txt"
  [ $code != 0 ] || [ -s "$OUT/$name/report.json" ] || { echo "FAIL  $name ended without a report, so it checked nothing" >> "$OUT/$name.txt"; code=1; }
  return $code
}
parts="" # the numbers of all that run: the script waits for each, and one that fails makes it fail
part panel --filler 6000 & parts+=" $!"
part media --media --filler 3000 & parts+=" $!"
part icloud --media --filler 2500 & parts+=" $!"
part people --people --filler 2000 & parts+=" $!"
part gate --filler 2000 & parts+=" $!"
IFIND_APPEARANCE=light BARS=Always part light --filler 2000 & parts+=" $!" # and with a mouse: macOS shows the scroll bars all the time
part kinds --people --media --kinds --filler 1500 & parts+=" $!"
part bubbles --bubbles --filler 1500 & parts+=" $!"
part shapes --people --media --kinds --shapes --filler 1500 & parts+=" $!"
part hostile --media --people --filler 1500 & parts+=" $!"
IFIND_PAUSE=3 part awake --filler 1500 & parts+=" $!" # seconds without a question, and the numbers of the texts leave the memory
part first --filler 14000 & parts+=" $!" # more than the 10,000 newest that come first
part way-folder --media --filler 11000 & parts+=" $!" # here too
part way-names --people --filler 2000 & parts+=" $!"
part way-settings --filler 300 & parts+=" $!"
part way-forgot --filler 300 & parts+=" $!"
part way-wait --filler 300 & parts+=" $!"
part way-login --filler 300 & parts+=" $!"
part way-before --filler 300 & parts+=" $!"
part ask --filler 300 --ask fixtures/ask-hostile.json & parts+=" $!"
part edited --filler 300 & parts+=" $!"
part states --filler 300 & parts+=" $!"
IFIND_ASK=off part ask-none --filler 50 & parts+=" $!" # the app without Ask
IFIND_OPEN_CHAT="list-iMessage;-;+14165550104" part open --filler 300 & parts+=" $!" # Messages shows the chat with Mom
IFIND_UPDATES=0.7 part menu --filler 50 & parts+=" $!" # a new version waits
part whole --search --filler 4000 & parts+=" $!"
[ -n "${ONLY:-}" ] || bash mac/e2e/ask-process.sh "$OUT/process" "$APP" > "$OUT/process.txt" & parts+=" $!" # the way of a key through the app, with made-up companies
[ -n "${ONLY:-}" ] || bash mac/e2e/ask-sender.sh "$OUT/sender" > "$OUT/sender.txt" & parts+=" $!" # and the program that sends
[ -z "${ONLY:-}" ] || part quick --people --filler 1500 & parts+=" $!"
status=0
for p in $parts; do wait $p || status=1; done
grep -h "FAIL\|e2e:" "$OUT"/*.txt || true
echo "in $OUT"
node mac/e2e/ask-guards.mjs > "$OUT/ask-guards.txt" || { status=1; grep FAIL "$OUT/ask-guards.txt"; }; tail -1 "$OUT/ask-guards.txt"
exit $status
