#!/bin/bash
# An older iFind brings itself up to date, with the very updater and the very Sparkle of the app that people get, against a made-up page on this Mac. A small program without a window stands in for iFind (update-host.swift): it has no texts
# and an id of its own, so nothing of this reaches the iFind that is installed here. macOS lets Sparkle in only with a certificate, so without one there is nothing to test. No window, about 40 seconds.
# Usage: mac/e2e/update.sh OUT_DIR [iFind.app]     ONLY="good off": only these cases, by their names below
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"; APP="${2:-mac/build/iFind.app}"
[[ "$(codesign -d --verbose=2 "$APP" 2>&1)" =~ TeamIdentifier=[A-Z0-9]{10} ]] || { echo "SKIP  updates: this app has no certificate, so it never looks for one"; exit 0; }
W="$(cd "$(mktemp -d)" && pwd -P)"; trap 'pkill -f "^$W/" 2>/dev/null || true; rm -rf "$W"' EXIT
swiftc -O -parse-as-library -D IFIND_TESTS -target arm64-apple-macosx26.0 mac/Seal.swift mac/Updates.swift mac/e2e/update-host.swift -o "$W/host" 2>/dev/null & A=$!
swiftc -D IFIND_TESTS mac/key/key.swift -o "$W/key" & wait $! $A
python3 -I - "$W" "$OUT" "$PWD/$APP" "$PWD/mac/build.sh" <<'PY'
import json, os, plistlib, re, shutil, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
W, OUT, APP, BUILD = sys.argv[1:]; bad = 0; HOME = os.path.expanduser("~"); ID = "co.ryulabs.ifind.updated"
def ok(what, good, detail=""):
    global bad; print(("PASS  " if good else "FAIL  ") + what + ("" if good else f"\n        {str(detail)[:900]}"), flush=True); bad |= not good
def run(*a, **k): return subprocess.run(a, capture_output=True, text=True, **k)
def key(*a): return run(W + "/key", *a).stdout.strip()

# The page: every address gives a way to a second server name, as our page does with the file of the newest release, and every answer brings a cookie.
asked, files = [], {}
class Page(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        asked.append((self.path, {k.lower(): v for k, v in self.headers.items()}))
        case, _, name = self.path[1:].partition("/"); say = lambda code, data=b"", **h: (self.send_response(code), [self.send_header(k, v) for k, v in {"Content-Length": len(data), "Set-Cookie": "_octo=a-number-for-a-year; Max-Age=31536000; Path=/", **h}.items()], self.end_headers(), self.wfile.write(data))
        if case == "silent": time.sleep(20); return
        if name == "appcast.xml": return say(302, Location=f"http://localhost:{PORT}/{case}/newest.xml")
        data = files.get(self.path); say(200, data) if data is not None else say(404)
server = ThreadingHTTPServer(("127.0.0.1", 0), Page); server.daemon_threads = True; server.handle_error = lambda *a: None; PORT = server.server_address[1]; threading.Thread(target=server.serve_forever, daemon=True).start()

SAYS = re.search(r'LOOKS="(<key>SUFeedURL.*?)"\nfi', open(BUILD).read(), re.S)[1].replace("$PUBLIC", key("public")) # what build.sh writes into the app for people
def app(folder, case, version, offered=True): # the app that people get, without its model, with the stand-in for iFind, signed as build.sh signs
    raw = f"{W}/raw/{case}-{version}-{len(os.listdir(W))}{time.time_ns()}"; os.makedirs(raw); shutil.copytree(APP, raw + "/iFind.app", symlinks=True, ignore=shutil.ignore_patterns("Meaning.mlmodelc", "avatar-colors", "_CodeSignature")); c = raw + "/iFind.app/Contents"
    shutil.copy(W + "/host", c + "/MacOS/iFind"); info = plistlib.load(open(c + "/Info.plist", "rb")); [info.pop(k) for k in list(info) if k.startswith("SU")]
    info |= {"CFBundleVersion": str(version), "CFBundleShortVersionString": f"0.{version}"}
    if offered: info |= plistlib.loads(f'<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>{SAYS.replace("$FEED", f"http://127.0.0.1:{PORT}/{case}/appcast.xml")}</dict></plist>'.encode()); assert info["SUVerifyUpdateBeforeExtraction"] and not info["SUAllowsPackageUpdates"]
    plistlib.dump(info, open(c + "/Info.plist", "wb")); os.makedirs(folder, exist_ok=True); r = run("bash", BUILD, "--doors", raw + "/iFind.app", folder, f"{ID}.{case}"); assert r.returncode == 0, r.stderr
    return folder + "/iFind.app"
def box(case, version): # the .dmg of a version
    d = f"{W}/box/{case}-{version}"; app(d, case, version); r = run("hdiutil", "create", "-quiet", "-volname", "iFind", "-srcfolder", d, "-format", "UDZO", d + ".dmg"); assert r.returncode == 0, r.stderr; return d + ".dmg"
def feed(case, says, dmg=None, signed=None, spoil=False):
    data = open(dmg, "rb").read(); mark = re.sub(r'length="\d+"', f'length="{len(data)}"', key("sign", signed or dmg))
    if spoil: b = bytearray(data); b[len(b) // 2] ^= 1; data = bytes(b)
    files[f"/{case}/iFind.dmg"] = data
    files[f"/{case}/newest.xml"] = f'<?xml version="1.0" encoding="utf-8"?><rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><title>iFind</title><sparkle:version>{says}</sparkle:version><sparkle:shortVersionString>0.{says}</sparkle:shortVersionString><enclosure url="http://localhost:{PORT}/{case}/iFind.dmg" type="application/octet-stream" {mark}/></item></channel></rss>'.encode()
class Old:
    """An iFind 0.6 that runs in a folder of its own."""
    all = []
    def __init__(self, case, offered=True, settings=()):
        Old.all.append(self)
        self.case, self.at = case, f"{W}/{case}"; self.app = app(self.at, case, 6, offered)
        for k, v in settings: run("defaults", "write", f"{ID}.{case}", k, v)
        self.rule = re.search(r"designated => (.*)", run("codesign", "-d", "-r-", self.app).stdout)[1]
        self.start(); self.until("start 6")
    def start(self): self.p = subprocess.Popen([self.app + "/Contents/MacOS/iFind"], stdout=subprocess.DEVNULL, stderr=open(self.at + "/err", "w"), env={"HOME": HOME, "PATH": "/usr/bin:/bin"}); threading.Thread(target=self.p.wait, daemon=True).start() # collected at once, as launchd does: else it looks alive to whoever waits for its end
    def clean(self): # it takes its own data away: macOS asks somebody when another program does
        if run("pgrep", "-f", f"^{self.app}/Contents/MacOS/iFind").returncode == 0: self.order("clean")
        else: open(self.at + "/orders", "w").write("clean\n"); self.start()
        self.until("clean", 5)
    def order(self, *what): open(self.at + "/orders", "a").write("".join(w + "\n" for w in what)); return self
    def log(self): return open(self.at + "/log").read() if os.path.exists(self.at + "/log") else ""
    def until(self, line, wait=15):
        end = time.time() + wait
        while line not in self.log() and time.time() < end: time.sleep(0.05)
        return line in self.log()
    def once(self, line): time.sleep(12); return self.log().count(line) == 1 # for ten seconds after the end of the old one, a small shell looks whether one runs: it must not start a second one
    def looks(self): return run("pgrep", "-f", f"^{self.app}/Contents/Helpers/updater").returncode == 0
    def over(self, wait=15): # its updater has ended
        end = time.time() + wait; time.sleep(0.5)
        while self.looks() and time.time() < end: time.sleep(0.05)
        return not self.looks()
    def there(self): return plistlib.load(open(self.app + "/Contents/Info.plist", "rb"))["CFBundleVersion"] if os.path.exists(self.app + "/Contents/Info.plist") else "none"
    def becomes(self, version, wait=15):
        end = time.time() + wait
        while self.there() != str(version) and time.time() < end: time.sleep(0.05)
        return self.there() == str(version)
def calls(case): return [p for p, _ in asked if p.startswith(f"/{case}/")]
def refused(o, last="iFind.dmg"): return o.over() and "ready" not in o.log() and o.there() == "6" and o.p.poll() is None and calls(o.case)[-1:] == [f"/{o.case}/{last}"] # and it did ask for the last thing before the no

def good():
    feed("good", 7, box("good", 7)); o = Old("good").order("look"); r = o.until("ready 0.7"); before = o.there(); o.order("now"); back = o.until("start 7"); o.p.wait(5); one = o.once("start 7")
    same = run("codesign", "--verify", "--deep", "--strict", f"-R={o.rule}", o.app); o.order("look"); o.over(); o.order("quit")
    return [("an older version brings the new one, and waits with it", r and before == "6", o.log()), ("then it goes in, and iFind comes back by itself, as the new one, in the same place", back and one and o.becomes(7), o.log()), ("it knows that it only came back, and all its data is there", "start 7, came back true, kept by 6, updates true true" in o.log(), o.log()),
            ("for macOS it is the same app, so what it may stays: its id and its certificate fit the rule of the old one, and the signature holds", same.returncode == 0, same.stderr), ("the next look finds nothing newer", o.log().count("ready") == 1, o.log())]
def quits():
    feed("quits", 7, box("quits", 7)); o = Old("quits").order("look"); r = o.until("ready 0.7"); o.order("quit"); done = o.becomes(7); time.sleep(1.5)
    return [("without a word it goes in when iFind is quit, and iFind stays closed", r and done and "start 7" not in o.log(), o.log())]
def nobody():
    feed("nobody", 7, box("nobody", 7)); o = Old("nobody").order("start"); r = o.until("ready 0.7"); time.sleep(1.2); waits = "start 7" not in o.log(); o.order("nobody"); back = o.until("start 7"); time.sleep(1.5); o.order("quit"); closed = o.once("start 7")
    return [("it looks by itself after its start, waits while somebody is at the Mac, and goes in when nobody is", r and waits and back, o.log()), ("who quits the new one a moment later has quit it", back and closed, o.log())]
def emptied(): # somebody empties the caches while the new version waits there
    feed("emptied", 7, box("emptied", 7)); o = Old("emptied").order("look"); r = o.until("ready 0.7"); waits = f"{HOME}/Library/Caches/{ID}.emptied/org.sparkle-project.Sparkle/Installation"; there = os.path.isdir(waits); shutil.rmtree(waits, ignore_errors=True)
    o.order("now"); o.p.wait(10); back = o.until("start 6, came back true", 20); first = (o.there(), o.log()); end = time.time() + 15
    while o.log().count("ready 0.7") < 2 and time.time() < end: time.sleep(0.05)
    o.order("nobody"); time.sleep(3); alone = o.log().count("ready 0.7") == 2 and "start 7" not in o.log(); o.order("now"); then = o.until("start 7") and o.once("start 7"); o.order("quit")
    return [("when the new version is gone from the caches, the old iFind comes back by itself", r and there and back and first[0] == "6", (there, first)), ("after that it does not try again by itself on the same day, or it would go and come back all night", alone, o.log()), ("a click still puts it in", then and o.becomes(7), o.log())]
def asleep(): # a word stands on the panel, and somebody closes the MacBook right after the last touch
    feed("asleep", 7, box("asleep", 7)); o = Old("asleep").order("typed", "start"); r = o.until("ready 0.7"); o.order("left"); time.sleep(1.5); o.order("sleep 7"); time.sleep(1); stays = o.there() == "6"
    o.order("left", "sleep 7"); time.sleep(1); again = o.there() == "6"; o.order("sleep 2", "left"); goes = o.until("start 7") and o.once("start 7")
    return [("a typed word stays for seven hours of sleep, and after a touch for seven more", r and stays and again, o.log()), ("after nine hours without a touch the new version goes in at the end of the sleep, also when somebody types the password a moment later", goes, o.log())]
def awake():
    feed("awake", 7, box("awake", 7)); o = Old("awake").order("typed", "start"); r = o.until("ready 0.7"); o.order("left"); time.sleep(1.5); stays = o.there() == "6"; o.order("hours 9"); goes = o.until("start 7") and o.once("start 7")
    return [("and so it does on a Mac that never sleeps", r and stays and goes, o.log())]
def welcome(): # the steps of the welcome are open: who quits iFind then is System Settings, and it wants iFind back at once. But not when the installer does it
    feed("welcome", 7, box("welcome", 7)); o = Old("welcome").order("welcome", "look"); r = o.until("ready 0.7"); o.order("now"); back = o.until("start 7") and o.once("start 7")
    return [("a new version that goes in while the welcome is open is not taken for a Quit & Reopen, and only the new iFind starts", r and back and "opens again" not in o.log() and o.log().count("start") == 2, o.log())]
def reopen():
    o = Old("reopen").order("welcome"); time.sleep(0.3); end = run(W + "/host", "end", str(o.p.pid)); o.p.wait(5)
    return [("without a new version, iFind opens again at once when another program quits it there", end.returncode == 0 and o.until("opens again") and o.until("came back false, kept by 6", 5), (end.returncode, o.log()))]
def byhand():
    feed("byhand", 7, box("byhand", 7)); o = Old("byhand").order("look"); r = o.until("ready 0.7"); os.rename(o.app, o.at + "/old.app"); shutil.copytree(app(W + "/newer", "byhand", 8), o.app, symlinks=True); o.order("forget", "quit"); o.p.wait(5); time.sleep(2)
    return [("one that somebody puts there by hand stays, also when an older one waits for the quit", r and o.there() == "8", o.there())]
def off():
    feed("off", 7, box("off", 7)); o = Old("off").order("off", "start", "look"); time.sleep(3); none = not calls("off") and not o.looks(); o.order("on"); then = o.until("ready 0.7"); o.order("off"); ended = o.over(5); o.order("quit"); o.p.wait(5); time.sleep(1.5); same = o.there() == "6"; o.start(); stays = o.until("start 6, came back false, kept by 6, updates true false")
    return [("switched off, its program never starts and nobody is asked", none, calls("off")), ("switched on again, it looks at once, and off ends it at once", then and ended, o.log()), ("off is also for the version that waits: it does not go in at the quit, and off stays off after a restart", same and stays, (o.log(), o.p.poll(), open(o.at + "/err").read()[-300:], o.there()))]
def again():
    feed("again", 7, box("again", 7)); o = Old("again").order("look"); r = o.until("ready 0.7"); o.order("quit"); o.p.wait(5); open(o.at + "/orders", "w").close(); o.start(); new = o.until("start 7, came back false, kept by 6")
    return [("who opens it again at the very moment when the new version goes in gets the new one", r and new, (o.log(), open(o.at + "/err").read()[-300:], o.there()))]
def mine(): o = Old("mine", offered=False).order("start", "look"); time.sleep(2); return [("an iFind that somebody built has no address and asks nobody", not calls("mine") and not o.looks() and "updates false" in o.log(), o.log())]
def liar(): feed("liar", 9, box("liar", 5)); return [("one that calls itself newer and is older is refused, also with our signature", refused(Old("liar").order("look")), "")]
def wrong(): feed("wrong", 7, box("wrong", 7), signed=APP + "/Contents/Info.plist"); return [("a signature of ours that belongs to something else is refused", refused(Old("wrong").order("look")), "")]
def spoilt(): feed("spoilt", 7, box("spoilt", 7), spoil=True); return [("a file with one other bit is refused", refused(Old("spoilt").order("look")), "")]
def same(): feed("same", 6, box("same", 6)); o = Old("same").order("look"); a = refused(o, "newest.xml"); o.order("look"); return [("the same version is no news, and the file is not even loaded", refused(o, "newest.xml") and a and "/same/iFind.dmg" not in calls("same"), calls("same"))]
def rubbish(): files["/rubbish/newest.xml"] = b"<html>\0\xff" * 700_000; return [("5 MB of rubbish in place of the feed is nothing", refused(Old("rubbish").order("look"), "newest.xml"), "")]
def gone(): return [("no feed at all is nothing", refused(Old("gone").order("look"), "newest.xml"), "")]
def silent(): o = Old("silent").order("look"); time.sleep(3); alive = o.p.poll() is None and o.looks(); o.order("quit"); o.p.wait(5); return [("a page that says nothing holds up nobody, and the program ends with iFind", alive and o.over(5), o.log())]
def settings():
    feed("settings", 6, box("settings", 6)); feed("evil", 7, box("settings", 7)); o = Old("settings", settings=[("SUFeedURL", f"http://127.0.0.1:{PORT}/evil/appcast.xml"), ("SUEnableSystemProfiling", "1"), ("SUSendProfileInfo", "1")]).order("look")
    return [("another program cannot send it to another address through its settings", refused(o, "newest.xml") and not calls("evil"), asked)]
def tried(c):
    try: return c()
    except Exception as e: return [(f"the case {c.__name__} got to its end", False, f"{type(e).__name__} / " + (open(f"{W}/{c.__name__}/log").read() if os.path.exists(f"{W}/{c.__name__}/log") else "no log"))]
cases = [good, emptied, asleep, awake, nobody, welcome, reopen, quits, byhand, off, again, mine, liar, wrong, spoilt, same, rubbish, gone, silent, settings]; only = os.environ.get("ONLY", "").split(); cases = [c for c in cases if not only or c.__name__ in only]
try:
    with ThreadPoolExecutor(5) as pool:
        for lines in [f.result() for f in [pool.submit(tried, c) for c in cases]]: [ok(*l) for l in lines]
    heads = [h for _, h in asked]
    ok("who is asked learns nothing: it says iFind and English, and no version, no cookie and no word in the address", heads and all(h["user-agent"] == "iFind" and h.get("accept-language") == "en" and "cookie" not in h for h in heads) and not any("?" in p for p, _ in asked), [h for h in heads if h["user-agent"] != "iFind" or "cookie" in h or h.get("accept-language") != "en"][:2])
    ok("nor anything else that differs from Mac to Mac", {k for h in heads for k in h} <= {"host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "cache-control", "pragma", "priority"}, {k for h in heads for k in h})
    json.dump(asked, open(OUT + "/asked.json", "w"), indent=1)
finally:
    with ThreadPoolExecutor(13) as pool: list(pool.map(Old.clean, Old.all))
    run("pkill", "-f", f"^{W}/")
    for o in Old.all:
        i = f"{ID}.{o.case}"; run("defaults", "delete", i); shutil.rmtree(f"{HOME}/Library/Caches/{i}", ignore_errors=True)
        if os.path.exists(f"{HOME}/Library/Preferences/{i}.plist"): os.remove(f"{HOME}/Library/Preferences/{i}.plist")
sys.exit(bad)
PY
