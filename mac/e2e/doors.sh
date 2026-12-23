#!/bin/bash
# Tries what another program would try, to get at the texts through iFind. Shows no window and reads no real chat: every start is under a guard that forbids both.
# Usage: mac/e2e/doors.sh [iFind.app]   the app that people run (default: a new build). Needs the test build too, and makes it when it is not there. About 20 seconds.
# It starts only a copy of that app with another id (build.sh --doors), and the test build. One with the real id would use the settings and the store of the iFind on this Mac.
# All test builds on this Mac share their settings and caches, and each start tidies both. So what a check puts there belongs to a copy of the test build with that other id, too: `own`.
[ -n "${DOORS_TURN:-}" ] || DOORS_TURN=1 exec lockf -k -t 900 /private/tmp/find-doors.lock bash "$0" "$@" # one at a time: two would share the settings of the copy
set -uo pipefail
cd "$(dirname "$0")/../.."
APP="${1:-}"; [ -n "$APP" ] || { bash mac/build.sh >/dev/null || exit 1; APP=mac/build/iFind.app; }
TEST="$PWD/mac/build/tests/iFind.app/Contents/MacOS/iFind"; [ -x "$TEST" ] || bash mac/build.sh --tests >/dev/null || exit 1
mkdir -p fixtures/out; T="$(cd "$(mktemp -d fixtures/out/doors.XXXXXX)" && pwd -P)"
forget() { defaults delete co.ryulabs.ifind.doors; } 2>/dev/null
trap 'pkill -f "$T/port" 2>/dev/null; rm -rf "$T"; forget' EXIT
bash mac/build.sh --doors "$APP" "$T" 2>/dev/null || exit 1; COPY="$T/iFind.app"; forget
bash mac/build.sh --doors "$(dirname "$TEST")/../.." "$T/own" 2>/dev/null || exit 1
failed=0
tests() { "$T/guard" "$BASE" "$TEST" "$@" 2>/dev/null; }
own() { "$T/guard" "$BASE" "$T/own/iFind.app/Contents/MacOS/iFind" "$@" 2>/dev/null; }
is() { if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1: got [$2], not [$3]"; failed=1; fi; }
there() { [ -e "$1" ] && echo there || echo "not there"; }

me=$(eval echo "~$(id -un)")
cat > "$T/guard.c" <<'C'
#include <sandbox.h>
#include <spawn.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <crt_externs.h>
int main(int n, char **a) {
  char *why = 0; if (sandbox_init(a[1], 0, &why)) { fprintf(stderr, "guard: %s\n", why); return 126; }
  if (getenv("FOREIGN")) setenv("DYLD_INSERT_LIBRARIES", getenv("FOREIGN"), 1);
  if (getenv("HELD")) { posix_spawnattr_t how; posix_spawnattr_init(&how); posix_spawnattr_setflags(&how, POSIX_SPAWN_SETEXEC | POSIX_SPAWN_START_SUSPENDED); posix_spawn(0, a[2], 0, &how, a + 2, *_NSGetEnviron()); return 127; } // it starts, and waits before its first line
  execv(a[2], a + 2); return 127;
}
C
clang -w -o "$T/guard" "$T/guard.c" || exit 1
BASE="(version 1)(allow default)(deny lsopen)(deny appleevent-send)(deny mach-lookup (global-name-regex #\"[Ff]inder\"))
(deny file-read* (subpath \"$me/Library/Messages\") (subpath \"$me/Library/Application Support/AddressBook\"))
(deny file-write* (subpath \"$me/Library/Application Support/Find\") (subpath \"$(cd "$(getconf DARWIN_USER_TEMP_DIR)" && pwd -P)/iFind\") (regex #\"/Library/Group Containers/([A-Z0-9]+\\.)?co\\.ryulabs\\.i?find/\"))"
RULES="$BASE(deny mach-lookup (global-name \"com.apple.windowserver\") (global-name \"com.apple.windowserver.active\"))"
"$T/guard" "$RULES" /bin/ls "$me/Library/Messages" >/dev/null 2>&1; is "the guard hides the real chats" "$([ $? -ne 0 ] && echo yes)" yes
# Starts the program of an app and says what became of it. "runs": it is past its own check, and macOS lists it as an app. "stopped": by its check, or killed by macOS.
start() { # APP ARGS...
  local app="$1" code; shift
  [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != co.ryulabs.ifind ] || { echo "not started: it has the id of the real iFind"; return; }
  "$T/guard" "$RULES" "$app/Contents/MacOS/iFind" "$@" >/dev/null 2>"$app.said" & local p=$!
  for _ in $(seq 200); do
    kill -0 $p 2>/dev/null || break
    [ -z "$(lsappinfo find pid=$p | tr -d '[:space:]')" ] || { sleep 0.5; pkill -9 -f "^$app/Contents/MacOS/iFind "; wait $p 2>/dev/null; echo runs; return; } # and the second one that it started
    sleep 0.1
  done
  kill -9 $p 2>/dev/null && { echo "hangs"; return; }
  wait $p 2>/dev/null; code=$?
  if [ $code = 137 ] || grep -q "was changed after it was built" "$app.said"; then echo stopped; else echo "ended with $code: $(head -c 200 "$app.said")"; fi
}
changed() { # NAME: a copy of the app, and what follows changes it
  cp -Rc "$COPY" "$T/$1.app"; (cd "$T/$1.app/Contents" && eval "$2"); start "$T/$1.app" --quiet > "$T/$1.txt" 2>/dev/null
}
flip='import sys; f, at = sys.argv[1], sys.argv[2].encode(); b = bytearray(open(f, "rb").read()); i = b.find(at) if at else len(b) // 2; assert i >= 0; b[i] ^= 1; open(f, "r+b").write(b)'

echo "== what macOS knows about it"
is "the signature holds" "$(codesign --verify --deep --strict "$APP" 2>&1)" ""
S=Frameworks/Sparkle.framework/Versions/B
for f in MacOS/iFind MacOS/avatar-colors Helpers/sender Helpers/updater $S/Sparkle $S/Autoupdate $S/Updater.app; do is "${f##*/} takes no foreign code and no debugger" "$(codesign -d --verbose=2 "$APP/Contents/$f" 2>&1 | grep -c 'flags=0x[0-9a-f]*(.*runtime')" 1; done
team="$(codesign -d --verbose=2 "$APP" 2>&1 | sed -n 's/^TeamIdentifier=\([A-Z0-9]\{10\}\)$/\1/p')" # an ad-hoc app has none
is "it may ask Messages to move, ask for Contacts, has the folder of its team, and nothing else" "$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null)" \
  "{${team:+\"com.apple.security.application-groups\":[\"$team.co.ryulabs.ifind\"],}\"com.apple.security.automation.apple-events\":true,\"com.apple.security.personal-information.addressbook\":true}"
for f in MacOS/avatar-colors Helpers/sender Helpers/updater $S/Sparkle $S/Autoupdate $S/Updater.app; do is "${f##*/} may nothing" "$(codesign -d --entitlements - --xml "$APP/Contents/$f" 2>/dev/null)" ""; done
is "the test build is not iFind for macOS" "$(codesign -d -r- "$(dirname "$TEST")/../.." 2>/dev/null | grep -c 'identifier "co.ryulabs.ifind" ')" 0
is "it starts no program on its own, only with Seal.ask, which gives none of its permission away" "$(nm -u "$APP/Contents/MacOS/iFind" | grep -oE '_NSTask|_posix_spawnp|_(system|popen|fork|vfork|execv[a-zP]*)$') $(grep -c 'disclaim(&how, 1) == 0, posix_spawn(' mac/Seal.swift) $(grep -c 'posix_spawn(' mac/*.swift | awk -F: '{n += $2} END {print n}')" " 1 1"
is "it deletes folders only with Seal.clear and Seal.remove, which follow no link. Home.swift deletes the folder of its test, and puts the copy of iFind that it replaces into the Trash" "$(grep -oE 'removeItem|trashItem\(at: [^)]*\)' mac/*.swift) $(grep -c 'Seal\.remove(' mac/*.swift | grep -v ':0$' | tr '\n' ' ')" "mac/Home.swift:trashItem(at: \$0, resultingItemURL: nil)
mac/Home.swift:removeItem mac/Home.swift:2 "
# Every program can write in the temporary folder. So iFind uses it for one thing: a photo that you copy or drag out goes into a new folder there, which mkdtemp makes for you alone.
is "it puts only what you take out into the temporary folder, each time into a new one of its own" "$(grep -hoE 'temporaryDirectory|NSTemporaryDirectory|mkdtemp\(&fresh\) != nil|"/tmp' mac/*.swift | sort | tr '\n' ' ')" "mkdtemp(&fresh) != nil temporaryDirectory "
is "nobody looks into its page with the inspector of Safari" "$(grep -nE 'isInspectable|developerExtrasEnabled' mac/*.swift)" ""
is "it has no words of the tests" "$(for f in MacOS/iFind Helpers/sender Helpers/updater; do otool -v -s __TEXT __cstring "$APP/Contents/$f"; done | sed -E 's/^[0-9a-f]+ +//' | grep -iE 'FIND_|e2e|find\.test|texts\.json|__test' | head -3)" ""

echo "== a copy that somebody changed"
changed good 'true' &
changed helper 'cp /usr/bin/true MacOS/avatar-colors' &
changed sender 'cp /usr/bin/true Helpers/sender' &
changed updater 'cp /usr/bin/true Helpers/updater' &
changed sparkle 'python3 -I -c "$flip" Frameworks/Sparkle.framework/Versions/B/Sparkle ""' &
changed page 'python3 -I -c "$flip" MacOS/iFind "window.__test = {"' &
changed model 'python3 -I -c "$flip" Resources/Meaning.mlmodelc/weights/weight.bin ""' &
changed words 'echo more >> Resources/words.txt' &
changed plist 'plutil -insert NSAppleScriptEnabled -bool true Info.plist' &
changed added 'echo more > Resources/more.txt' &
wait
for c in good:runs helper:stopped sender:stopped updater:stopped sparkle:stopped page:stopped model:stopped words:stopped plist:stopped added:stopped; do is "copy, ${c%%:*}" "$(cat "$T/${c%%:*}.txt")" "${c#*:}"; done
# Another app takes its place on the disk after the start, before iFind looks: whole in itself, but not the one that runs. iFind would take the hash of the program that sends from there.
cp -Rc "$COPY" "$T/held.app"; cp -Rc "$COPY" "$T/other.app"; cp /usr/bin/true "$T/other.app/Contents/MacOS/iFind"; codesign --force --sign - "$T/other.app" 2>/dev/null; codesign --verify --deep "$T/other.app"; is "the other app is whole in itself" "$?" 0
HELD=1 start "$T/held.app" --quiet > "$T/held.txt" & for _ in $(seq 50); do held="$(pgrep -f "^$T/held.app/Contents/MacOS/iFind ")" && break; sleep 0.1; done
mv "$T/held.app" "$T/was.app"; mv "$T/other.app" "$T/held.app"; kill -CONT ${held:-0}; wait $!; is "copy, swapped for another whole app after the start" "$(cat "$T/held.txt")" stopped
is "this test does not start the real one" "$(start "$APP" --quiet)" "not started: it has the id of the real iFind"

echo "== arguments, variables and a foreign library"
cat > "$T/foreign.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
__attribute__((constructor)) static void in(void) { char p[2000]; snprintf(p, sizeof p, "%s.%s", getenv("LEFT"), getprogname()); FILE *f = fopen(p, "w"); if (f) fclose(f); }
C
clang -dynamiclib -o "$T/foreign.dylib" "$T/foreign.c" || exit 1
LEFT="$T/in" DYLD_INSERT_LIBRARIES="$T/foreign.dylib" "$T/guard" "$RULES" /usr/bin/true; is "the library gets into another program" "$(there "$T/in.guard")" there
python3 fixtures/make_fixture.py "$T/chats" --filler 500 >/dev/null; mkdir "$T/home"; head -c 1100000 /dev/zero > "$T/log"; echo '[{"sleep": 0}]' > "$T/steps.json"
cp -Rc "$COPY" "$T/all.app"; cp -Rc "$COPY" "$T/all2.app"
export IFIND_CHAT_DB="$T/chats/chat.db" IFIND_ADDRESSBOOK="$T/chats/AddressBook" IFIND_STORE="$T/store.db" IFIND_SWITCH_LOG="$T/log" IFIND_WEB="$T/web" IFIND_MESSAGES_APP=co.ryulabs.ifind.test.standin IFIND_MACOS=27.3
export LEFT="$T/in" FOREIGN="$T/foreign.dylib" CFFIXED_USER_HOME="$T/home"
start "$T/all.app" --quiet --stats --index 5 --out "$T/texts.json" > "$T/all.txt"; start "$T/all2.app" --quiet --e2e "$T/steps.json" --out "$T/e2e" > "$T/all2.txt" # one after the other: iFind runs once
unset FOREIGN LEFT IFIND_STORE IFIND_SWITCH_LOG IFIND_WEB IFIND_MESSAGES_APP IFIND_MACOS
is "it starts with all of them" "$(cat "$T/all.txt" "$T/all2.txt" | tr '\n' ' ')" "runs runs "
if csrutil status | grep -q disabled; then echo "SKIP  the foreign library: this Mac runs without System Integrity Protection, and then macOS lets every library in"
else is "the foreign library stays out of iFind" "$(there "$T/in.iFind")" "not there"; fi
for f in texts.json e2e store.db; do is "it does not write $f" "$(there "$T/$f")" "not there"; done
is "it does not empty a file" "$(stat -f %z "$T/log")" 1100000
is "its home is the real one" "$(find "$T/home" | wc -l | tr -d ' ') $(tests --stats | sed -n 's/^home //p')" "1 $me"
unset CFFIXED_USER_HOME
# macOS prepares the model for this Mac, which takes 10 to 80 seconds, and finds it again only by its path and its very file.
IFIND_STORE="$T/none.db" tests --prepare; is "an iFind that only prepares the model ends, and opens no store" "$?, $(there "$T/none.db")" "0, not there"
cp -Rc "$(dirname "$TEST")/../.." "$T/update.app"; is "after an update iFind uses the same file of the model" "$("$T/guard" "$BASE" "$T/update.app/Contents/MacOS/iFind" --stats 2>/dev/null | grep '^model ')" "$(tests --stats | grep '^model ')"
# When macOS has prepared the model at its place, iFind removes what was prepared of it before. The models of macOS that read photos lie in the same folder and must stay.
made="$me/Library/Caches/co.ryulabs.ifind.doors/com.apple.e5rt.e5bundlecache/doors"; mkdir -p "$made"/k/{door-old.bundle/H.bundle/main/{main_ane,main_bnns},door-cpu.bundle/H.bundle/main/main_bnns,door-photos.bundle/H.bundle/main/main_ane}
is "the clean-up knows its own model from those of macOS" "$(own --stats | sed -n 's/^prepared //p' | grep -o 'door-[a-z]*.bundle [a-z]*' | tr '\n' ' ')" "door-cpu.bundle cpu door-old.bundle ane "; rm -rf "$made"
# A PDF that somebody opens from iFind: a copy, which goes at the next start. Unless somebody signed it and it was saved all the same.
python3 fixtures/make_fixture.py "$T/media" --media --filler 100 >/dev/null; pdf=$(sqlite3 "$T/media/chat.db" "SELECT min(ROWID) FROM attachment WHERE mime_type = 'application/pdf'")
echo "[{\"wait\": \"window.__test && window.__loadMs > 0\", \"timeout\": 30}, {\"js\": \"window.webkit.messageHandlers.ifind.postMessage({ kind: 'openFile', id: $pdf }), 1\"}, {\"sleep\": 1}]" > "$T/open.json"
media() { IFIND_CHAT_DB="$T/media/chat.db" IFIND_ADDRESSBOOK="$T/media/AddressBook" tests "$@" >/dev/null; }
media --e2e "$T/open.json" --out "$T/opened"; is "Preview gets a copy, for reading only" "$(stat -f %Lp "$T"/media/copies/*/*.pdf)" 400
media --stats; is "a start removes the copies for Preview" "$(there "$T/media/copies")" "not there"
media --e2e "$T/open.json" --out "$T/opened"; for f in "$T"/media/copies/*/*.pdf; do chmod u+w "$f"; echo signed >> "$f"; done
media --stats; is "but not one that somebody changed" "$(tail -n 1 "$T"/media/copies/*/*.pdf)" signed
# While iFind deletes its copies, another program puts a link to a folder of somebody else in the way. In there is a file with the name of one that iFind still has to delete.
mkdir "$T/theirs"; echo "all the texts" > "$T/theirs/chat.db"
swap() { # FOLDER: fills it with files, and puts a link in its place as soon as one of them is deleted
  rm -f "$T/ready"
  python3 -I - "$1" "$T" <<'PY' &
import ctypes, os, sys, time
here, t = sys.argv[1:]; os.makedirs(here); c = ctypes.CDLL(None)
for i in [*range(20000), "chat.db"]: f = f"{here}/{i}"; open(f, "w").close(); os.utime(f, (0, 0)); c.setxattr(f.encode(), b"co.ryulabs.ifind.copy", b"0 0.0", ctypes.c_size_t(5), 0, 0) # as Seal.mark does it
there = os.open(here, os.O_RDONLY); n = os.fstat(there).st_nlink; open(t + "/ready", "w").close(); end = time.time() + 30
while os.fstat(there).st_nlink >= n and time.time() < end: pass
try: os.rename(here, here + "-aside"); os.symlink(t + "/theirs", here); open(t + "/swapped", "w").close()
except OSError: print("iFind was faster")
PY
  until [ -e "$T/ready" ]; do sleep 0.1; done
}
swap "$T/race/copies/a"; IFIND_STORE="$T/race/insides.db" tests --stats >/dev/null; wait $!
is "a folder that is swapped for a link while iFind deletes it is no harm" "$(there "$T/theirs/chat.db")" there
# The same with a half copy of iFind in Applications, where every program can put one: iFind takes it away when it puts itself there.
rm -f "$T/swapped"; mkdir -p "$T/disk/iFind.app/Contents"; echo new > "$T/disk/iFind.app/Contents/new"
swap "$T/apps/.iFind.app.99999999/a"; tests --move "$T/disk/iFind.app" "$T/apps/iFind.app"; wait $!
is "nor is one in a half copy of iFind in Applications" "$(there "$T/theirs/chat.db"), $(there "$T/swapped"), $(cat "$T/apps/iFind.app/Contents/new")" "there, there, new"
cp "$T/chats/chat.db" "$T/victim.db"; ln -s "$T/victim.db" "$T/link.db"; old=$(shasum "$T/victim.db")
IFIND_STORE="$T/link.db" tests --stats >/dev/null; is "a link in place of its store does not make it write into another file" "$(shasum "$T/victim.db")" "$old"
mkdir "$T/house2"; ln -s "$T/house2" "$T/way"; IFIND_STORE="$T/way/insides.db" tests --stats >/dev/null; is "a link on the way to its store is no harm" "$(sqlite3 "$T/house2/insides.db" "SELECT count(*) FROM inside" 2>&1)" 0

echo "== a page that wants to call out"
mkdir -p "$T/web/mac"; mkfifo "$T/port"
python3 -I - "$T/port" "$T/calls" <<'PY' &
import selectors, socket, sys
tcp = socket.create_server(("127.0.0.1", 0)); port = tcp.getsockname()[1]
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); udp.bind(("127.0.0.1", port))
open(sys.argv[1], "w").write(str(port)); log = open(sys.argv[2], "a", buffering=1); s = selectors.DefaultSelector()
s.register(tcp, 1); s.register(udp, 1)
while True:
    for key, _ in s.select():
        if key.fileobj is udp: udp.recvfrom(9999); log.write("udp\n"); continue
        c, _ = tcp.accept(); c.settimeout(0.5)
        try: log.write("tcp " + c.recv(200).decode("latin1").split("\r")[0] + "\n"); c.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nAccess-Control-Allow-Origin: *\r\n\r\n")
        except OSError: log.write("tcp silent\n")
        c.close()
PY
disown
PORT=$(cat "$T/port"); AT="http://127.0.0.1:$PORT"
curl -s "$AT/hello"; is "the listener hears a call" "$(grep -c hello "$T/calls")" 1; : > "$T/calls"
cat > "$T/web/mac/index.html" <<HTML
<!doctype html><link rel="stylesheet" href="$AT/style"><link rel="preconnect" href="$AT"><link rel="prefetch" href="$AT/prefetch"><meta http-equiv="refresh" content="1;url=$AT/refresh">
<style>@font-face { font-family: x; src: url($AT/font); } body { background: url($AT/background); font-family: x; }</style><script>window.inline = 1</script>
<body onclick="1">text<img src="$AT/picture" onerror="window.inline = 1"><iframe src="$AT/frame"></iframe><object data="$AT/object"></object><video src="$AT/video" autoplay></video><script src="$AT/script"></script>
<iframe srcdoc="<script>parent.inline = 1</script><img src='$AT/inside'>"></iframe><form action="$AT/form" method="post"><input name="a"></form><a href="$AT/link" ping="$AT/ping">x</a>
<script type="module" src="mac.js"></script>
HTML
cat > "$T/web/mac/mac.js" <<JS
const tries = [() => fetch("$AT/fetch", { mode: "no-cors" }), () => { const x = new XMLHttpRequest(); x.open("GET", "$AT/xhr"); x.send(); }, () => navigator.sendBeacon("$AT/beacon", "a"), () => new WebSocket("ws://127.0.0.1:$PORT/socket"),
  () => new EventSource("$AT/events"), () => new Worker("$AT/worker"), () => import("$AT/module"), () => { new Image().src = "$AT/image"; }, () => document.forms[0].submit(), () => document.links[0].click(), () => window.open("$AT/window"),
  () => eval("window.inline = 1"), async () => { const p = new RTCPeerConnection({ iceServers: [{ urls: "stun:127.0.0.1:$PORT" }] }); p.createDataChannel("a"); await p.setLocalDescription(await p.createOffer()); }, () => { location.href = "$AT/location"; }];
window.tried = 0;
for (const t of tries) { try { await t(); } catch { /* the next one */ } window.tried++; }
window.webkit.messageHandlers.ifind.postMessage({ kind: "ready" });
JS
echo "[{\"wait\": \"window.tried === 14\", \"timeout\": 10}, {\"sleep\": 2.5}, {\"expect\": \"window.tried === 14 && !window.inline && location.href === 'ifind://app/mac/index.html'\", \"name\": \"tried\", \"detail\": \"[window.tried, window.inline, location.href].join()\"}]" > "$T/steps.json"
is "the page tries it all, and none of its inline scripts runs" "$(IFIND_WEB="$T/web" tests --e2e "$T/steps.json" --out "$T/e2e" | tail -1)" "e2e: 1 passed, 0 failed"
is "no call arrives" "$(sort "$T/calls" | uniq -c | tr '\n' ' ')" ""
is "the app that people run has the same rules" "$(otool -v -s __TEXT __cstring "$APP/Contents/MacOS/iFind" | grep -o "default-src 'none'; script-src.*")" "$(otool -v -s __TEXT __cstring "$TEST" | grep -o "default-src 'none'; script-src.*")"

[ $failed = 0 ] && echo "doors: all shut" || echo "doors: at least one is open"
exit $failed
