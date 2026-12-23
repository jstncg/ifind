#!/bin/bash
# iFind never calls the internet. This fails when somebody adds a way to do that. One program beside it does, for a question of Ask alone: Contents/Helpers/sender. It may call the companies that are
# named here, and nobody else, and iFind starts it only in its cage (Ask.swift).
#   1  The source names nothing that can make a call.
#   2  The finished app uses nothing of macOS that can.
#   3  The app reads made-up chats while macOS ends it at its first call. Somebody "sent" files with internet addresses inside.
#      Then its page tries ten ways out. A small server on this Mac counts what arrives: it has to be nothing.
# Usage: mac/e2e/no-network.sh iFind.app [the same app built for tests: mac/build.sh --tests]     Without the second one it leaves part 3 out. Shows no window.
set -uo pipefail
cd "$(dirname "$0")/../.."
APP="${1:?iFind.app}"; TESTS="${2:-}"; bad=0
for a in "$APP" ${TESTS:+"$TESTS"}; do [ -x "$a/Contents/MacOS/iFind" ] || { echo "no app at $a"; exit 2; }; done
work=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$work"' EXIT
result() { if [ -z "$2" ]; then echo "PASS  $1"; else echo "FAIL  $1"; echo "$2" | cut -c1-200 | sed 's/^/        /'; bad=1; fi; }

# 1. The source: exactly the files that build.sh puts into the app. What calls the internet, iCloud and other devices, by name, and every web address.
swift=$(grep -oE '[A-Za-z]+\.swift' mac/build.sh | sort -u | sed 's|^|mac/|'); helper=$(grep -oE '[a-z-]+\.m\b' mac/build.sh | sort -u | sed 's|^|mac/|'); web=$(cd web && ls mac/* src/{engine,lexicon,query}.js)
result "this test reads the very files that are in the app" "$(diff <(echo "$swift") <(ls mac/*.swift | sort) 2>&1; grep -qF 'ls mac/* src/{engine,lexicon,query}.js' mac/build.sh || echo "build.sh takes other files of the page now: name them here too")"
swift=$(grep -vx -e mac/sender.swift -e mac/updater.swift <<< "$swift")
code='URLSession|URLConnection|NWConnection|NWListener|NWBrowser|NWPath|CFNetwork|CFSocket|CFHTTP|CFStreamCreatePair|import +Network|getaddrinfo|gethostbyname|DNSService|(^|[^a-zA-Z])(socket|connect|sendto) *\('
code="$code"'|LPMetadataProvider|CloudKit|CKContainer|NSUbiquitous|CloudDocs|MCSession|NSSharingService|CLGeocoder|MKMapSnapshotter|MKLocalSearch|getStreamsToHost|"https?:|(contentsOf|url): *URL\(string'
# Two addresses stand in iFind, and both only open in the browser, after a click: the page of OpenAI for the sign-in, and the code of iFind, a link in the About window.
door='static let door = (ChatDB.env\["IFIND_ASK_SERVER"\].map \{ \$0 \+ "/auth.openai.com/" \} \?\? )?"https://auth\.openai\.com/"(, out = "")?$'
result "the source of the app names no way to the internet" "$(grep -nE "$code" $swift $helper | grep -vE "^mac/Ask.swift:[0-9]+: +$door" | grep -vE '^mac/main.swift:[0-9]+: +static let source = "https://github\.com/jstncg/ifind" //')"
# Every line that opens or starts something, or gets a function by its name, stands here once more. Whoever adds or changes one adds it here, so somebody reads it.
gates='Outside\.(open|show)|NSWorkspace\.shared\.(open|activateFile|selectFile|launch)|posix_spawnp? *\(|Seal\.(ask|keep|leave) *\(|Process *\( *\)|NSTask|launchPath|executableURL|NSUserUnixTask|dlsym *\(|dlopen *\(|(^|[^a-zA-Z])(system|popen|execv[a-z]*|fork) *\('
gates="$gates"'|(Data|String|Image|Dictionary|Array|Document|MLModel|Asset|Player|Stream|Sound) *\( *(contentsOf|url|byReferencing): |loadFileURL|\.load\(URLRequest|NSAppleScript|OSAScript|AESend|NSUserScriptTask|NSUserAutomatorTask|NSAppleEventDescriptor *\( *eventClass|\.sendEvent *\( *options'
cat > "$work/known" <<'LINES'
.flatMap { dlsym($0, "IMFormattedDisplayStringForID") }.map { unsafeBitCast($0, to: Format.self) }
NSWorkspace.shared.openApplication(at: first, configuration: .init()) { _, _ in }
NSWorkspace.shared.openApplication(at: messages, configuration: NSWorkspace.OpenConfiguration()) { _, _ in DispatchQueue.main.async { self.settle(until: CACurrentMediaTime() + 3) } }
NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
Outside.open(copy)
Seal.ask("/usr/bin/unzip", ["-p", "/dev/fd/0"] + parts, about: url.path) ?? Data()
Seal.leave("/bin/sh", ["-c", (ifNobodyDoes ? "i=0; while /bin/kill -0 $0 2>/dev/null; do [ $((i+=1)) -lt 600 ] || exit; /bin/sleep 0.1; done; for i in 1 2 3 4 5 6 7 8 9 10; do /bin/sleep 1; /bin/ps -xwwo comm= | /usr/bin/grep -Fxq \"$1\" && exit; done" : "while /bin/kill -0 $0 2>/dev/null; do /bin/sleep 0.05; done") + "; shift; for i in 1 2 3 4 5 6 7 8; do /usr/bin/open \"$@\" && exit; /bin/sleep 0.3; done", "\(getpid())", Bundle.main.executablePath ?? ""] + words)
case "html", "htm": return cut(plain((try? Data(contentsOf: url)) ?? Data()))
case .open(let page): if page.absoluteString.hasPrefix(Errand.door) { Outside.open(page) } else { cancel(); joined(nil, "The sign-in did not work.") }
child = Seal.keep(Bundle.main.bundlePath + "/Contents/Helpers/updater", [], quiet: 14_400) { more in
dlopen("/System/iOSSupport/System/Library/Frameworks/ContactsUI.framework/ContactsUI", RTLD_NOW);
do { _ = try event(to: NSAppleEventDescriptor(bundleIdentifier: app), id, bounds).sendEvent(options: [.waitForReply, .neverInteract], timeout: 3); return noErr }
for url in [place, inApp] { if let url, let model = try? MLModel(contentsOf: url, configuration: c) { return Model(model: model) } }
func loadPage() { web.load(URLRequest(url: AppDelegate.page)) }
func says(_ app: URL) -> String { (try? String(contentsOf: app.appendingPathComponent("Contents/MacOS/iFind"), encoding: .utf8)) ?? "" }
guard disclaim(&how, 1) == 0, posix_spawn(&pid, program, &files, &how, &words, &variables) == 0 else { return nil }
guard input >= 0, let disclaim = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim").map({ unsafeBitCast($0, to: Disclaim.self) }) else { return nil }
guard kind == "openFile", safe, let copy = copied(url) else { return Outside.show(url) }
guard let call = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
guard let doc = PDFDocument(url: url) else { return Found() }
guard let said = Seal.ask(tool.path), let got = try? JSONSerialization.jsonObject(with: said) as? [String: [String: String]],
guard let started = Seal.keep("/usr/bin/sandbox-exec", ["-p", Errand.cage(who), Errand.sender, who], quiet: who == "plan" ? 330 : 130, heard: { self.hear($0) }) else { fail(); return ended.leave() }
guard let url = Bundle.main.url(forResource: "words", withExtension: "txt"), let all = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
guard type?.conforms(to: .text) == true || ["txt", "md", "csv", "json", "vcf", "ics", "srt", "log"].contains(end), size < 5_000_000, let data = try? Data(contentsOf: url) else { return Found() }
if LiveTest.on { LiveTest.opened(link); bringMessages() } else { Outside.open(url) }
if LiveTest.on { LiveTest.opened(url.absoluteString, again: true) } else { Outside.open(url) }
if Seal.ask("/bin/sh", ["-c", "/usr/bin/open -n \"$0\" && echo yes", place.path]) == Data("yes\n".utf8) { return true }
if let find = Bundle.main.executablePath { _ = Seal.ask(find, ["--quiet", "--prepare"]) }
if let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image) || type.conforms(to: .pdf), let data = try? Data(contentsOf: file) { item.setData(data, forType: .init(type.identifier)) }
if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (page ?? (byFolder ? "FilesAndFolders" : "AllFiles"))) { Outside.open(url) { pageSince = Date() } }
if madeUp { return file.flatMap { try? CNContactVCardSerialization.contacts(with: Data(contentsOf: $0)) } ?? [] }
if new.values.contains(true) { _ = Seal.ask("/bin/rm", ["-rf"] + all.keys.filter { new[$0] == false || place != nil && new[$0] == nil }.map(\.path)) }
let helper = Process(); (helper.executableURL, helper.arguments) = (URL(fileURLWithPath: "/bin/sh"), ["-c", "sleep 2; true", "--prepare"]); try? helper.run(); usleep(100_000)
let i = add(try? Data(contentsOf: URL(fileURLWithPath: path))) {
let index = add(person?.photo?()) ?? keys.lazy.compactMap { shared[$0] }.first.flatMap { add(try? Data(contentsOf: $0)) }
let ok = data != nil && file.flatMap { try? Data(contentsOf: $0) } == data && file?.path.contains("Group Containers") == false
let p = Process()
let p = Process()
let set = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAESetData), targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
out = try? Data(contentsOf: file.deletingLastPathComponent()
p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
private static func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
private static let format: Format? = dlopen("/System/Library/PrivateFrameworks/IMFoundation.framework/IMFoundation", RTLD_NOW)
private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
return cut((try? NSAttributedString(url: url, options: [.documentType: kinds[end]!], documentAttributes: nil))?.string ?? "")
return places.lazy.compactMap { NSDictionary(contentsOf: home.appendingPathComponent($0))?[key] }.first
return program.lastPathComponent == Bundle.main.executableURL?.lastPathComponent ? program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL : nil
static func build(_ app: URL) -> String { (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String) ?? "0" }
static func forget() { _ = Seal.ask("/bin/launchctl", ["remove", (Bundle.main.bundleIdentifier ?? "") + "-sparkle-updater"]) }
guard let then else { if !testing { NSWorkspace.shared.open(url) }; return }
if !testing { NSWorkspace.shared.open(url, configuration: .init()) { _, _ in DispatchQueue.main.async(execute: then) } } else { then() }
static func show(_ file: URL) { last = file; if !testing { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
LINES
result "it opens and starts exactly what stands in this test (<: new in the app, >: gone)" "$(diff <(grep -hE "$gates" $swift $helper | sed -E 's/^ +//; s| +// .*$||' | sort) <(sort "$work/known") | grep '^[<>]')"
# The program that sends. A new address stands here too, so somebody reads it. The first word of all of them is "https://", in one place, and only a test build can change that (doors.sh looks for its words).
cat > "$work/known" <<'LINES'
127.0.0.1
api.anthropic.com/v1
api.deepseek.com
api.grok.com/v1
api.groq.com/openai/v1
api.mistral.ai/v1
api.openai.com/v1
auth.openai.com/.well-known/jwks.json
auth.openai.com/api/accounts/authorize?
auth.openai.com/api/accounts/oauth/
generativelanguage.googleapis.com/v1
https://api.openai.com/v1
https://auth.openai.com
openrouter.ai/api/v1
LINES
result "the one that sends knows the addresses of eight companies and no other" "$(diff <(grep -v '^ *//' mac/sender.swift | sed 's| // .*$||' | grep -oE '[A-Za-z0-9_$({:/.-]*[a-z0-9-]+\.(com|ai|org|net|io|dev|app|co|us|eu|uk|cn|me|xyz|info|cloud|chat|sh|gg|site|online|top|tech|ru|de)\b[A-Za-z0-9_/.?=-]*|[0-9]{1,3}(\.[0-9]{1,3}){3}' | LC_ALL=C sort -u) <(LC_ALL=C sort "$work/known") | grep '^[<>]'; grep -c 'web = "https://"' mac/sender.swift | grep -vx 1)"
result "it opens and starts nothing" "$(grep -nE "$gates" mac/sender.swift)"
# The program that brings a new version, with Sparkle. Where it asks stands in build.sh, once, and only the app for people has it.
result "the one that brings updates names no address, and build.sh one" "$(grep -v '^ *//' mac/updater.swift | grep -nE "https?:|$gates"; grep -c '^FEED=https://getifind.app/appcast.xml PUBLIC=' mac/build.sh | grep -vx 1; grep -oE "FEED=[^ ]*" mac/build.sh | sort -u | tail -n +2)"
result "iFind never loads Sparkle" "$(grep -nE "import +Sparkle|SPUUpdater|\.framework" $swift | grep -v "/System/")"
page='XMLHttpRequest|WebSocket|WebTransport|EventSource|sendBeacon|RTCPeer|importScripts|serviceWorker|<iframe|<form|<object|<embed|<link[^>]*https?:|@import|(src|action|poster) *= *.?https?:|url\(.?https?:|import.*https?:|new Image *\(|\.(src|srcset|href|action) *='
# A picture gets its address when its card comes near. One form is right, because its beginning stands in the line: the app itself. Any other .src counts, also beside it in one line.
result "the page of the app names none" "$(cd web && for f in $web; do sed 's|\.src = `ifind://app/file/| |g' "$f" | grep -nE "$page" | sed "s|^|$f:|"; done)"
result "it asks only the app itself (ifind://app)" "$(cd web && grep -noE 'fetch *\(.{0,20}' $web | grep -vE ':fetch\([`"]ifind://app/')"
# The browser gets a link when you ask for it, and Messages gets its own. Neither may carry more. Each call counts on its own, also two in one line.
result "it opens the link of a text, its place in Messages or an address on a map, and no other" "$(cd web && grep -noE 'openLink *\([^;]*;?|[`"'"'"']?kind[`"'"'"']? *: *[`"'"'"']open[`"'"'"'].{0,9}' $web | sed -E 's/^[^:]*:[0-9]+://' | grep -vxF -e 'openLink(url) { window.__opened = url;' -e 'openLink(url);' -e 'kind: "open", url });' -e 'kind: "open", url }); }' \
  -e 'openLink(`sms://open?message-guid=${encodeURIComponent(d.guid)}`);' -e 'openLink(`https://maps.apple.com/?q=${encodeURIComponent(r.address)}`);' -e 'openLink(/^https?:/i.test(r.url) ? r.url : `https://${r.url}`);')"
result "and for Ask one page more, where one sees the usage of the own plan" "$(cd web && grep -hoE 'openWeb *\([^;]*;' $web | grep -vxF -e 'openWeb(url) { openLink(url);' -e 'openWeb("https://chatgpt.com/settings/usage");')"

# 2. The finished app: what its programs ask of macOS. One name is fine: the answer that the app itself gives to its page has this class.
uses="" programs=""
while IFS= read -r f; do
  file -b "$f" | grep -q Mach-O || continue
  name="${f#"$APP/Contents/"}" asks=$(nm -m -u "$f") || asks=""
  programs+="$name$([ -n "$asks" ] || echo " cannot be read") "; case "$name" in Helpers/sender | Helpers/updater | Frameworks/Sparkle.framework/*) continue ;; esac
  uses+=$(grep -E 'from (CFNetwork|Network|CloudKit|MultipeerConnectivity)\)|URLSession|URLConnection|LPMetadataProvider| _(socket|connect|connectx|sendto|sendmsg|getaddrinfo|gethostbyname2?|res_n?query|DNSService[A-Za-z]*|nw_[a-z_]*|CFStreamCreatePair[A-Za-z]*|CFReadStreamCreateFor[A-Za-z]*) ' \
<<< "$asks" | grep -vF '_OBJC_CLASS_$_NSHTTPURLResponse ' | sed -E "s|^ *|$(basename "$f"): |")
done < <(find "$APP/Contents" -type f | LC_ALL=C sort)
S=Frameworks/Sparkle.framework/Versions/B
result "the finished app has these programs: iFind, the one for the colors, the one that sends, and the one that brings updates, with the three of Sparkle" "$([ "$programs" = "$S/Autoupdate $S/Sparkle $S/Updater.app/Contents/MacOS/Updater Helpers/sender Helpers/updater MacOS/avatar-colors MacOS/iFind " ] || echo "$programs")"
result "iFind and the one for the colors ask macOS for no connection, and are not linked with Sparkle" "$uses$(otool -L "$APP/Contents/MacOS/iFind" "$APP/Contents/MacOS/avatar-colors" | grep -i sparkle)"

# 3. The running app.
if [ -n "$TESTS" ]; then
  trap 'kill "$server"; wait "$server" 2>/dev/null; rm -rf "$work"' EXIT
  python3 -I - "$work" <<'PY' &
import os, socket, sys, threading
work = sys.argv[1]; tcp = socket.create_server(("127.0.0.1", 0)); port = tcp.getsockname()[1]; udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); udp.bind(("127.0.0.1", port))
def note(line): open(work + "/calls", "a").write(line + "\n")
def talk(c): # a connection counts, also when nobody says a word on it
    c.settimeout(2)
    try: line = c.recv(2000).split(b"\r\n")[0].decode("latin-1")
    except OSError: line = ""
    note(line or "a connection without words")
    try: c.sendall(b"HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"); c.close()
    except OSError: pass
def hear():
    while True: udp.recvfrom(2000); note("a packet (WebRTC)")
threading.Thread(target=hear, daemon=True).start()
open(work + "/new", "w").write(str(port)); os.rename(work + "/new", work + "/port")
while True: threading.Thread(target=talk, args=(tcp.accept()[0],), daemon=True).start()
PY
  server=$!; until [ -f "$work/port" ]; do sleep 0.1; done; at="http://127.0.0.1:$(cat "$work/port")"
  python3 fixtures/make_fixture.py "$work/chats" --media --filler 300 >/dev/null
  python3 -I - "$work" "$at" <<'PY'
import json, os, plistlib, sqlite3, sys, zipfile
work, at = sys.argv[1:]; db = sqlite3.connect(work + "/chats/chat.db"); sent = work + "/chats/Attachments/"
w = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"'; rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
page = lambda name: f"<h1>Hello</h1><img src='{at}/{name}'><link rel=stylesheet href='{at}/{name}'><script src='{at}/{name}'></script><iframe src='{at}/{name}'></iframe>"
traps = {"trap.html": ("text/html", page("html")), "trap.doc": ("application/msword", page("doc")), "trap.xls": ("application/vnd.ms-excel", page("xls")), # the last two: a page under another name
  "trap.svg": ("image/svg+xml", f"<svg xmlns='http://www.w3.org/2000/svg' width='99' height='99'><rect width='99' height='99'/><image href='{at}/svg' width='50' height='50'/></svg>"),
  "trap.webarchive": ("application/x-webarchive", plistlib.dumps({"WebMainResource": {"WebResourceData": page("webarchive").encode(), "WebResourceMIMEType": "text/html", "WebResourceTextEncodingName": "UTF-8", "WebResourceFrameName": "", "WebResourceURL": at + "/webarchive"}}).decode()),
  "trap.rtf": ("text/rtf", r'{\rtf1\ansi Hello {\*\template %s/rtf}{\field{\*\fldinst INCLUDEPICTURE "%s/rtf" \\d}{\fldrslt }}}' % (at, at)),
  "trap.eml": ("message/rfc822", f"From: a@example.com\r\nSubject: Hi\r\nMIME-Version: 1.0\r\nContent-Type: text/html\r\n\r\n{page('eml')}"),
  "trap.xml": ("text/xml", f"<?xml version='1.0'?><?xml-stylesheet type='text/xsl' href='{at}/xsl'?><!DOCTYPE a SYSTEM '{at}/dtd' [<!ENTITY e SYSTEM '{at}/entity'>]><a>&e;</a>"),
  "trap.webloc": ("application/x-webloc", plistlib.dumps({"URL": at + "/webloc"}).decode()), "trap.m3u8": ("application/vnd.apple.mpegurl", f"#EXTM3U\n#EXTINF:10,\n{at}/m3u8\n"),
  "trap.vcf": ("text/vcard", f"BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Robin Hale\r\nPHOTO;VALUE=uri:{at}/vcf\r\nEND:VCARD\r\n"), "trap.docx": ("application/vnd.openxmlformats-officedocument.wordprocessingml.document", None),
  "trap.ics": ("text/calendar", f"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:1\r\nDTSTART:20261224T100000Z\r\nSUMMARY:Party\r\nATTACH:{at}/ics\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"),
  "trap.pdf": ("application/pdf", f"%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R/OpenAction<</S/URI/URI({at}/pdf)>>>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 99 99]"
    f"/Resources<</XObject<</I 4 0 R>>>>/Contents 5 0 R>>endobj\n4 0 obj<</Type/XObject/Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/F<</FS/URL/F({at}/pdf)>>/Length 0>>stream\n\nendstream endobj\n"
    "5 0 obj<</Length 26>>stream\nq 9 0 0 9 0 0 cm /I Do Q  \nendstream endobj\ntrailer<</Root 1 0 R>>\n")}
for name, (_, inside) in traps.items():
    if inside: open(sent + name, "w").write(inside)
with zipfile.ZipFile(sent + "trap.docx", "w") as z:
    z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')
    z.writestr("_rels/.rels", f'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="r1" Type="{rel}/officeDocument" Target="word/document.xml"/></Relationships>')
    z.writestr("word/_rels/document.xml.rels", f'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="r2" Type="{rel}/attachedTemplate" Target="{at}/docx" TargetMode="External"/></Relationships>')
    z.writestr("word/document.xml", f'<?xml version="1.0"?><w:document {w}><w:body><w:p><w:r><w:t>Hello</w:t></w:r></w:p></w:body></w:document>')
date, chat = db.execute("SELECT max(date) FROM message").fetchone()[0], db.execute("SELECT min(ROWID) FROM chat").fetchone()[0]
ids = []
for i, (name, (mime, _)) in enumerate(traps.items()):
    m = db.execute("INSERT INTO message (guid, text, handle_id, date, is_from_me, cache_has_attachments, service, is_finished) VALUES (?, 'look at this', 1, ?, 0, 1, 'iMessage', 1)", (f"TRAP-{i}", date + i + 1)).lastrowid
    db.execute("INSERT INTO chat_message_join VALUES (?, ?, ?)", (chat, m, date + i + 1))
    a = db.execute("INSERT INTO attachment (guid, filename, mime_type, transfer_name, total_bytes) VALUES (?, ?, ?, ?, ?)", (f"TRAP-FILE-{i}", sent + name, mime, name, os.path.getsize(sent + name))).lastrowid
    db.execute("INSERT INTO message_attachment_join VALUES (?, ?)", (m, a)); ids.append(a)
db.commit()
ways = """(() => { const u = "%s/page-", t = (f) => { try { f(); } catch { /* it is not allowed, as it should be */ } }, add = (tag, set) => t(() => document.body.append(Object.assign(document.createElement(tag), set)));
t(() => fetch(u + "fetch", { mode: "no-cors" }).catch(() => {})); t(() => navigator.sendBeacon(u + "beacon", "x")); t(() => { const x = new XMLHttpRequest(); x.open("GET", u + "request"); x.send(); }); t(() => new WebSocket(u.replace("http", "ws") + "socket"));
t(() => new EventSource(u + "events")); add("img", { src: u + "picture" }); add("script", { src: u + "script" }); add("link", { rel: "stylesheet", href: u + "style" }); add("link", { rel: "preconnect", href: u });
t(() => { const c = new RTCPeerConnection({ iceServers: [{ urls: u.replace("http://", "stun:").replace("/page-", "") }] }); c.createDataChannel("x"); c.createOffer().then((o) => c.setLocalDescription(o)); }); return 1; })()""" % at
json.dump([{"wait": "window.__test && window.__loadMs > 0", "timeout": 90}, {"readAll": True}, {"wait": "window.__test.read() > 45", "timeout": 60},
           {"expect": "window.__test.read() > 45", "name": "it read the links, documents and photos", "detail": "String(window.__test.read())"},
           {"js": "window.__test.tabs('files')"}, {"sleep": 4.0}, {"expect": "window.__test.found('files').some((r) => r.file === 'trap.html') && document.querySelectorAll('.card img').length > 3", "name": "it drew the documents, also the ones with addresses inside"},
           {"js": f"(window.__drawn = 0, {ids}.forEach((id) => fetch('ifind://app/file/' + id).then((r) => r.blob()).then((b) => {{ window.__drawn += b.size > 0; }})), 1)"}, {"wait": f"window.__drawn === {len(ids)}", "timeout": 60},
           {"expect": f"window.__drawn === {len(ids)}", "name": f"and each of the {len(ids)} kinds of files that somebody can send with an address inside", "detail": "String(window.__drawn)"},
           {"js": "window.__test.tabs('photos')"}, {"sleep": 3.0}, {"js": "window.__test.tabs('links')"}, {"sleep": 2.0}, {"js": "window.__test.tabs('places')"}, {"sleep": 2.0}], open(work + "/read.json", "w"))
json.dump([{"wait": "window.__test && window.__loadMs > 0", "timeout": 90}, {"expect": ways + " === 1", "name": "its page tried ten ways out"}, {"sleep": 4.0}], open(work + "/ways.json", "w"))
PY
  run() { # STEPS RULES. Nothing opens the browser or the Finder either: a test is no reason to put a window in front of somebody.
    IFIND_STORE="$work/insides.db" IFIND_CHAT_DB="$work/chats/chat.db" IFIND_ADDRESSBOOK="$work/chats/AddressBook" sandbox-exec -p "(version 1)(allow default)(deny lsopen)(deny appleevent-send)(deny mach-lookup (global-name-regex #\"[Ff]inder\"))$2" \
      "$TESTS/Contents/MacOS/iFind" --e2e "$work/$1.json" --out "$work/out" > "$work/log" 2>/dev/null; code=$?; grep -E "^(PASS|FAIL)" "$work/log" || true
  }
  end='(with send-signal SIGKILL)'
  no="(deny network-outbound (remote ip) $end)(deny network-outbound (literal \"/private/var/run/mDNSResponder\") $end)(deny network-inbound $end)(deny network-bind $end)"
  run read "$no"
  result "macOS did not have to end the app" "$([ $code -eq 0 ] || echo "it ended with $code$([ $code -ne 137 ] || echo ": killed at its first call")")"
  sandbox-exec -p "(version 1)(allow default)$no" "$TESTS/Contents/MacOS/avatar-colors" > "$work/colors" 2>/dev/null; code=$?
  result "nor its helper" "$([ $code -eq 0 ] && [ -s "$work/colors" ] || echo "it ended with $code")"
  run ways "" # without the rules: they would hold back the page as well, and this has to be the work of iFind
  result "the page got to the end of its ten tries" "$([ $code -eq 0 ] || echo "it ended with $code")"
  curl -s -o /dev/null "$at/control" # the server does count
  result "nothing arrived at the server" "$([ "$(cat "$work/calls" 2>/dev/null)" = "GET /control HTTP/1.1" ] || sort "$work/calls" 2>/dev/null | uniq -c | grep -v /control || echo "the server does not count")"
fi
[ $bad -eq 0 ] && echo "no network: all as it should be" || echo "no network: FAILED"
exit $bad
