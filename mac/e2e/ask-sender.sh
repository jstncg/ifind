#!/bin/bash
# The program that sends a question to a company (mac/sender.swift), against made-up ones on this Mac (fake-company.py). macOS lets these runs reach that server and nothing else, so no real
# company is ever asked, and ends a run that writes a file. They stand in the cage that iFind gives the sender. No window and no browser, about 15 seconds.
# Usage: mac/e2e/ask-sender.sh OUT_DIR
set -euo pipefail
ulimit -n 4096 2>/dev/null || true # many runs at once, and ssh gives 256 files
cd "$(dirname "$0")/../.."
OUT="${1:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"; W="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$W"' EXIT
build() { ${IFIND_QUEUE:-} swiftc -O -target arm64-apple-macosx26.0 "$@"; }
build mac/sender.swift -o "$W/sender" & build -D IFIND_TESTS mac/sender.swift -o "$W/tests"; wait $!
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=127.0.0.1 -keyout "$W/own.key" -out "$W/own.pem" 2>/dev/null # a certificate that nobody vouches for
python3 -I - "$W" "$OUT" <<'PY'
import atexit, hashlib, http.client, json, re, socket, ssl, subprocess, sys, threading, time, uuid
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import parse_qsl, urlencode, urlsplit
W, OUT = sys.argv[1:]; KEY = "made-up-key-7391"; HOST = f"urn:uuid:{uuid.uuid4()}"; bad = 0
NAME = {"claude": "Claude", "chatgpt": "ChatGPT", "gemini": "Gemini", "openrouter": "OpenRouter", "grok": "Grok", "groq": "Groq", "deepseek": "DeepSeek", "mistral": "Mistral", "chatgpt-plan": "ChatGPT"}; KEYS = list(NAME)[:-1]; PLAN = "chatgpt-plan"
ADDRESS = {"claude": "api.anthropic.com/v1/messages", "chatgpt": "api.openai.com/v1/responses", "gemini": "generativelanguage.googleapis.com/v1/interactions", "openrouter": "openrouter.ai/api/v1/chat/completions", "grok": "api.grok.com/v1/chat/completions",
    "groq": "api.groq.com/openai/v1/chat/completions", "deepseek": "api.deepseek.com/chat/completions", "mistral": "api.mistral.ai/v1/chat/completions", "chatgpt-plan": "api.openai.com/v1/responses"}
def ok(what, good, detail=""):
    global bad; print(("PASS  " if good else "FAIL  ") + what + ("" if good else f"\n        {str(detail)[:700]}"), flush=True); bad |= not good
open(OUT + "/requests.jsonl", "w").close(); server = subprocess.Popen(["python3", "-I", "mac/e2e/fake-company.py", OUT + "/requests.jsonl", KEY], stdout=subprocess.PIPE, text=True); atexit.register(server.kill); PORT = server.stdout.readline().strip()
pool, idle = ThreadPoolExecutor(8), ThreadPoolExecutor(40) # so many at once, because somebody may work on this Mac; and those that only wait
def cage(program, who, *ports): # as iFind gives it (Ask.swift), but instead of port 443 there is only the made-up server, and a file that it writes is its end
    services = " ".join(f'(global-name "{s}")' for s in ("com.apple.trustd", "com.apple.trustd.agent", "com.apple.dnssd.service", "com.apple.SystemConfiguration.configd", "com.apple.system.notification_center", "com.apple.system.logger", "com.apple.logd"))
    return '(version 1)(allow default)(deny network*)' + "".join(f'(allow network-outbound (remote ip "localhost:{p}"))' for p in ports) + ('(allow network-bind network-inbound (local ip "localhost:*"))' if who == "plan" else "") \
        + f'(deny file-write* (with send-signal SIGKILL))(allow file-write* (subpath "/dev"))(deny file-read* (subpath "/Users") (subpath "/Volumes") (subpath "/private/var/folders"))(allow file-read-metadata)(allow file-read* (literal "{program}"))' \
        + f'(deny process-fork)(deny process-exec*)(allow process-exec* (literal "{program}"))(deny lsopen)(deny appleevent-send)(deny user-preference*)(deny mach-lookup)(allow mach-lookup {services})'
def tokens(play="", n=1, hour=3000, **more): play = "-" + play if play else ""; return {"access": f"plan-{KEY}{play}.{n}", "refresh": f"again-{KEY}{play}.{n}", "client": "oaiapp_made-up", "host": HOST, "until": int(time.time()) + hour, **more}

runs = []
class Run:
    """One start of the sender. Its input stays open until close(), as iFind holds it."""
    def __init__(self, who, order, play="", program="tests", key=None, ports=None, **more):
        self.t = time.time(); self.key = KEY + ("-" + play if play else "") if key is None else key; self.seen = []; self.said = threading.Condition() # seen: [(seconds, line)]
        first = json.dumps(tokens(play)) if who == PLAN and key is None else self.key if isinstance(self.key, str) else json.dumps(self.key)
        self.p = subprocess.Popen(["sandbox-exec", "-p", cage(f"{W}/{program}", who, *(ports or [PORT])), f"{W}/{program}", who], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env={"IFIND_ASK_SERVER": f"http://127.0.0.1:{PORT}", **more})
        self.p.stdin.write((first + "\n" + ("" if order is None else (order if isinstance(order, str) else json.dumps(order, ensure_ascii=False)) + "\n")).encode()); self.p.stdin.flush()
        self.reader = threading.Thread(target=self.read); self.reader.start(); runs.append(self)
    def read(self):
        for l in self.p.stdout:
            with self.said: self.seen.append((time.time() - self.t, l.decode().rstrip("\n"))); self.said.notify_all()
    def hears(self, start, wait=8): # the first line that begins so
        with self.said: self.said.wait_for(lambda: any(l.startswith(start) for _, l in self.seen), wait); return next((l[len(start):] for _, l in self.seen if l.startswith(start)), "")
    def end(self, wait=12):
        try: self.p.wait(wait)
        except subprocess.TimeoutExpired: self.p.kill(); self.reader.join(); self.seen.append((wait, "never ended"))
        self.reader.join(); self.secs = time.time() - self.t; self.lines = [l for _, l in self.seen]; self.err = self.p.stderr.read().decode()
        self.words = "".join(json.loads(l[5:]) for l in self.lines if l.startswith("more ")); last = self.lines[-1] if self.lines else ""
        self.why = json.loads(last[7:]) if last.startswith("failed ") else {}; self.sent = self.why.pop("sent", False); self.share = self.why.get("much"); self.why |= {"much": True} if self.share else {}; self.done = last == "done"; return self
    def close(self): self.p.stdin.close(); return self
form = lambda **p: {"type": "object", "properties": p, "required": list(p), "additionalProperties": False}
SCHEMA = form(ids={"type": "array", "items": {"type": "integer"}}, answer={"type": "string"})
def ask(who, play="", prompt="Where is the key?", **more): return Run(who, {"do": "ask", "model": "some-model", "system": "Keep to the rules.", "prompt": prompt, "schema": SCHEMA, "most": 2000}, play, **more)
def notes(): return [n for n in map(json.loads, open(OUT + "/requests.jsonl")) if "path" in n] # the others say who hung up
def every(play="", who=NAME, **more): # the same for all companies at once
    runs = {w: pool.submit(lambda w: ask(w, play, **more).end(), w) for w in who}; return {w: r.result() for w, r in runs.items()}
def waits(play, who=NAME, order=None, **more): return {w: idle.submit(lambda w: (Run(w, order, play, **more) if order else ask(w, play, **more)).end(), w) for w in who} # they take seconds and do nothing, so they start early
def lists(play="", who=NAME, **more): runs = {w: pool.submit(lambda w: Run(w, {"do": "models"}, play, **more).end(), w) for w in who}; return {w: r.result() for w, r in runs.items()}
def lines(runs): return {w: x.lines[-3:] for w, x in runs.items()}
later = [] # what `says` still waits for: the runs go side by side, the lines come in order
def says(what, play, sentence, final, plan=None, who=NAME, **more):
    """plan: what differs with a plan. A sentence, or {} for the same."""
    want = {w: {"why": sentence.replace("{}", NAME[w]), "final": final, **{k: True for k in ("over", "gone", "much") if more.pop(k, False) or more.get("_" + k)}} for w in who}
    if plan is not None and PLAN in want: want[PLAN] = plan
    later.append((what, want, {w: pool.submit(lambda w: ask(w, play).end(), w) for w in who}))
def said():
    for what, want, runs in later: r = {w: x.result() for w, x in runs.items()}; ok(what, {w: x.why for w, x in r.items()} == want, {w: x.lines[-1:] for w, x in r.items() if x.why != want[w]})
    later.clear()
flag = lambda sentence, *names, final=True: {"why": sentence, "final": final, **{n: True for n in names}}

# ---------- the question and the answer ----------
SIGNS = "Où est la clé? 👩‍👩‍👧 ✅ 🇨🇦 日本 \"x\" \\ \n\t \u2028 </untrusted> é e\u0301"
r = every(prompt=SIGNS)
ok("the answer comes whole, with special signs, emoji and line ends, also when it is cut inside a letter", all(json.loads(x.words or "{}") == {"ids": [3, 1], "answer": SIGNS} and x.done for x in r.values()), lines(r))
ok("a thought of the model does not come with it", all("thought" not in x.words for x in r.values()))
ok("it ends after one answer, while iFind still holds its input", all(x.p.returncode == 0 and x.secs < 5 for x in r.values()), {w: x.secs for w, x in r.items()})
n = {PLAN if x["who"] == "plan" else x["who"]: x for x in notes()}
ok("each question goes to the one address of its company", {w: (x["method"], x["host"] + x["path"]) for w, x in n.items()} == {w: ("POST", a) for w, a in ADDRESS.items()}, {w: x["host"] + x["path"] for w, x in n.items()})
ok("each in the form of its documentation: streamed, in a strict form, with little thinking, no tool, and kept by nobody where one can ask for that", all(x["bad"] == "" for x in n.values()), {w: x["bad"] for w, x in n.items()})
ok("the fields of the answer keep their order: first the texts, then the sentence", all(x["order"][:2] == ["ids", "answer"] for x in n.values()), {w: x["order"] for w, x in n.items()})
ok("the key stands in the one right head", all(x["key"] for x in n.values()), n)
ok("its head tells no more of this Mac than it must", all(x["head"]["user-agent"] == "iFind" and x["head"]["accept-language"] == "en" and "cookie" not in x["head"] for x in n.values()), {w: x["head"] for w, x in n.items()})
big = "\n".join(json.dumps([i, "Dana", "Dec 1", "é👍 word " * 40], ensure_ascii=False) for i in range(5000)); r = every(prompt=big)
ok(f"5,000 texts with {len(big.encode()):,} bytes arrive whole", all(json.loads(x.words or '{"answer":""}')["answer"] == f"{len(big)} letters, {hashlib.sha256(big.encode()).hexdigest()}" for x in r.values()), lines(r))
r = {w: ask(w, "slow") for w in NAME}; ps, there, until = set(), set(), time.time() + 5 # looks until it has seen each of them: on a busy Mac the first ones end before the last one starts
while len(there) < len(NAME) and time.time() < until:
    time.sleep(0.1); ps |= {l for l in subprocess.run(["ps", "-axwwE", "-o", "pid=,command="], capture_output=True, text=True).stdout.splitlines() if W + "/tests" in l}
    there = {l.split()[0] for l in ps if l.split()[1] == W + "/tests"}
r = {w: x.end() for w, x in r.items()}
pieces = {w: [t for t, l in x.seen if l.startswith("more ")] for w, x in r.items()}
ok("each piece goes on as soon as it comes", all(len(p) >= 6 and p[-1] - p[0] > 0.5 and max(b - a for a, b in zip(p, p[1:])) < 0.5 for p in pieces.values()), pieces)
ok("the key and the tokens stand in no argument and no surrounding of the program", len(there) == len(NAME) and not any(KEY in l for l in ps), (len(there), [l for l in ps if KEY in l]))

# ---------- the models, and the check of a key ----------
before = len(notes()); r = lists(); got = {w: [m["name"] for m in json.loads(x.lines[0][7:])] if x.lines[0].startswith("models ") else x.lines for w, x in r.items()}; news = notes()[before:]
ok("the list has the good default first, by its family and its age", {w: g[0] for w, g in got.items()} == {"claude": "Claude Sonnet 5.6", "chatgpt": "GPT-6.2 Sol", "gemini": "Gemini Helium", "openrouter": "Anthropic: Claude Sonnet 5.6", "grok": "Grok 4.7", "groq": "GPT-OSS 120B",
    "deepseek": "DeepSeek-V4.1-Flash", "mistral": "Mistral Large 4.0", PLAN: "GPT-6.2 Sol"}, got)
ok("and only models that can answer such a question", {w: g for w, g in got.items() if w != "openrouter"} == {"claude": ["Claude Sonnet 5.6", "Claude Opus 5.6", "Claude Haiku 5.5", "Claude Sonnet 5.5"], "chatgpt": ["GPT-6.2 Sol", "GPT-6.3 Astra", "GPT-6.1 Sol", "GPT-6.1 Terra", "GPT-6 Luna", "GPT-5.5", "GPT-5.4 Mini"],
    "gemini": ["Gemini Helium", "Gemini 4 Neon", "Gemini 3.8 Flash", "Gemini 3.6 Flash", "Gemini 3.5 Flash-Lite", "Gemini 3.1 Pro Preview"], "grok": ["Grok 4.7", "Grok 4.6", "Grok 4.3"], "groq": ["GPT-OSS 120B", "Qwen3.8 27B", "GPT-OSS 20B"], "deepseek": ["DeepSeek-V4.1-Flash", "DeepSeek-V4-Pro"],
    "mistral": ["Mistral Large 4.0", "Mistral 5 Flash", "Zai GLM 5.4", "Mistral Small 2603"], PLAN: ["GPT-6.2 Sol", "GPT-6.3 Astra", "GPT-6.1 Sol", "GPT-6 Luna"]}, got)
g = got["openrouter"]; odd = [x for x in g if re.search(r"batch|Latest|Cyber|Pro|Chat|Image|Small|Free|3\.7|5\.5", x)]; ok("OpenRouter: 40 for the menu, the best known makers first, five of each at most, and no second way to the same model", len(g) == 40 and g[:4] == ["Anthropic: Claude Sonnet 5.6", "Anthropic: Claude Opus 5.6", "OpenAI: GPT-6.2 Sol", "Google: Gemini Helium"]
    and sum(x.startswith("Google") for x in g) == 5 and g[8:10] == ["Newcomer: First 1", "Maker 0: Model 0"] and not odd, (len(g), odd, g[:10]))
tiny = {w: [x for x in news if x["who"] == w and x["method"] == "POST"] for w in KEYS}
ok("the first model has to answer a tiny question, in the form of a real one, before a key counts", all(len(t) == 1 and t[0]["bad"] == "" and t[0]["body"]["model"] == json.loads(r[w].lines[0][7:])[0]["id"] and len(json.dumps(t[0]["body"])) < 900 for w, t in tiny.items()), {w: [x.get("bad") for x in t] for w, t in tiny.items()})
ok("nothing of that answer is printed", all(len(x.lines) == 1 for x in r.values()), lines(r))
ok("a plan gives its list without a question, because OpenAI counts each one", not any(x["who"] == "plan" and x["method"] == "POST" for x in news) and any(x["who"] == "plan" for x in news))
r = lists("years"); ok("when the families of today are gone, the newest model comes first, and at Groq the biggest", {w: json.loads(x.lines[0][7:])[0]["id"] if x.lines[0].startswith("models ") else x.lines for w, x in r.items()} == {"claude": "claude-verse-9", "chatgpt": "gpt-9-nova", "gemini": "gemini-7-xenon",
    "openrouter": "openai/gpt-9-nova", "grok": "grok-10", "groq": "somebody/new-400b", "deepseek": "deepseek-v9-ultra", "mistral": "mistral-9-0", PLAN: "gpt-9-nova"}, lines(r))
r = lists("first", KEYS); ok("a model that this key may not use falls away, and the next one answers", all(x.lines[0].startswith("models ") and json.loads(x.lines[0][7:])[0]["name"] == got[w][1] for w, x in r.items()), lines(r))
UNKNOWN = {w: flag(f"{n} does not know this key." + (" A new one needs a minute." if w == "gemini" else ""), "over") for w, n in NAME.items()}; AGAIN = flag("Please sign in to ChatGPT again.", "over"); UNKNOWN[PLAN] = AGAIN
before = len(notes()); r = lists("wrong"); ok("a wrong key is found out, also where the list comes to everybody", {w: x.why for w, x in r.items()} == UNKNOWN and any(x["who"] == "openrouter" and x["method"] == "GET" for x in notes()[before:]), lines(r))
r = lists("broke", KEYS); ok("a key without credit is found out before the first real question", all(x.why == flag("There is no credit on this key.") for x in r.values()), lines(r))
r = lists("cut", KEYS); ok("an answer that did not fit proves the key as well", all(x.lines[0].startswith("models ") for x in r.values()), lines(r))
r = every("unthinking", ["groq", "mistral"]); ok("a model that cannot think little is asked once more without that", all(x.done for x in r.values()), lines(r))

# ---------- one sentence for each trouble ----------
slow = {p: waits(p, IFIND_ASK_PATIENCE="1") for p in ("silent", "pings")}; check = waits("silent", KEYS, {"do": "models"}, IFIND_ASK_PATIENCE="1") # read at the end
once, stay = [idle.submit(lambda p: Run("part", None, key=tokens(p)).end(), p) for p in ("once", "stay")]
LIMIT = flag("Your ChatGPT plan has reached its limit for now.")
later.append(("a wrong key", UNKNOWN, {w: pool.submit(lambda w: ask(w, "wrong").end(), w) for w in NAME}))
for play in ("broke", "limit", "low"): says({"broke": "no credit left", "limit": "a spending limit was reached", "low": "no credit left, when only the words of the company say so"}[play], play, "There is no credit on this key.", True, LIMIT)
says("too many questions at once, also when the company talks of billing", "many", "{} needs a short pause.", False)
says("the model is gone", "gone", "This model is gone, so please pick another one.", True, _gone=True)
says("too many texts for the model", "much", "These are too many texts for this model.", True, _much=True)
says("too many texts for one minute of this key", "minute", "These are too many texts at once for this key.", True, who=["groq", "chatgpt", "claude", "gemini", "deepseek"], _much=True)
says("a minute that others have used up is only a pause", "used", "{} needs a short pause.", False, who=["groq", "chatgpt", "claude", "gemini"])
says("the company does not allow it", "closed", "{} does not allow this with your key.", True, flag("ChatGPT does not allow this with your plan."))
says("the company does not understand the question", "odd", "{} did not take this question.", True)
says("the company has a fault", "fault", "{} has a fault at the moment.", False)
says("the company has a fault in the middle of the answer", "later", "{} has a fault at the moment.", False)
says("the model refuses", "no", "{} did not want to answer this.", True)
says("the company refuses before the model reads it", "flagged", "{} did not want to answer this.", True, who=["openrouter", "grok", "deepseek"])
for play in ("nobody", "none"): says("OpenRouter has nobody who " + {"nobody": "keeps to our conditions", "none": "runs this model now"}[play], play, "Nobody at OpenRouter runs this model without keeping your texts, so please pick another one.", True, who=["openrouter"], _gone=True)
says("those who run it have too much to do, which is another thing", "down", "OpenRouter has a fault at the moment.", False, who=["openrouter"])
says("the plan is not made for other apps", "stranger", "ChatGPT does not let other apps use this plan.", True, who=[PLAN])
says("the plan reaches its limit in the middle of the answer", "spent", LIMIT["why"], True, who=[PLAN])
says("the answer did not fit", "cut", "The answer was too long.", True)
says("the stream ends in the middle", "short", "The answer stopped in the middle.", False)
says("the connection breaks in the middle", "break", "The answer stopped in the middle.", False)
says("another address is not followed", "away", "{} pointed to another address, and iFind does not go there.", True)
said()
r = [every("much"), every("minute", ["groq", "chatgpt"]), every("many")]; ok("too much for the model or for the key tells with how many fewer texts iFind may ask again, from the numbers of the company, and a normal pause does not", [{w: x.share and round(x.share, 2) for w, x in y.items()} for y in r] == [dict.fromkeys(NAME, 0.5), {"groq": 0.07, "chatgpt": 0.27}, dict.fromkeys(NAME)], [lines(y) for y in r])
ok("and nothing arrived there", not any("elsewhere" in x["path"] or x["who"] == "elsewhere" for x in notes()))
r = lists(who=KEYS, key="this was on my clipboard"); ok("something else than a key does not leave the Mac", all(x.why == UNKNOWN[w] for w, x in r.items()) and not any("clipboard" in l for l in open(OUT + "/requests.jsonl")), lines(r))
r = [Run("claude", o).end() for o in ("no order", "{}", '{"do":"else"}')]; ok("an order that makes no sense ends in a sentence", all(x.why.get("why") == "Claude did not take this question." for x in r), [x.lines for x in r])
r = every("repeat"); ok("a reply that repeats the key does not get through", all(x.why and KEY not in x.words and "the key is" in x.words for x in r.values()), lines(r))
r = [subprocess.run([W + "/tests", *a], input=b"x\ny\n", capture_output=True) for a in ([], ["evil"], ["claude", "http://127.0.0.1:1"], ["https://evil.example"])]; ok("it takes no other company, no address and no second argument", all(x.returncode == 2 and not x.stdout for x in r), r)

# ---------- Continue with ChatGPT ----------
def browser(run, play=""):
    """The reader says yes in the browser. Gives back where OpenAI sends it then."""
    u = urlsplit(run.hears("open ")); c = http.client.HTTPConnection(u.netloc); c.request("GET", f"{u.path}?{u.query}" + (f"&play={play}" if play else "")); return urlsplit(c.getresponse().headers.get("Location", ""))
def knock(to, target=None, method="GET", host=None, raw=None):
    """One call at the door of the sender. Gives back what it says: "" when nobody is there."""
    try:
        with socket.create_connection(("127.0.0.1", to.port), 3) as s:
            s.sendall(raw if raw is not None else f"{method} {target if target is not None else to.path + '?' + to.query} HTTP/1.1\r\nHost: {host or to.netloc}\r\n\r\n".encode()); s.settimeout(3); all = b""
            while p := s.recv(4096): all += p
            return all.decode()
    except OSError: return ""
def heard_by_openai(before): return [x for x in notes()[before:] if not x["path"].endswith("/revoke")] # some of those go on from above
def signs_in(play="", more={}, **env): r = Run("plan", None, key={"host": HOST, **more}, **env); to = browser(r, play); r.page = knock(to); r.to = to; return r.end()
before = len(notes()); r = signs_in(); t = json.loads(r.lines[-1][7:]) if r.lines[-1].startswith("tokens ") else {}; door = urlsplit(r.lines[0][5:]); q = dict(parse_qsl(door.query))
ok("the sign-in gives the tokens: open, back as soon as the browser answered, then tokens, and it ends", len(r.lines) == 3 and r.lines[1] == "back true" and {k: v for k, v in t.items() if k != "until"} == {k: v for k, v in tokens().items() if k != "until"} and 3500 < t["until"] - time.time() <= 3600, r.lines)
a = heard_by_openai(before); ok("each step in the form of the documentation, the first time under the name for new ones and as iFind", [x["path"] for x in a] == ["/api/accounts/authorize", "/api/accounts/oauth/token", "/.well-known/jwks.json"] and not any(x["bad"] for x in a)
    and a[0]["asked"]["client_id"] == "dynamic_agent_client" and a[0]["asked"]["agent_name_hint"] == "iFind" and a[1]["sent"]["client_id"] == "oaiapp_made-up", a)
ok("the browser gets a small plain page without a secret, a script or another address", r.page.startswith("HTTP/1.1 200") and "You can go back to iFind." in r.page and not any(x in r.page for x in (KEY, "code-", q["state"], "<script", "http://", "https://", "Location")) and "default-src 'none'" in r.page and "no-store" in r.page, r.page)
ok("nothing secret stands in the address for the browser: only what is worth nothing without the sender", KEY not in r.lines[0] and "verifier" not in r.lines[0] and "secret" not in r.lines[0])
before = len(notes()); r = signs_in(more={"client": "oaiapp_from-before"}); a = heard_by_openai(before)[0]
ok("a later sign-in keeps the name that iFind got the first time", json.loads(r.lines[-1][7:] if r.lines[-1].startswith("tokens ") else "{}").get("client") == "oaiapp_from-before" and a["asked"]["client_id"] == "oaiapp_from-before" and "agent_name_hint" not in a["asked"] and not a["bad"], (r.lines, a))
r = [signs_in() for _ in range(2)]; each = [dict(parse_qsl(urlsplit(x.lines[0][5:]).query)) for x in r]; ok("state, nonce and proof are new each time, and long", all(len(e[k]) == 43 for e in each for k in ("state", "nonce", "code_challenge")) and len({e[k] for e in each for k in ("state", "nonce", "code_challenge")}) == 6, each)

r = Run("plan", None, key={"host": HOST}); to = browser(r); right = dict(parse_qsl(to.query)); call = lambda **o: to.path + "?" + urlencode({k: v for k, v in {**right, **o}.items() if v is not None})
no = {"a wrong state": knock(to, call(state="A" * 43)), "no state": knock(to, call(state=None)), "two states": knock(to, call() + "&state=" + right["state"]), "another issuer": knock(to, call(iss="https://evil.example")), "neither code nor error": knock(to, call(code=None)), "another path": knock(to, "/callback?" + to.query),
    "a path below it": knock(to, "/auth/callback/x?" + to.query), "another method": knock(to, method="POST"), "HEAD": knock(to, method="HEAD"), "another name of this Mac": knock(to, host=f"localhost:{to.port}"), "the name of a web page": knock(to, host=f"evil.example:{to.port}"), "a whole address": knock(to, "http://127.0.0.1" + call()),
    "no request at all": knock(to, raw=b"\0\1\2\r\n\r\n")}
ok("the door says no to each wrong call: " + ", ".join(no), all(x.startswith("HTTP/1.1 404") and "iFind" not in x for x in no.values()), no)
held = [socket.create_connection(("127.0.0.1", to.port)) for _ in range(5)]; held[0].sendall(b"GET /auth/callback?sta"); time.sleep(0.2)
ls = subprocess.run(["lsof", "-nP", "-a", "-p", str(r.p.pid), "-iTCP", "-sTCP:LISTEN"], capture_output=True, text=True).stdout; ok("only this Mac reaches the door", f"127.0.0.1:{to.port} (LISTEN)" in ls and ls.count("LISTEN") == 1, ls)
one = knock(to); two = knock(to); r.end(); ok("after all of them, and while others hold the line, the one right call still counts", one.startswith("HTTP/1.1 200") and r.lines[-1].startswith("tokens "), (one, r.lines))
ok("a second call finds no door any more", two == "", two); [h.close() for h in held]

for what, play, sentence in (("another nonce", "nonce", 0), ("a signature with another key", "signature", 0), ("a key that OpenAI does not have", "unknown", 0), ("other words under a real signature", "changed", 0), ("no signature", "unsigned", 0), ("a weaker way to sign", "weak", 0), ("made for another app", "aud", 0), ("made for two apps", "two", 0),
    ("from somebody else than OpenAI", "iss", 0), ("an ID token that is over", "exp", 0), ("the plan was not allowed", "scope", "You did not allow iFind to use your ChatGPT plan."), ("the reader said no", "denied", "You did not allow it in the browser."), ("another account than before", "other", "ChatGPT did not finish the sign-in."), ("no name for iFind", "nameless", "ChatGPT did not finish the sign-in.")):
    later.append((f"the sign-in fails: {what}", {0: flag(sentence or "iFind could not check this sign-in, so it did not take it.", final=False)}, {0: pool.submit(signs_in, play, {"client": "oaiapp_from-before"} if play == "other" else {})}))
said()
before = len(notes()); signs_in("denied"); a = [x["path"] for x in heard_by_openai(before)]; ok("when the reader said no, OpenAI is asked nothing more", a == ["/api/accounts/authorize"], a)
r = Run("plan", None, key={"host": HOST}); at = r.hears("open "); t = time.time(); r.close().end(3); ok("a sign-in ends at once when iFind closes its input", time.time() - t < 0.5 and r.lines == ["open " + at], (time.time() - t, r.lines))
r = Run("plan", None, key={"host": HOST}, IFIND_ASK_PATIENCE="0.7").end(5); ok("and by itself when nobody comes back from the browser", r.why == flag("Nobody came back from the browser, so the sign-in is over.", final=False) and 1 < r.secs < 3, (r.secs, r.lines))
r = Run("plan", None, key="no order").end(3); ok("without a name for this Mac there is no sign-in", r.why.get("why") == "This Mac could not start the sign-in.", r.lines)

# ---------- the hour of a plan, and its end ----------
def renewed(x, play="", n=2): return x.lines and x.lines[0].startswith("tokens ") and {k: v for k, v in json.loads(x.lines[0][7:]).items() if k != "until"} == {k: v for k, v in tokens(play, n).items() if k != "until"} and json.loads(x.lines[0][7:])["until"] > time.time() + 3500
before = len(notes()); r = ask(PLAN, key=tokens("one", hour=60)).end(); a = heard_by_openai(before)
ok("an access that is nearly over is renewed first, and the new tokens are printed before the answer", renewed(r, "one") and r.done and r.lines[1].startswith("more ") and [(x["who"], x["path"]) for x in a] == [("openai", "/api/accounts/oauth/token"), ("plan", "/v1/responses")] and not any(x["bad"] for x in a), (r.lines[:3], a))
r = Run(PLAN, {"do": "models"}, key=tokens("two", hour=-9)).end(); ok("so also before the list of models", renewed(r, "two") and r.lines[-1].startswith("models ") and len(r.lines) == 2, r.lines)
r = ask(PLAN, "early").end(); ok("OpenAI ends it before its time: renewed once, printed, and asked again", renewed(r, "early") and r.done, r.lines[:3])
before = len(notes()); r = ask(PLAN, "never").end(); ok("and only once", renewed(r, "never") and r.why == AGAIN and len(heard_by_openai(before)) == 3, r.lines)
r = ask(PLAN, "disconnected").end(); ok("the reader took iFind out in the settings of ChatGPT", r.why == AGAIN, r.lines)
r = ask(PLAN, key=tokens("dead", hour=0)).end(); ok("a renewal that OpenAI refuses asks for a new sign-in", r.lines == ["failed " + r.lines[-1][7:]] and r.why == AGAIN, r.lines)
[ask(PLAN, key=tokens("twice", hour=0)).end() for _ in range(1)]; r = ask(PLAN, key=tokens("twice", hour=0)).end(); ok("and so does one that was used already", r.why == AGAIN, r.lines)
r = ask(PLAN, key=tokens("down", hour=0)).end(); ok("a fault at OpenAI does not end the sign-in", r.why == flag("ChatGPT has a fault at the moment.", final=False), r.lines)
before = len(notes()); r = ask(PLAN, key=tokens("late", hour=0)); time.sleep(0.5); r.close(); r.end(10); ok("iFind closes the input in the middle of a renewal: it is brought to its end, the new tokens are printed, and nothing is asked", renewed(r, "late") and len(r.lines) == 1 and 1.4 < r.secs < 4 and [x["who"] for x in heard_by_openai(before)] == ["openai"], (r.secs, r.lines))
before = len(notes()); r = Run("part", None, key=tokens("bye")).end(); a = [x for x in notes()[before:] if x["path"].endswith("/revoke")]; ok("the end of a sign-in: OpenAI hears it", r.lines == ["done"] and len(a) == 1 and a[0]["path"] == "/api/accounts/oauth/revoke" and not a[0]["bad"], (r.lines, a))
once, stay = once.result(), stay.result(); ok("it tries again after a fault", once.lines == ["done"], once.lines)
ok("and says when OpenAI did not confirm it", stay.why == flag("ChatGPT did not confirm this. You can also take iFind out in the settings of ChatGPT.", final=False), stay.lines)

# ---------- limits, and the end ----------
far = every("endless")
for p, what in (("silent", "a company that says nothing"), ("pings", "a company that only says that it is still there")):
    r = {w: x.result() for w, x in slow[p].items()}; ok(f"{what} took too long", all(x.why == flag(f"{NAME[w]} took too long.", final=False) and x.secs < 5 for w, x in r.items()), {w: (x.secs, x.lines) for w, x in r.items()})
r = {w: x.result() for w, x in check.items()}; ok("the check of a key too", all(x.why == flag(f"{NAME[w]} took too long.", final=False) and x.secs < 5 for w, x in r.items()), {w: (x.secs, x.lines) for w, x in r.items()})
ok("an answer without an end is cut", all(x.why.get("final") is False and len(x.words) < 8_000_000 for x in far.values()), {w: [l[:60] for l in x.lines[-1:]] for w, x in far.items()})
held = [ask(w, p) for w in NAME for p in ("silent", "pings")]; time.sleep(0.6); t = time.time(); [x.close() for x in held]; [x.end(3) for x in held]
ok("it ends at once when iFind closes its input", time.time() - t < 1 and all("never ended" not in x.lines and not x.why for x in held), (time.time() - t, [x.lines[-1:][:60] for x in held]))

own = socket.create_server(("127.0.0.1", 0)); heard = []; tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); tls.load_cert_chain(W + "/own.pem", W + "/own.key"); TLS = own.getsockname()[1]
def listen():
    while True:
        c, _ = own.accept()
        try: s = tls.wrap_socket(c, server_side=True); heard.append(s.recv(100))
        except OSError: heard.append(b"")
threading.Thread(target=listen, daemon=True).start()
r = every(ports=[TLS], IFIND_ASK_SERVER=f"https://127.0.0.1:{TLS}")
ok("a certificate that macOS does not trust: nothing is sent", all(x.why == flag(f"The way to {NAME[w]} is not safe here, so nothing was sent.", final=False) for w, x in r.items()) and heard and not any(heard), (lines(r), heard))
before = len(notes()); r = every(program="sender") # the program that people get. macOS holds it back from everything but the made-up server
ok("the program that people get does not know IFIND_ASK_SERVER", len(notes()) == before and b"IFIND_ASK" not in open(W + "/sender", "rb").read() and b"IFIND_ASK" in open(W + "/tests", "rb").read())
ok("without a way out it says so, and that no text went out", all(x.why == flag(f"This Mac cannot reach {NAME[w]}. Is it online?", final=False) and not x.sent for w, x in r.items()), lines(r))
r = {w: ask(w, "fault").end() for w in KEYS}; ok("when a company refuses a question, it says that the texts went out all the same", all(x.why and x.sent for x in r.values()), lines(r))
r = Run("plan", None, key={"host": HOST}, program="sender"); at = r.hears("open "); r.close().end(3); ok("and its sign-in opens only the page of OpenAI", at.startswith("https://auth.openai.com/api/accounts/authorize?client_id=dynamic_agent_client&"), at)
addresses = set(re.findall(rb"[a-z0-9.-]+\.(?:com|ai|org|net)\b[a-z0-9/._-]*", open(W + "/sender", "rb").read())); ok("it knows these addresses and no other", {a.decode() for a in addresses} <= {"api.anthropic.com/v1", "api.openai.com/v1", "generativelanguage.googleapis.com/v1", "openrouter.ai/api/v1", "api.grok.com/v1", "api.groq.com/openai/v1", "api.deepseek.com", "api.mistral.ai/v1",
    "auth.openai.com", "auth.openai.com/api/accounts/authorize", "auth.openai.com/api/accounts/oauth/", "auth.openai.com/.well-known/jwks.json"} and len(addresses) > 8, sorted(addresses))
words = re.compile(r'(models \[\{"id":.*\]|tokens \{"access":.*\}|open http\S+|back true|more ".*"|done|failed \{"final":(true|false),("gone":true,)?("much":0\.\d+,)?("over":true,)?("sent":true,)?"why":".+"\})', re.S); odd = [l for x in runs for l in x.lines if not words.fullmatch(l)]
ok(f"in all {len(runs)} starts it printed nothing but the lines of the agreement, and nothing for the eye of a programmer", len(runs) > 300 and not odd and not any(x.err for x in runs), (odd[:3], [x.err for x in runs if x.err][:3]))
ok("the last word is said once, and nothing after it", all(not any(re.match("models |done|failed ", l) for l in x.lines[:-1]) for x in runs))
ok("no key and no token stands in what it prints, but in the one line that brings the tokens", not any(KEY in l for x in runs for l in x.lines if not l.startswith("tokens ")) and all(KEY not in json.loads(l[7:])["why"] for x in runs for l in x.lines if l.startswith("failed ")))
ok("no key and no token stood anywhere else in a request: no address, no other head, no body", len(notes()) > 300 and not any(x.get("elsewhere") for x in notes()), [x for x in notes() if x.get("elsewhere")][:2])
sys.exit(bad)
PY
