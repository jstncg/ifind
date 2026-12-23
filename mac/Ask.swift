import AppKit
import WebKit

/// Ask: a question about one's own texts, answered by a model of the company that the reader connected, with the ChatGPT plan that they have or with a key of their own. ask.js asks, ask-core.js says
/// what goes along and checks the reply. Here stands who is connected. iFind has no network code: each question goes out by a program of its own (sender.swift), which gets the key for that one
/// question, has no permission of iFind (Seal.start), and is in a cage of macOS besides.
final class Ask {
    static let shared = Ask()
    /// IFIND_ASK=off, in a test, is the app without it.
    static var offered: Bool { ChatDB.env["IFIND_ASK"] != "off" }

    fileprivate struct Model: Codable { let id: String, name: String }
    /// Who is connected. Nothing in here is secret, so it stands with the last searches. The key stands in the keychain only (Keys.swift).
    private struct Link: Codable {
        let company: String, how: String, last: String
        var model: String, models: [Model], seen: Date
        /// The name of its entry in the keychain, and how the sender calls it.
        var entry: String { how == "plan" ? Ask.plan : company }
    }
    private static let plan = "chatgpt-plan", companies: Set = ["claude", "chatgpt", "gemini", "openrouter", "grok", "groq", "deepseek", "mistral"]
    private static var keeps: Bool { E2E.script == nil && !LiveTest.on }

    private weak var web: WKWebView?
    private var link: Link?, loaded = false, noted = false // noted: OpenAI wants one note after the first sign-in, and it was read
    private var asking: Errand?, joining: Errand? // a question, and what connects a company: one of each at a time
    private var before: Errand? // the last one with what is connected, also when nobody waits for it any more
    private var fresh: Key? // of a sign-in that is not finished yet
    private lazy var field = KeyField(typed: { [weak self] in self?.call("typed", [["filled": $0, "company": $1 as Any? ?? NSNull()]]) }, pressed: { [weak self] in self?.call("go") })
    /// The keychain has a line of its own: macOS can ask the reader before it answers, and the window must not wait for that. `held`: which connection the entry there belongs to, 0 for none.
    private let vault = DispatchQueue(label: "co.ryulabs.ifind.vault")
    private var held = 0, turns = 0

    func receive(_ body: [String: Any], from web: WKWebView) {
        self.web = web
        let company = (body["company"] as? String).flatMap { Ask.companies.contains($0) ? $0 : nil }
        switch body["do"] as? String {
        case "state": // a page that starts, also a second one after macOS ended the first (AppDelegate.loadPage): it knows of no field and of no question
            field.leave(web); asking?.stop(); asking = nil
            if Ask.keeps { call("recent", [(try? JSONDecoder().decode([String].self, from: Data((Insides.kept()["asked"] ?? "").utf8))) ?? []]) }
            remember()
        case "recent": if Ask.keeps, let list = body["list"] as? [String] { Insides.keep(["asked": String(decoding: json(list.prefix(5).map { String($0.prefix(300)) }), as: UTF8.self)]) }
        case "field":
            let at = ["x", "y", "w", "h"].compactMap { body[$0] as? Double }.filter(\.isFinite), place = at.count == 4 ? NSRect(x: at[0], y: at[1], width: at[2], height: at[3]).intersection(web.bounds) : .null
            if at.count < 4 { field.leave(web) } else { field.lay(over: web, place, for: company, away: place.isNull || body["away"] as? Bool == true) }
        case "connect": useKey(company)
        case "plan": signIn()
        case "cancel": cancel()
        case "part": part()
        case "model": if let model = body["model"] as? String, link?.models.contains(where: { $0.id == model }) == true { link?.model = model; keep() }
        case "seen": noted = true; if Ask.keeps { Insides.keep(["askNoted": "yes"]) }
        case "look": if let link, link.seen.timeIntervalSinceNow < -86_400, asking == nil { look() } // somebody opens the card, and the list of the models is older than a day
        case "ask": ask(body)
        case "stop": asking?.stop(); asking = nil
        default: break
        }
    }

    private func call(_ name: String, _ arguments: [Any] = []) {
        let list = String(decoding: json(arguments), as: UTF8.self)
        DispatchQueue.main.async { self.web?.evaluateJavaScript("window.__ask?.\(name)?.(...\(list))") }
    }
    /// Escape in the password field is escape for the card.
    func escape() { call("escape") }
    /// The password field gets the keyboard, when it is there: who went to the browser for a key comes back and pastes it.
    @discardableResult func focus(within seconds: Double = .infinity) -> Bool { field.focus(within: seconds) }

    // MARK: Who is connected

    private func remember() {
        guard !loaded, Ask.keeps, Insides.allowed else { return tell() }
        loaded = true
        let kept = Insides.kept()
        noted = kept["askNoted"] == "yes"
        guard let old = try? JSONDecoder().decode(Link.self, from: Data((kept["ask"] ?? "").utf8)), Ask.companies.contains(old.company) else { return tell() }
        vault.async { // somebody can have taken the key out in Keychain Access
            let gone = Keys.isGone(old.entry)
            if !gone { self.turns += 1; self.held = self.turns }
            DispatchQueue.main.async { if !gone, self.link == nil { self.link = old }; self.tell() }
        }
    }

    private func keep() {
        if Ask.keeps { Insides.keep(["ask": link.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""]) }
        tell()
    }

    private func tell() {
        guard let link else { return call("state", [["company": NSNull()]]) }
        call("state", [["company": link.company, "how": link.how, "last": link.last, "model": link.model, "models": link.models.map { ["id": $0.id, "name": $0.name] }, "first": link.how == "plan" && !noted]])
    }

    /// Takes what stands in the field, and asks its company for the models. When that worked, the key is good, and only then it is stored.
    private func useKey(_ picked: String?) {
        guard let key = field.take() else { return joined(nil) }
        guard let company = key.company ?? picked else { return joined(nil, "iFind does not know which company this key is from.") }
        cancel()
        prove(company, key) { Link(company: company, how: "key", last: key.last, model: $0[0].id, models: $0, seen: .now) }
    }

    /// The browser asks the reader, and the sender waits there for the answer. Its tokens are as secret as a key.
    private func signIn() {
        cancel()
        let kept = Ask.keeps ? Insides.kept()["askHost"] : nil, host = kept ?? "urn:uuid:\(UUID().uuidString.lowercased())" // OpenAI tells one Mac from another by this
        if Ask.keeps, kept == nil { Insides.keep(["askHost": host]) }
        guard let order = Key(json: ["host": host]) else { return } // shortcut: each sign-in is a first one for OpenAI. With the "client" of the last one nobody could pick another account
        weak var mine: Errand?
        joining = Errand("plan", nil, key: { .key(order) }, renewed: { tokens in DispatchQueue.main.async { self.signedIn(tokens, mine) } }) { [weak self] said in
            guard let self else { return }
            switch said {
            case .open(let page): if page.absoluteString.hasPrefix(Errand.door) { Outside.open(page) } else { cancel(); joined(nil, "The sign-in did not work.") }
            case .back: call("back"); if E2E.script == nil { (NSApp.delegate as? AppDelegate)?.comeBack() }
            case .failed(let no): joining = nil; joined(nil, no.why)
            default: break
            }
        }
        mine = joining
    }
    private func signedIn(_ tokens: Key, _ from: Errand?) {
        guard let from, joining === from else { return revoke(tokens) } // too late: somebody pressed Cancel
        joining?.stop() // its work is done, and its end is no failure
        fresh = tokens
        prove(Ask.plan, tokens) { Link(company: "chatgpt", how: "plan", last: "", model: $0[0].id, models: $0, seen: .now) }
    }

    private func prove(_ who: String, _ key: Key, _ made: @escaping ([Model]) -> Link) {
        var key = key
        joining = Errand(who, ["do": "models"], key: { .key(key) }, renewed: { tokens in DispatchQueue.main.async { key = tokens; if self.fresh != nil { self.fresh = tokens } } }) { [weak self] said in
            guard let self else { return }
            switch said {
            case .models(let models): store(key, made(models))
            case .failed(let no): cancel(); joined(nil, no.why)
            default: break
            }
        }
    }

    private func store(_ key: Key, _ new: Link) {
        (joining, fresh) = (nil, nil)
        let old = link
        vault.async {
            let before = old?.how == "plan" ? Keys.read(Ask.plan) : .gone, stored = Keys.store(key, new.entry) // there is one entry at most, so the one from before is gone in any case
            self.turns += 1; self.held = stored ? self.turns : 0
            if case .key(let tokens) = before { self.revoke(tokens) }
            DispatchQueue.main.async {
                if stored { return self.joined(new) }
                self.link = nil; self.keep(); self.joined(nil, "macOS did not let iFind put the key into the keychain.")
            }
        }
    }

    private func joined(_ new: Link?, _ why: String = "") {
        if let new { link = new; keep() }
        call("connected", [["ok": new != nil, "why": why]])
        if new == nil { focus() } // the click on Connect took the keyboard to the page, and the next key would be pasted into the question
    }

    private func cancel() {
        joining?.stop(); joining = nil
        if let fresh { revoke(fresh) }
        fresh = nil
    }

    /// Out of the keychain at once. For a plan OpenAI is told too, and iFind does not wait for that.
    private func part() {
        guard let old = link else { return }
        cancel() // a new key that is being checked is not wanted either
        asking?.stop(); asking = nil; link = nil; keep()
        vault.async {
            let tokens = old.how == "plan" ? Keys.read(Ask.plan) : .gone
            Keys.remove(); self.held = 0
            if case .key(let tokens) = tokens { self.revoke(tokens) }
        }
    }
    private func revoke(_ tokens: Key) { _ = Errand("part", nil, key: { .key(tokens) }) { _ in } }

    // MARK: A question

    /// One errand with what is connected. The tokens of a plan change now and then, and the old ones end the sign-in when somebody uses them again. So the errand before is over first, also one that was
    /// stopped, and new tokens are in the keychain before the next errand reads them.
    private func run(_ order: [String: Any], _ link: Link, heard: @escaping (Errand.Said) -> Void) {
        asking?.stop()
        var mine = 0
        asking = Errand(link.entry, order, after: before, key: { self.vault.sync { mine = self.held; return Keys.read(link.entry) } }, renewed: { tokens in
            self.vault.async { if mine != 0, mine == self.held { if !Keys.store(tokens, link.entry) { self.held = 0 } } else { self.revoke(tokens) } } // or somebody signed out meanwhile
        }, heard: heard)
        before = asking
    }

    private func ask(_ body: [String: Any]) {
        guard let id = body["id"] as? Int else { return }
        guard let link, let system = body["system"] as? String, let prompt = body["prompt"] as? String, let schema = body["schema"] as? [String: Any], JSONSerialization.isValidJSONObject(schema) else { return call("failed", [id, "Nothing is connected.", true]) }
        guard system.utf8.count + prompt.utf8.count < 2_500_000 else { return call("failed", [id, "These are too many texts for one question.", true, 0.5]) }
        var words = "", due = false, over = false
        run(["do": "ask", "model": link.model, "system": system, "prompt": prompt, "schema": schema, "most": min(max(body["most"] as? Int ?? 2000, 100), 8000)], link) { [weak self] said in
            guard let self else { return }
            if case .more = said {} else { over = true }
            switch said {
            case .more(let new):
                words += new
                guard !due else { return }
                due = true // the words come in very small pieces: the page gets them 20 times a second
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { due = false; if !over { self.call("piece", [id, words]) } }
            case .done: asking = nil; call("done", [id, words])
            case .failed(let no) where no.over && link.how == "plan" && self.link?.how == "plan": // the plan has to be connected anew, and the question waits for that
                call("failed", [id, no.why, true])
                self.link = nil; asking = nil; keep()
                vault.async { Keys.remove(); self.held = 0 }
                call("connected", [["ok": false, "why": no.why]])
            case .failed(let no) where no.gone: look { new in self.call("failed", [id, new.map { "That model is gone. iFind uses \($0) now." } ?? no.why, new == nil, false, no.sent]) }
            case .failed(let no): asking = nil; call("failed", [id, no.why, no.final, no.much, no.sent])
            default: break
            }
        }
    }

    /// The models of today. When the one that somebody picked is gone, the best one takes its place, and `then` hears its name. nil: the one before stays.
    private func look(then: ((String?) -> Void)? = nil) {
        guard let was = link else { return }
        run(["do": "models"], was) { [weak self] said in
            guard let self else { return }
            asking = nil
            guard case .models(let models) = said, link?.entry == was.entry else { then?(nil); return }
            let gone = !models.contains { $0.id == self.link?.model }
            if gone { link?.model = models[0].id }
            link?.models = models; link?.seen = .now
            keep(); then?(gone ? models[0].name : nil)
        }
    }

    #if IFIND_TESTS
    func hand(_ does: String) {
        if does == "plant" { vault.async { Keys.plant(Data("a key of somebody else, of sixty letters or so, in the same place".utf8)) } } else { field.does(does) }
    }
    #endif
}

/// One start of the sender. What it says comes to `heard` on the main thread, and `.done`, `.models` or `.failed` is the last of it. New tokens go to `renewed` at once, also when nobody waits any more.
private final class Errand {
    /// final: a second try would give the same. over: the key or the plan is no good any more. gone: the model is. much: these were too many texts, and this share of them may go. sent: the texts did go out.
    struct No { let why: String, final: Bool; var over = false, gone = false, much = 0.0, sent = false }
    enum Said { case open(URL), back, more(String), models([Ask.Model]), done, failed(No) }
    let who: String
    private let renewed: (Key) -> Void, heard: (Said) -> Void
    private let lock = NSLock(), ended = DispatchGroup()
    private var child: Seal.Child?, stopped = false, last = false, fed = false, rest = Data() // last: the last word is said. fed: the sender has the question

    init(_ who: String, _ order: [String: Any]?, after: Errand? = nil, key: @escaping () -> Keys.Answer, renewed: @escaping (Key) -> Void = { _ in }, heard: @escaping (Said) -> Void) {
        (self.who, self.renewed, self.heard) = (who, renewed, heard)
        ended.enter()
        (after?.ended ?? DispatchGroup()).notify(queue: .global(qos: .userInitiated)) { [self] in
            guard !lock.withLock({ stopped }) else { return ended.leave() }
            let secret: Key
            switch key() {
            case .key(let key): secret = key
            case .gone: say(.failed(No(why: "The key is no longer in the keychain. Please connect again.", final: true, over: true))); return ended.leave()
            case .no: say(.failed(No(why: "macOS did not give iFind the key.", final: false))); return ended.leave()
            }
            guard let started = Seal.keep("/usr/bin/sandbox-exec", ["-p", Errand.cage(who), Errand.sender, who], quiet: who == "plan" ? 330 : 130, heard: { self.hear($0) }) else { fail(); return ended.leave() }
            lock.withLock { child = started; if stopped { started.end(grace: 0) } }
            guard started.isSender else { fail(); return started.end(grace: 0) }
            started.feed { input in
                try input.write(contentsOf: UnsafeRawBufferPointer(secret.bytes)); try input.write(contentsOf: Data([10]))
                if let order { try input.write(contentsOf: json(order) + [10]); self.lock.withLock { self.fed = true } }
            }
        }
    }

    /// Nobody waits for it any more. New tokens may be on their way at this very moment, and without them the plan is lost: so it gets the time to bring them (sender.swift).
    func stop() { lock.withLock { stopped = true; child?.end(grace: who.hasPrefix("chatgpt-") ? 30 : 2) } }

    private func say(_ said: Said) {
        let first = lock.withLock { let first = !last; if case .open = said {} else if case .back = said {} else if case .more = said {} else { last = true }; return first }
        if first { DispatchQueue.main.async { if !self.lock.withLock({ self.stopped }) { self.heard(said) } } }
    }
    private func fail(_ why: String = "iFind could not send this.", sent: Bool = false) { say(.failed(No(why: why, final: false, sent: sent))) }

    /// What it prints comes in any pieces: cut at each line end, as bytes, because a piece can end inside a letter.
    private func hear(_ said: Data?) {
        guard let said else { fail("The answer stopped in the middle.", sent: lock.withLock { fed }); return ended.leave() } // when the last word was said, this one is not heard
        rest.append(said)
        guard rest.count < 8_000_000 else { rest = Data(); fail(); lock.withLock { () -> Void in child?.end(grace: 0) }; return }
        while let end = rest.firstIndex(of: 10) { take(rest[..<end]); rest = rest[(end + 1)...] }
        rest = Data(rest)
    }
    private func take(_ line: Data) {
        let cut = line.firstIndex(of: 32) ?? line.endIndex, what = line[cut...].dropFirst(), value = try? JSONSerialization.jsonObject(with: Data(what), options: .fragmentsAllowed)
        switch (String(decoding: line[..<cut], as: UTF8.self), value) {
        case ("tokens", is [String: Any]): renewed(Key(what))
        case ("open", _): if let page = URL(string: String(decoding: what, as: UTF8.self)) { say(.open(page)) }
        case ("back", _): say(.back)
        case ("more", let words as String): say(.more(words))
        case ("models", let list as [[String: String]]):
            let all = list.compactMap { one in one["id"].map { Ask.Model(id: $0, name: one["name"] ?? $0) } }
            all.isEmpty ? fail() : say(.models(all))
        case ("done", _): say(.done)
        case ("failed", let no as [String: Any]):
            let says = { (what: String) in no[what] as? Bool == true }
            say(.failed(No(why: no["why"] as? String ?? "The answer stopped in the middle.", final: says("final"), over: says("over"), gone: says("gone"), much: no["much"] as? Double ?? 0, sent: says("sent"))))
        default: fail() // a line that nobody knows is no reason to end
        }
    }

    private static let sender = real(Bundle.main.bundlePath) + "/Contents/Helpers/sender"
    /// The rules of the cage count for the real path only. Foundation leaves "/private" out of it.
    private static func real(_ path: String) -> String { realpath(path, nil).map { defer { free($0) }; return String(cString: $0) } ?? path }
    /// The sign-in may only open this in the browser.
    #if IFIND_TESTS
    static let door = ChatDB.env["IFIND_ASK_SERVER"].map { $0 + "/auth.openai.com/" } ?? "https://auth.openai.com/"
    private static let out = ChatDB.env["IFIND_ASK_SERVER"] == nil ? "" : "(allow network-outbound (remote ip \"localhost:*\"))" // the made-up company
    #else
    static let door = "https://auth.openai.com/", out = ""
    #endif

    /// What macOS lets the sender do: call port 443, and ask for the address of a name. For the sign-in it also hears the browser of this Mac. It can read no file of a person, on no disk, write none, start
    /// or open nothing, and it reaches no clipboard, no setting, no keychain, and no program that would load something for it. It cannot leave this. The last rule that fits counts.
    private static func cage(_ who: String) -> String {
        func at(_ path: String) -> String { "\"" + real(path).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "(version 1)(allow default)(deny network*)(allow network-outbound (remote tcp \"*:443\") (literal \"/private/var/run/mDNSResponder\"))\(out)"
            + (who == "plan" ? "(allow network-bind network-inbound (local ip \"localhost:*\"))" : "")
            + "(deny file-write*)(deny file-read* (subpath \"/Users\") (subpath \"/Volumes\") (subpath \"/private/var/folders\") (subpath \"/private/tmp\") (subpath \(at(ChatDB.home.path))))(allow file-read-metadata)(allow file-read* (literal \(at(sender))))"
            + "(deny process-fork)(deny process-exec*)(allow process-exec* (literal \(at(sender))))(deny signal)(deny lsopen)(deny appleevent-send)(deny user-preference*)"
            + "(deny mach-lookup)(allow mach-lookup \(["com.apple.trustd", "com.apple.trustd.agent", "com.apple.dnssd.service", "com.apple.SystemConfiguration.configd", "com.apple.system.notification_center", "com.apple.system.logger", "com.apple.logd"].map { "(global-name \"\($0)\")" }.joined(separator: " ")))"
    }
}
