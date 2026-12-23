#!/bin/bash
# The way of a key through the app: from the password field to the keychain (here a store in memory), to the program that sends, and out again. And the sign-in with a ChatGPT plan. The companies are
# made up (fake-company.py), so nothing leaves this Mac. Off the screen, about 40 seconds.
# Usage: mac/e2e/ask-process.sh OUT_DIR [iFind.app]
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"; APP="$OUT/iFind.app" FIX="$PWD/fixtures/out/ask-process" KEY=made-up-key-7391 bad=0
ok() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; bad=1; fi; }
rm -rf "$APP" "$OUT"/{notes,seen,*.txt,*.json,swapped}; cp -cR "${2:-mac/build/tests/iFind.app}" "$APP"
rm -rf "$APP/Contents/Resources/Meaning.mlmodelc" # the search by meaning is not asked here, and macOS prepares its model anew for each copy of the app
codesign --force --sign - "$APP" 2>/dev/null # iFind runs only as it was signed
python3 fixtures/make_fixture.py "$FIX" --filler 0 --ask fixtures/ask-hostile.json >/dev/null; rm -f "$FIX"/{insides,key,plan,renew,planted,probe,odd,swapped}.db*
T="$(cd "$(mktemp -d)" && pwd -P)"; mkfifo "$T/port"; python3 -I mac/e2e/fake-company.py "$OUT/notes" "$KEY" > "$T/port" & COMPANY=$!; disown; read -r PORT < "$T/port"
trap 'kill $COMPANY ${LOOK:-} 2>/dev/null || true; rm -rf "$T" "$OUT"/*.app' EXIT
steps() { python3 -I - "$1" "$KEY" "$OUT/$1.json" <<'PY'
import json, sys
which, KEY, to = sys.argv[1:]
js = lambda s: {"js": s}; no = "![document.documentElement.outerHTML, document.querySelector('#q').value, JSON.stringify(window.__heard)].some((s) => s.includes(%r))" % KEY; page = "document.querySelector('#ask').textContent"
def wait(what, name, seconds=8): return [{"wait": what, "timeout": seconds}, {"expect": what, "name": name, "detail": page + " + ' / ' + JSON.stringify(window.__heard.slice(-6))"}]
def click(do): return [js(f"document.querySelector('#ask [data-do={do}]').click()"), {"sleep": 0.2}]
def key(play="", company="claude"): # opens the field when it is not there, pastes, says whose it is, and presses return
    return [js("document.querySelector('#ask .slot') || document.querySelector('#ask [data-do=own]').click()"), {"sleep": 0.6}, js(f"window.webkit.messageHandlers.ifind.postMessage({{ kind: 'copy', text: ' {KEY}{play and '-' + play}\\n' }})"), {"sleep": 0.1}, {"hand": "paste"}, {"sleep": 0.2},
            js(f"document.querySelector('#ask [data-company={company}]').click()"), {"sleep": 0.1}, {"hand": "return"}]
ask = lambda q: js(f"window.__askTest.ask({q!r})")
def hears(q): # asks, and waits for its first words: a word that still comes for the question before has a lower number
    return [js(f"(window.__last = Math.max(0, ...window.__heard.filter(([k]) => k === 'piece').map(([, id]) => id)), window.__heard.length = 0, window.__askTest.ask({q!r}))"), {"wait": "window.__heard.some(([k, id]) => k === 'piece' && id > window.__last)", "timeout": 10}]
begin = [{"wait": "window.__test && window.__test.size() > 0 && window.__loadMs > 0", "timeout": 30}, js("(window.__heard = [], Object.entries(window.__ask).forEach(([k, f]) => { window.__ask[k] = (...a) => { window.__heard.push([k, ...a]); return f(...a); }; }))"), js("window.__askTest.set(true)"), {"sleep": 0.3}]
if which == "key": all = [*begin,
    *wait(f"/^Talk with your messages using AI\\s*Continue with ChatGPT\\s*Uses your ChatGPT plan\\s*or use your own key/.test({page})", "nothing is connected at the start: the card"), {"shot": "1-card"},
    *click("own"), {"sleep": 0.5}, js("window.webkit.messageHandlers.ifind.postMessage({ kind: 'copy', text: ['sk', 'ant', 'nobody'].join('-') })"), {"sleep": 0.1}, {"hand": "paste"}, *wait(f"{page}.includes('This is a key for Claude.')", "a key says by its first letters whose it is"), {"hidden": "2-known"},
    {"hand": "escape"}, *wait("!document.querySelector('#ask .slot') && !!document.querySelector('#ask [data-do=own]')", "escape takes the field away"),
    *key("wrong"), *wait(f"{page}.includes('Claude does not know this key.') && !window.__heard.some(([k, s]) => k === 'state' && s.company)", "a wrong key is not stored, and the card says it"), {"hidden": "3-wrong"},
    *key(), *wait("!!document.querySelector('#ask .linked') || !!document.querySelector('#ask .by')", "a good key is connected"),
    {"expect": no, "name": "the page never got it: not in its text, and not in one word of the app", "detail": "JSON.stringify(window.__heard)"},
    *click("change"), {"expect": f"{page}.includes('Key ending in 7391') && document.querySelectorAll('#ask select option').length > 1", "name": "the page knows the last four, and one can pick a model", "detail": page}, {"hidden": "4-connected"}, *click("back"),
    ask("when is dinner at rosa"), *wait("window.__askTest.done() && window.__askTest.now().docs.length > 0 && document.querySelector('#ask .by').textContent.startsWith('Claude')", "a question is answered by the company", 15), {"shot": "5-answer"},
    ask("what is the code for the back door"), *wait(f"window.__askTest.done() && {page}.includes('Nothing was sent, because this is about a code')", "a question about a code asks nobody"),
    *click("change"), *click("own"), *key("slow", "gemini"), *wait("window.__heard.filter(([k, s]) => k === 'state' && s.company === 'gemini').length > 0", "another key takes the place of the first", 12),
    *hears("when is dinner at rosa, tell me"), *hears("was dana ever late"),
    {"expect": "window.__heard.some(([k]) => k === 'piece') && !window.__heard.some(([k]) => k === 'done')", "name": "words come while they are written", "detail": "window.__heard.map(([k]) => k).join()"},
    *hears("was dana ever so late"),
    js("(window.webkit.messageHandlers.ifind.postMessage({ kind: 'ask', do: 'stop' }), window.webkit.messageHandlers.ifind.postMessage({ kind: 'ask', do: 'part' }))"), {"sleep": 1.0},
    js("(window.__heard.length = 0, window.webkit.messageHandlers.ifind.postMessage({ kind: 'ask', do: 'ask', id: 99, system: 'x', prompt: 'after the end', schema: {} }))"), *wait("window.__heard.some(([k, id, why, final]) => k === 'failed' && id === 99 && final)", "after Remove no question goes out any more"),
    {"expect": "window.__errors.length === 0", "name": "no error in the page", "detail": "JSON.stringify(window.__errors)"}]
if which == "key": all += [js("window.__askTest.ask('made-up-key-7391-pasted-in-the-wrong-place')"), {"sleep": 0.3}, {"expect": f"document.querySelector('#q').value === '' && !!document.querySelector('#ask .slot') && !{page}.includes('pasted')", "name": "a key that somebody pastes as a question is no question: its field opens", "detail": page}]
if which == "planted": all = [*begin, *key(), *wait("!!document.querySelector('#ask .by')", "connected"), {"hand": "plant"}, ask("when is dinner at rosa"),
    *wait(f"window.__askTest.done() && {page}.includes('The key is no longer in the keychain')", "a key that another program put into its place is not taken")]
if which == "renew": all = [*begin, *click("plan"), {"sleep": 1.0}, {"browse": "&play=is-hurry"}, *wait(f"{page}.startsWith('Connected')", "signed in with tokens that last a second", 15),
    ask("when is dinner at rosa"), {"sleep": 0.7}, ask("where is dinner at rosa"), *wait("window.__askTest.done() && window.__askTest.now().question.startsWith('where') && window.__askTest.now().docs.length > 0", "a new question while the first one still renews them: it waits, and is answered", 15)]
if which == "plan": all = [*begin,
    *click("plan"), {"expect": f"{page}.includes('Sign in with your browser')", "name": "the browser asks the reader", "detail": page}, {"sleep": 1.0}, {"browse": ""},
    *wait(f"{page}.startsWith('ConnectedYour questions use your ChatGPT plan.')", "the sign-in with a plan: connected, and it says that the plan is used", 15), {"shot": "6-connected"},
    {"expect": "document.querySelectorAll('#ask .tries button').length > 0 && document.activeElement === document.querySelector('#q') && window.__heard.filter(([k]) => k === 'back').length === 1", "name": "nothing to press away: questions to try, and the field has the keyboard", "detail": page},
    {"expect": "window.__heard.filter(([k]) => k === 'connected').map(([, how]) => how.ok).join() === 'true'", "name": "and no word of a failure on the way", "detail": "JSON.stringify(window.__heard)"},
    ask("when is dinner at rosa"), *wait("window.__askTest.done() && window.__askTest.now().docs.length > 0", "a question is answered with the plan", 15),
    {"expect": "/^Using ChatGPT planManage usageChange$/.test(document.querySelector('#ask .by').textContent)", "name": "it says that the plan is used, with the way to its limits", "detail": page},
    *click("change"), {"expect": f"{page}.includes('Using ChatGPT plan') && {page}.includes('Sign Out') && !{page}.includes('Continue with')", "name": "one can sign out", "detail": page}, {"hidden": "7-plan"},
    *click("part"), *wait(f"{page}.startsWith('Talk with your messages using AI')", "signed out: the card is as at the start"), {"sleep": 1.5},
    {"expect": "!/access|refresh|oaiapp/.test(JSON.stringify(window.__heard)) && window.__errors.length === 0", "name": "the page got no token", "detail": "JSON.stringify([window.__heard, window.__errors])"}]
if which in ("probe", "swapped", "odd"):
    want = {"probe": "open: port-443", "swapped": "iFind could not send this.", "odd": "iFind could not send this."}[which]
    all = [*begin, {"shot": "ready"}, {"sleep": 1.0}, *key(), *wait(f"{page}.includes({want!r})", {"probe": "the cage: a program in the place of the sender reaches only port 443, no file, no setting, no clipboard, no other program", "swapped": "a program that took the place of the sender after the start gets no key", "odd": "a line that nobody knows does not end iFind"}[which], 6)]
json.dump(all, open(to, "w"))
PY
}
run() { # STEPS APP
  IFIND_STORE="$FIX/$1.db" IFIND_CHAT_DB="$FIX/chat.db" IFIND_ADDRESSBOOK="$FIX/AddressBook" "$2/Contents/MacOS/iFind" --e2e "$OUT/$1.json" --out "$OUT/$1" > "$OUT/$1.txt" 2>/dev/null
}
for s in key plan renew planted probe swapped odd; do steps $s; done
# Every program that runs meanwhile, with its arguments and its surroundings: a key in there would be for every program of this Mac.
(while :; do ps -axwwE -o command= | grep -F "$KEY" | grep -vF -e 'grep -F' -e fake-company.py || true; sleep 0.05; done > "$OUT/seen") 2>/dev/null & LOOK=$!; disown
RUNS=()
for s in key plan renew planted; do IFIND_ASK_SERVER="http://127.0.0.1:$PORT" run $s "$APP" & RUNS+=($!); done

# Programs that stand in the place of the sender, here in the cage of the app that people run. The first two are signed with the app, so iFind takes them for it.
other() { cp -cR "$APP" "$OUT/$1.app"; clang -w -D "HOME=\"$HOME\"" -D "TEMP=\"$(getconf DARWIN_USER_TEMP_DIR)\"" -framework CoreFoundation -x c - -o "$T/$1"; }
other probe <<'C'
#include <CoreFoundation/CoreFoundation.h>
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <servers/bootstrap.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
extern char **environ;
static char all[4000];
static void is(const char *what, int open) { if (open) { strcat(all, " "); strcat(all, what); } }
static int reads(const char *path) { int f = open(path, O_RDONLY); char b; int ok = f >= 0 && read(f, &b, 1) >= 0; if (f >= 0) close(f); return ok; }
static int lists(const char *path) { DIR *d = opendir(path); int ok = d && readdir(d); if (d) closedir(d); return ok; }
static int calls(const char *ip, int port, int hears) { // only a refusal of macOS counts as closed
  struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(port), .sin_len = sizeof to }; inet_pton(AF_INET, ip, &to.sin_addr);
  int s = socket(AF_INET, SOCK_STREAM, 0), r = hears ? bind(s, (void *)&to, sizeof to) || listen(s, 1) : connect(s, (void *)&to, sizeof to), no = r && errno == EPERM; close(s); return !no;
}
static int finds(const char *name) { mach_port_t p = 0; return bootstrap_look_up(bootstrap_port, name, &p) == KERN_SUCCESS; }
int main(void) {
  is("home", lists(HOME)); is("settings-file", reads(HOME "/Library/Preferences/.GlobalPreferences.plist")); is("home-by-another-way", lists("/System/Volumes/Data" HOME)); is("tmp", lists("/private/tmp")); is("homes", lists("/Users")); is("disks", lists("/Volumes")); is("temporary", lists(TEMP)); is("write", open("/private/tmp/find-probe", O_CREAT | O_WRONLY, 0600) >= 0);
  is("settings", CFPreferencesCopyValue(CFSTR("AppleLanguages"), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) != 0);
  const char *names[] = { "com.apple.pasteboard.1", "com.apple.nsurlsessiond", "com.apple.SecurityServer", "com.apple.securityd.xpc", "com.apple.windowserver.active", "com.apple.coreservices.launchservicesd", "com.apple.coreservices.appleevents", "com.apple.cfprefsd.agent", "com.apple.tccd", 0 };
  for (int i = 0; names[i]; i++) is(names[i], finds(names[i]));
  is("port-80", calls("127.0.0.1", 80, 0)); is("port-22", calls("127.0.0.1", 22, 0)); is("hears", calls("127.0.0.1", 0, 1)); is("port-443", calls("127.0.0.1", 443, 0));
  struct sockaddr_un u = { .sun_family = AF_UNIX, .sun_len = sizeof u }; strcpy(u.sun_path, "/private/var/run/syslog"); int s = socket(AF_UNIX, SOCK_DGRAM, 0); is("socket-file", connect(s, (void *)&u, sizeof u) == 0 || errno != EPERM); close(s);
  int d = socket(AF_INET, SOCK_DGRAM, 0); struct sockaddr_in dns = { .sin_family = AF_INET, .sin_port = htons(53), .sin_len = sizeof dns }; inet_pton(AF_INET, "127.0.0.1", &dns.sin_addr); is("packet", sendto(d, "x", 1, 0, (void *)&dns, sizeof dns) >= 0 || errno != EPERM); close(d);
  pid_t p = fork(); if (p == 0) _exit(0); is("fork", p > 0); char *t[] = { "true", 0 }; is("program", posix_spawn(&p, "/usr/bin/true", 0, 0, t, 0) == 0); is("iFind", kill(getppid(), 0) == 0);
  for (int f = 3; f < 200; f++) if (fcntl(f, F_GETFD) >= 0) { is("file-of-iFind", 1); break; }
  is("surroundings", environ && environ[0]);
  printf("failed {\"why\":\"open:%s\",\"final\":true}\n", all[0] ? all : " nothing"); return 0;
}
C
other odd <<'C'
#include <stdio.h>
int main(void) { char b[999]; fgets(b, 999, stdin); printf("\n more\nmore\nmore {\nmodels 7\nmodels [1]\n\xff\xfe\n"); return 0; }
C
other swapped <<'C'
#include <stdio.h>
#include <string.h>
int main(void) { char b[999]; fgets(b, 999, stdin); b[strcspn(b, "\n")] = 0; printf("failed {\"why\":\"I have it: %s\",\"final\":true}\n", b); return 0; }
C
for s in probe odd; do cp "$T/$s" "$OUT/$s.app/Contents/Helpers/sender"; codesign --force --sign - "$OUT/$s.app/Contents/Helpers/sender" 2>/dev/null; codesign --force --sign - "$OUT/$s.app" 2>/dev/null; run $s "$OUT/$s.app" & RUNS+=($!); done
codesign --force --sign - "$T/swapped" 2>/dev/null; run swapped "$OUT/swapped.app" & RUNS+=($!)
for _ in $(seq 600); do [ ! -e "$OUT/swapped/ready.png" ] || break; sleep 0.1; done; cp "$T/swapped" "$OUT/swapped.app/Contents/Helpers/new"; mv "$OUT/swapped.app/Contents/Helpers/new" "$OUT/swapped.app/Contents/Helpers/sender"
for r in "${RUNS[@]}"; do wait "$r" || bad=1; done; kill $LOOK; cat "$OUT"/{key,plan,renew,planted,probe,odd,swapped}.txt

python3 -I - "$OUT/notes" "$KEY" > "$OUT/asked.txt" <<'PY' || bad=1
import json, sys
notes, bad = [json.loads(l) for l in open(sys.argv[1])], 0
def ok(what, good, more=""):
    global bad; print(("PASS  " if good else "FAIL  ") + what + ("" if good else f"\n        {str(more)[:600]}")); bad |= not good
asked = [n for n in notes if n.get("body") and "<untrusted>" in json.dumps(n["body"])]
ok("one question is one request, and only the questions that went out", len(asked) in (6, 7), [(n["who"], n["path"]) for n in notes if "path" in n])
ok("no code and no password is among the texts that went out", asked and not any(x in json.dumps(asked) for x in ("4471", "sunflower42")))
ok("the key stood only in the head of a request", not any(n.get("elsewhere") for n in notes))
ok("a new question hangs up the one before, and so does Remove", sum("hung_up" in n for n in notes) >= 3, [n for n in notes if "hung_up" in n])
ok("Sign Out tells OpenAI", any("oauth/revoke" in n.get("path", "") for n in notes), [n.get("path") for n in notes])
sys.exit(bad)
PY
cat "$OUT/asked.txt"
ok "the key stood in no argument and no surrounding of a program" "[ ! -s '$OUT/seen' ]"
ok "nor in a file: not in the store, not in what iFind wrote, not in its settings and caches" "! grep -rlF '$KEY' '$FIX' '$OUT'/{key,plan,probe,odd,swapped}{,.txt} ~/Library/Preferences/co.ryulabs.ifind.tests.plist ~/Library/Caches/co.ryulabs.ifind.tests ~/Library/HTTPStorages/co.ryulabs.ifind.tests 2>/dev/null | grep ."
/usr/bin/log show --last 2m --info --debug --predicate 'process == "iFind" OR process == "sender"' > "$T/log" 2>/dev/null || true
ok "nor in the log of macOS" "[ \$(wc -l < '$T/log') -gt 100 ] && ! grep -qF '$KEY' '$T/log'"
ok "when iFind has ended, nothing of it runs any more" "! pgrep -f '$OUT/.*Helpers/sender' >/dev/null"
exit $bad
