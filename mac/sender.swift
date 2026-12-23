import CryptoKit
import Foundation
import Security

/// Sends one question to a company, with a key of the reader or with their ChatGPT plan, and gives back the answer. iFind itself has no network code: it starts this program for one errand at a time,
/// in a cage of macOS. It knows the addresses below and no other, opens no file, takes nothing from its surroundings, and ends with its input, so it cannot outlive iFind.
///
/// Usage: sender WHO. Line 1 of the input is secret, line 2 the order.
///   claude chatgpt gemini openrouter grok groq deepseek mistral: line 1 is the key. chatgpt-plan: line 1 is what stood behind "tokens".
///     {"do":"models"}   -> models [{"id":"…","name":"…"}, …]   the best choice for this first, and only when the company also answered a tiny question
///     {"do":"ask","model":"…","system":"…","prompt":"…","schema":{…},"most":2000}   -> more "new words" as they come, then done
///   plan, "Sign in with ChatGPT": line 1 is {"host":"urn:uuid:…"}, with "client":"…" when there was a sign-in before   -> open URL, back when the browser has answered, then tokens {…}
///   part, ends that sign-in at OpenAI: line 1 is the tokens   -> done
/// or failed {"why":"…","final":true}: a sentence for the reader, and whether a second try would give the same. "over":true, the key or the sign-in is no good any more; "gone":true, the model is; "much":0.4, these
/// were too many texts, and about this share of them may go; "sent":true, the texts went out all the same.
/// chatgpt-plan can say tokens {…} before all else. From then on the old ones are worth nothing.
typealias Object = [String: Any]
struct Failure: Error {
    let why: String, final: Bool, over: Bool, gone: Bool, much: Double?, next: Bool // much: the share of the texts that may go. next: another model may do
    init(_ why: String, final: Bool = false, over: Bool = false, gone: Bool = false, much: Double? = nil, next: Bool = false) {
        (self.why, self.final, self.over, self.gone, self.much, self.next) = (why, final || over || gone || much != nil || next, over, gone, much, gone || next)
    }
}

/// What differs from one company to the next, after their own documentation of December 2026.
enum Company: String {
    case claude, chatgpt, gemini, openrouter, grok, groq, deepseek, mistral, plan = "chatgpt-plan"
    /// Those that speak as OpenAI once did ("chat completions").
    var isPlain: Bool { switch self { case .openrouter, .grok, .groq, .deepseek, .mistral: true; default: false } }
    var name: String { switch self { case .chatgpt, .plan: "ChatGPT"; case .openrouter: "OpenRouter"; case .deepseek: "DeepSeek"; default: rawValue.capitalized } }
    private var home: String {
        switch self {
        case .claude: "api.anthropic.com/v1"
        case .chatgpt, .plan: "api.openai.com/v1"
        case .gemini: "generativelanguage.googleapis.com/v1"
        case .openrouter: "openrouter.ai/api/v1"
        case .grok: "api.grok.com/v1"
        case .groq: "api.groq.com/openai/v1"
        case .deepseek: "api.deepseek.com"
        case .mistral: "api.mistral.ai/v1"
        }
    }

    /// The key goes into the head and never into the address: addresses end up in logs.
    private func request(_ path: String, _ key: String, _ body: Object? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: "\(web)\(home)/\(path)")!)
        if self == .gemini { r.setValue(key, forHTTPHeaderField: "x-goog-api-key") } else { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if self == .claude { r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version") }
        if let body { r.httpMethod = "POST"; r.httpBody = Data(json(body).utf8); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }

    func list(_ key: String) -> URLRequest { request(self == .claude ? "models?limit=1000" : self == .gemini ? "models?pageSize=1000" : "models", key) }

    /// No tool and no search, so only words come back. Without "store": false, OpenAI and Google would keep the texts for weeks; OpenRouter gives them only to those who do not collect them. Thinking is
    /// low, and it counts as writing: it gets room of its own, or it could use up the answer. think false: for a model that does not know how to think little.
    func question(_ o: Object, _ key: String, think: Bool = true) -> URLRequest {
        let model = o["model"] ?? "", system = o["system"] as? String ?? "", prompt = o["prompt"] ?? "", schema = o["schema"] ?? Object()
        let most = (o["most"] as? Int ?? 2000) + (o["room"] as? Int ?? (self == .groq ? 2000 : 8000)) // Groq gives a free key 8,000 tokens a minute
        let form: Object = ["name": "answer", "strict": true, "schema": schema]
        switch self {
        case .claude: return request("messages", key, ["model": model, "max_tokens": most, "stream": true, "system": system, "messages": [["role": "user", "content": prompt]],
                                                       "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]]])
        case .chatgpt, .plan:
            var body: Object = ["model": model, "stream": true, "store": false, "instructions": system, "input": [["role": "user", "content": prompt]], "reasoning": ["effort": "low"],
                                "text": ["format": form.merging(["type": "json_schema"]) { $1 }]]
            if self == .chatgpt { body["max_output_tokens"] = most } // a plan refuses this one
            return request("responses", key, body)
        case .gemini: return request("interactions", key, ["model": model, "stream": true, "store": false, "system_instruction": system, "input": prompt,
                                                           "generation_config": ["thinking_level": "low", "max_output_tokens": most], "response_format": ["type": "text", "mime_type": "application/json", "schema": schema]])
        case .openrouter, .grok, .groq, .deepseek, .mistral:
            var body: Object = ["model": model, "stream": true, "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
                                "response_format": ["type": "json_schema", "json_schema": form], self == .grok || self == .groq ? "max_completion_tokens" : "max_tokens": most]
            if think { if self == .openrouter { body["reasoning"] = ["effort": "low", "exclude": true] } else { body["reasoning_effort"] = "low" } }
            if self == .openrouter { body["provider"] = ["data_collection": "deny", "require_parameters": true] } // the second: only those who keep to the form
            if self == .groq { body["include_reasoning"] = false }
            if self == .deepseek { // it promises JSON, but no form, and wants to read the word
                body["response_format"] = ["type": "json_object"]
                body["messages"] = [["role": "system", "content": "\(system)\n\nReply with one JSON object and nothing else. It keeps to this JSON schema:\n\(json(schema))"], ["role": "user", "content": prompt]]
            }
            return request("chat/completions", key, body)
        }
    }

    /// What one event of the stream says: new words, and whether this was the end. Half an answer is none, so every other end is a failure.
    func hear(_ e: Object) throws -> (words: String, end: Bool) {
        if let trouble = e["error"], !(trouble is NSNull) { throw why(at(trouble, "code") as? Int ?? 200, json(trouble is Object ? trouble : e)) }
        if let choice = (e["choices"] as? [Object])?.first { // the five that speak as OpenAI once did
            let said = at(choice, "delta", "content"), words = said as? String ?? (said as? [Object] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined() // Mistral: thoughts are pieces too
            if let refusal = at(choice, "delta", "refusal") as? String, !refusal.isEmpty { throw no }
            switch choice["finish_reason"] as? String {
            case nil, "end_turn": return (words, false) // Grok says "end_turn" also in the middle, so there [DONE] is the end
            case "stop": return (words, true)
            case "length", "model_length": throw tooLong
            case "content_filter", "refusal": throw no
            default: throw why(500, "")
            }
        }
        switch e["type"] as? String ?? e["event_type"] as? String {
        case "content_block_delta", "step.delta": return (at(e, "delta", "text") as? String ?? "", false) // thoughts have another name than "text"
        case "response.output_text.delta": return (e["delta"] as? String ?? "", false)
        case "message_stop", "response.completed": return ("", true)
        case "error", "response.failed": throw why(200, json(at(e, "response", "error") ?? e)) // the rest repeats our own rules
        case "response.refusal.delta": throw no
        case "message_delta", "response.incomplete", "interaction.completed":
            switch (at(e, "delta", "stop_reason") ?? at(e, "response", "incomplete_details", "reason") ?? at(e, "interaction", "status")) as? String {
            case nil, "end_turn", "stop_sequence": return ("", false)
            case "completed": return ("", true)
            case "refusal", "content_filter": throw no
            case "model_context_window_exceeded": throw Failure("These are too many texts for this model.", much: 0.5)
            case "max_tokens", "max_output_tokens", "incomplete": throw tooLong
            default: throw why(500, "")
            }
        default: return ("", false)
        }
    }

    /// The models that can answer such a question: they write text, read enough, keep to a form, and can think little, as far as the list tells it. Where it does not, the name has to say it.
    /// First comes one that is quick and strong at a middle price: the newest of the family that is known for it. A company without such a family any more: the newest of all.
    func models(_ reply: Object) -> [[String: String]] {
        var all: [(id: String, name: String, family: String, best: Int, age: Int)] = [], taken: Set<String> = []
        for m in (reply["data"] ?? reply["models"]) as? [Object] ?? [] {
            let id = m["id"] as? String ?? m["slug"] as? String ?? (m["name"] as? String ?? "").replacingOccurrences(of: "models/", with: "")
            let family = id.split(separator: "-").filter { !fits(String($0), #"preview|\d"#) }.joined(separator: "-"), can = m["capabilities"]
            let reads = ["max_input_tokens", "inputTokenLimit", "context_length", "context_window", "max_context_length"].compactMap { m[$0] as? Int }.first ?? .max
            var name = m["display_name"] as? String ?? m["displayName"] as? String ?? title(id), best = 0
            func lead(_ families: String...) { best = (families.firstIndex { family.hasSuffix($0) } ?? -1) + 1 } // the last one named counts most
            guard reads > 100_000 else { continue }
            switch self {
            case .claude:
                guard m["lifecycle"] as? String != "deprecated", reads > 200_000, at(can, "structured_outputs", "supported") as? Bool == true, at(can, "effort", "low", "supported") as? Bool == true else { continue }
                lead("sonnet")
            case .chatgpt: // "pro" thinks for minutes, "cyber" needs a permission, "codex" is for programs, and one with a date is the same as the one without
                guard !(m["shutdown_date"] is String), fits(id, #"^gpt-([5-9]|\d\d)(\.\d+)?(-(?!(pro|cyber|codex)$)[a-z]+)?$"#) else { continue }
                lead("sol")
            case .plan:
                guard m["visibility"] as? String == "list", !fits(id, "cyber|codex") else { continue }
                lead("sol")
            case .gemini:
                guard (m["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent"), reads > 200_000, fits(id, "^gemini-"), !fits(id, "latest|transcribe|customtools|computer") else { continue }
                lead("flash", "helium")
            case .openrouter: // ":free" and the like are other ways to the same model, "~" moves on by itself, and one with a last day is going
                let knows = m["supported_parameters"] as? [String] ?? [], efforts = at(m, "reasoning", "supported_efforts")
                guard fits(id, #"^(?!openrouter/)[a-z][a-z0-9-]*/[a-z0-9.-]+$"#), !fits(id, "^openai/.*(-pro|cyber|codex)|customtools|multi-agent|-exp$"), !(m["expiration_date"] is String),
                      at(m, "architecture", "output_modalities") as? [String] == ["text"], (at(m, "architecture", "input_modalities") as? [String])?.contains("text") == true,
                      Set(["structured_outputs", "response_format", "reasoning", "max_tokens"]).isSubset(of: knows), efforts is NSNull || (efforts as? [String])?.contains("low") == true else { continue }
                name = (m["name"] as? String ?? name).trimmingCharacters(in: .whitespaces)
                lead("sol", "sonnet")
            case .grok:
                guard fits(id, "^grok-"), !fits(id, "multi-agent|latest"), (at(can, "reasoning_effort") as? [String])?.contains("low") != false else { continue }
            case .groq: // its list does not tell who keeps to a form. These do not, or search the web, after its documentation
                guard m["active"] as? Bool != false, !fits(id, "guard|compound|llama-3|minimax-m2|whisper|orpheus") else { continue }
            case .deepseek:
                guard (m["output_modalities"] as? [String] ?? ["text"]) == ["text"] else { continue }
                name = m["name"] as? String ?? name
                lead("flash")
            case .mistral: // it names each model once for every name it has. Only a finished one of its own is called "latest" too: what a preview reads may teach it
                let names = [id] + (m["aliases"] as? [String] ?? [])
                guard at(can, "completion_chat") as? Bool == true, !(m["deprecation"] is String), !fits(id, "^labs-|latest$|voxtral"), taken.isDisjoint(with: names) else { continue }
                taken.formUnion(names)
                best = id.hasPrefix("mistral-") && names.contains { $0.hasSuffix("-latest") } ? 1 : 0
            }
            all.append((id, name, family, best, m["created"] as? Int ?? 0))
        }
        // Claude, OpenAI and DeepSeek send the best order. Google sends none and no date, so there the number in the name has to do, and the newest one has none. Groq is quick with every model, so
        // there the biggest comes first.
        func number(_ id: String, _ rx: String, _ none: Double) -> Double { id.range(of: rx, options: .regularExpression).flatMap { Double(id[$0]) } ?? none }
        switch self {
        case .gemini: all.sort { number($0.id, #"(?<=-)\d[\d.]*"#, 99) > number($1.id, #"(?<=-)\d[\d.]*"#, 99) }
        case .groq: all.sort { number($0.id, #"\d+(?=b\b)"#, 0) > number($1.id, #"\d+(?=b\b)"#, 0) }
        case .openrouter, .grok, .mistral: all.sort { $0.age > $1.age }
        default: break
        }
        if self == .openrouter { // some 200 are too many for a menu: the newest of each family, five of a maker at most, and the best known makers first
            let makers = ["anthropic", "openai", "google", "x-ai", "deepseek", "mistralai", "meta", "qwen", "z-ai", "moonshotai"], maker = { (id: String) in String(id.prefix { $0 != "/" }) }
            var seen: Set<String> = []
            all = all.filter { seen.insert("\(maker($0.id)) \($0.family)").inserted }
            all = Array((makers.flatMap { who in all.filter { maker($0.id) == who }.prefix(5) } + all.filter { !makers.contains(maker($0.id)) }).prefix(40))
        }
        if let top = all.map(\.best).max(), top > 0, let i = all.firstIndex(where: { $0.best == top }) { all.insert(all.remove(at: i), at: 0) }
        return all.map { ["id": $0.id, "name": $0.name] }
    }

    /// A name for a person from the one for programs: "openai/gpt-oss-120b" is GPT-OSS 120B.
    private func title(_ id: String) -> String {
        (id.split(separator: "/").last ?? "").split(separator: "-").map { fits(String($0), #"^(gpt|oss|glm|\d+b)$"#) ? $0.uppercased() : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            .replacingOccurrences(of: #"\b(\d) (\d)\b"#, with: "$1.$2", options: .regularExpression).replacingOccurrences(of: "GPT ", with: "GPT-")
    }

    var no: Failure { Failure("\(name) did not want to answer this.", final: true) }
    var half: Failure { Failure("The answer stopped in the middle.") }
    var tooLong: Failure { Failure("The answer was too long.", final: true) }

    /// One sentence for what went wrong. What the company wrote stays in here: OpenAI repeats a wrong key in it. Its codes tell more than the status, and its other words can mislead: OpenAI
    /// names "billing" also when one only asked too fast. sent: how many bytes the question had.
    func why(_ status: Int, _ said: String, sent: Int = 0) -> Failure {
        func has(_ rx: String) -> Bool { fits(said, rx) }
        func number(_ rx: String) -> Int? { said.range(of: rx, options: [.regularExpression, .caseInsensitive]).flatMap { Int(said[$0].replacingOccurrences(of: ",", with: "")) } }
        if self == .plan {
            if has("usage_limit_exceeded") { return Failure("Your ChatGPT plan has reached its limit for now.", final: true) }
            if has("user_not_eligible") { return Failure("ChatGPT does not let other apps use this plan.", final: true) }
            if status == 401 || has("chatpass_v2_|invalid_user|invalid_grant|invalid_client|invalid_refresh_token|token_expired|refresh_token_(expired|invalidated|reused)") { return Failure("Please sign in to ChatGPT again.", over: true) }
            if has("unsupported_capability"), has(#""param" ?: ?"model""#) { return why(404, "") }
            if status == 403 { return Failure("ChatGPT does not allow this with your plan.", next: true) }
        }
        if status == 401 || has("api_key_invalid|(incorrect|invalid) api key|api key not valid|reported as leaked") { return Failure("\(name) does not know this key.\(self == .gemini ? " A new one needs a minute." : "")", over: true) }
        if has("in_flight") { return Failure("\(name) needs a short pause.") }
        if status == 402 || has("credit.balance|insufficient_quota|(spend|usage)_limit|api usage limits|billing_|blocked_api_access|(available|any|more|insufficient) credits|spending limit|_key_limit|_budget") || status != 429 && has("billing") {
            return Failure("There is no credit on this key.", final: true)
        }
        if self == .openrouter, status == 404 || status == 503, has("no endpoints|no allowed providers|no available model provider|data policy|routing requirements") { // nobody who runs it keeps the two conditions of `question`
            return Failure("Nobody at OpenRouter runs this model without keeping your texts, so please pick another one.", gone: true)
        }
        if status == 404 || has("model_not_found|model_decommissioned|invalid model|model not exist|not a valid model") { return Failure("This model is gone, so please pick another one.", gone: true) }
        // One question can be more than a key may send in a minute. No pause helps then, only fewer texts. Groq and OpenAI tell both numbers, others at most the limit, and a token has some three bytes. A part of it is for the reply.
        let limit = number(#"(?<=\(tpm\): limit |token_count, limit: )[1-9][\d,]*|[\d,]+(?= (input )?tokens per min)"#) ?? .max, asks = number(#"(?<=requested )[\d,]+"#) ?? sent / 3
        if has("request too large") || status == 429 && asks > limit { return Failure("These are too many texts at once for this key.", much: asks > limit ? 0.8 * Double(limit) / Double(asks) : 0.25) }
        if status == 413 || has("prompt is too long|context_length|input token count|maximum (context|prompt) length|context window|\\b3059\\b") { return Failure("These are too many texts for this model.", much: 0.5) }
        if status < 500, has(#""(safety|recitation|language|prohibited_content|spii|blocklist|content_blocked|content_filter|content_policy_violation|invalid_prompt)"|violates.{0,20} guidelines|content exists risk|flagged"#) { return no }
        if status == 429 || has("rate_limit|too_many_requests|slow_down") { return Failure("\(name) needs a short pause.") }
        return switch status {
        case 300..<400: Failure("\(name) pointed to another address, and iFind does not go there.", final: true)
        case 403: Failure("\(name) does not allow this with your key.", next: true)
        case 408: why(URLError(.timedOut))
        case 400..<500 where !has("json_validate_failed"): Failure("\(name) did not take this question.", next: true)
        default: Failure("\(name) has a fault at the moment.")
        }
    }
    /// The same for what macOS says when no answer came.
    func why(_ e: URLError) -> Failure {
        switch e.code {
        case .timedOut: Failure("\(name) took too long.")
        case .networkConnectionLost: half
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            Failure("The way to \(name) is not safe here, so nothing was sent.")
        default: Failure("This Mac cannot reach \(name). Is it online?")
        }
    }
}

// ---------- the way out ----------

/// macOS checks each certificate. A second address is refused, and so is every login but the key: of a proxy, of a server, with a certificate from the keychain.
final class Strict: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task: URLSessionTask, willPerformHTTPRedirection: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    func urlSession(_: URLSession, task: URLSessionTask, didReceive c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        (c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .rejectProtectionSpace, nil)
    }
}
nonisolated(unsafe) var web = "https://", patience = (120.0, 300.0) // seconds until something comes, and for all of it. iFind ends a sender that says nothing for 130, and one that signs in after 330
#if IFIND_TESTS
let test = ProcessInfo.processInfo.environment
if let to = test["IFIND_ASK_SERVER"] { web = to + "/" } // the made-up companies: http://127.0.0.1:PORT/api.openai.com/v1/…
if let s = Double(test["IFIND_ASK_PATIENCE"] ?? "") { patience = (s, 2 * s) }
#endif
let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral // nothing on the disk, and what stands here takes away the rest: no cookie, no cache, no saved login, no proxy
    c.httpCookieStorage = nil; c.urlCache = nil; c.urlCredentialStorage = nil; c.connectionProxyDictionary = [:]; c.tlsMinimumSupportedProtocolVersion = .TLSv12
    (c.timeoutIntervalForRequest, c.timeoutIntervalForResource) = patience
    c.httpAdditionalHeaders = ["User-Agent": "iFind", "Accept-Language": "en"] // or macOS tells its version and the languages of the reader
    return URLSession(configuration: c, delegate: Strict(), delegateQueue: nil)
}()

/// The company says that this model cannot think little.
struct Unthinking: Error {}
/// The texts of a question went out, whatever came back.
nonisolated(unsafe) var arrived = false

/// Sends a request and gives back the reply. With `each`, every line goes there as soon as it is whole, so a letter that comes in two parts stays one, until `each` wants no more.
func call(_ company: Company, _ r: URLRequest, each: (([UInt8]) throws -> Bool)? = nil) async throws -> Object {
    let bytes: URLSession.AsyncBytes, response: URLResponse
    do { (bytes, response) = try await session.bytes(for: r) } catch { arrived = arrived || each != nil && [.timedOut, .networkConnectionLost].contains((error as? URLError)?.code); throw error }
    if each != nil { arrived = true }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    var part: [UInt8] = [], size = 0
    do {
        for try await b in bytes {
            size += 1
            guard size < 8_000_000 else { throw company.why(500, "") } // shortcut: 8 MB, twenty times the longest answer
            guard b == 10, status == 200, let each else { part.append(b); continue }
            if try !each(part) { return [:] }
            part.removeAll(keepingCapacity: true)
        }
    } catch let e as URLError where e.code != .timedOut { throw company.half }
    guard status == 200 else {
        let said = String(decoding: part, as: UTF8.self)
        if status == 400 || status == 422, each != nil, company.isPlain, fits(said, #"reasoning|\b3051\b"#) { throw Unthinking() }
        throw company.why(status, said, sent: r.httpBody?.count ?? 0)
    }
    return object(part) ?? [:]
}

// ---------- small things ----------

func object(_ bytes: some Sequence<UInt8>) -> Object? { try? JSONSerialization.jsonObject(with: Data(bytes)) as? Object }
func fits(_ s: String, _ rx: String) -> Bool { s.range(of: rx, options: [.regularExpression, .caseInsensitive]) != nil }
/// One value deep in a reply.
func at(_ any: Any?, _ path: String...) -> Any? { path.reduce(any) { ($0 as? Object)?[$1] } }
/// The models write the fields of an answer in the order of the schema. A dictionary has none, but the list "required" kept it.
func json(_ any: Any, _ order: [String] = []) -> String {
    if let o = any as? Object {
        return "{" + (order.filter { o[$0] != nil } + o.keys.filter { !order.contains($0) }.sorted()).map { "\(json($0)):\(json(o[$0]!, $0 == "properties" ? o["required"] as? [String] ?? [] : []))" }.joined(separator: ",") + "}"
    }
    if let a = any as? [Any] { return "[" + a.map { json($0) }.joined(separator: ",") + "]" }
    return (try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
}
/// Something that can stand in the head of a request: plain letters, and no end of a line.
func clean(_ s: String) -> Bool { !s.isEmpty && s.utf8.allSatisfy { 33...126 ~= $0 } }

/// Its input, in large pieces: a question can have 2.5 MB.
var input: [UInt8] = []
func line() -> [UInt8]? {
    var piece = [UInt8](repeating: 0, count: 1 << 16), from = 0
    while true {
        if let end = input[from...].firstIndex(of: 10) { defer { input = Array(input[(end + 1)...]) }; return Array(input[..<end]) }
        from = input.count
        let n = read(0, &piece, piece.count)
        guard n > 0 else { return nil }
        input += piece[..<n]
    }
}

/// One line at a time, whoever says it, and nothing after the last one: `last` ends the program.
let mouth = NSLock()
func say(_ what: String, _ more: String? = nil, last: Bool = false) {
    mouth.withLock {
        FileHandle.standardOutput.write(Data("\(what)\(more.map { " " + $0 } ?? "")\n".utf8))
        if last { _exit(0) } // exit would wait for the thread that hears the input
    }
}
func say(_ f: Failure) { say("failed", json((["why": f.why, "final": f.final, "much": f.much] as [String: Any?]).compactMapValues { $0 }.merging(["over": f.over, "gone": f.gone, "sent": arrived].filter(\.value)) { $1 }), last: true) }

/// OpenAI gives new tokens only once. A renewal that it has done and that iFind never heard of would lose the sign-in, so until they are said nothing ends this program: no closed input, no limit.
let whole = DispatchSemaphore(value: 1)
func hold() { whole.wait() }

/// Says something before iFind would end it.
func limit(_ seconds: Double, _ why: Failure) { DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { hold(); say(why) } }

// ---------- one question ----------

/// `heard` gets the words as they come. It does nothing for a tiny question.
func ask(_ company: Company, _ key: String, _ o: Object, think: Bool = true, heard: @escaping (String) -> Void) async throws {
    var last = "", over = false, since = Date()
    do {
        _ = try await call(company, company.question(o, key, think: think)) { line in
            guard Date().timeIntervalSince(since) < patience.0 else { throw URLError(.timedOut) } // a sign of life is no answer
            guard line.starts(with: Array("data:".utf8)) else { return true }
            guard let event = object(line.dropFirst(5)) else { over = String(decoding: line.dropFirst(5), as: UTF8.self).trimmingCharacters(in: .whitespaces) == "[DONE]"; return !over }
            let (words, end) = try company.hear(event)
            last = last.suffix(key.count) + words
            guard !last.contains(key) else { throw company.why(500, "") } // nothing that holds the key goes on to the page, whoever wrote it
            if !words.isEmpty { heard(words); since = Date() }
            over = end
            return !end
        }
    } catch is Unthinking where think { return try await ask(company, key, o, think: false, heard: heard) } catch is Unthinking { throw company.why(400, "") }
    guard over else { throw company.half }
}

func answer(_ company: Company, _ key: String, _ o: Object) async throws {
    guard o["do"] as? String == "models" else {
        guard o["do"] as? String == "ask", o["model"] is String, o["prompt"] is String, o["schema"] is Object else { throw company.why(400, "") }
        try await ask(company, key, o) { spoke = true; say("more", json($0)) }
        return say("done", last: true)
    }
    var all = company.models(try await call(company, company.list(key))), trouble: Failure?
    // The list alone proves no key, because OpenRouter gives it to everybody, and tells nothing about the credit. So the first model has to say a word, and one that this key may not use falls away.
    // Not with a plan: there the list comes only with the sign-in, and OpenAI counts each question.
    let tiny: Object = ["system": "Answer with one word.", "prompt": "Say yes.", "schema": ["type": "object", "properties": ["answer": ["type": "string"]], "required": ["answer"], "additionalProperties": false] as Object, "most": 50, "room": 950]
    for _ in 0..<3 where company != .plan {
        guard let first = all.first?["id"] else { break }
        do { try await ask(company, key, tiny.merging(["model": first]) { $1 }) { _ in }; trouble = nil; break }
        catch let e as Failure where e.why == company.tooLong.why { trouble = nil; break } // it answers, and more than that this need not show
        catch let e as Failure where e.next { trouble = trouble ?? e; all.removeFirst() }
    }
    if let trouble { throw trouble }
    guard !all.isEmpty else { throw Failure("\(company == .plan ? "This plan" : "This key") has no model that can answer such a question.", final: true) }
    say("models", json(all), last: true)
}
nonisolated(unsafe) var spoke = false

// ---------- the reader's own ChatGPT plan ----------

/// "Sign in with ChatGPT", the way that OpenAI made for open apps on one's own Mac: developers.openai.com/siwc/token-sharing-open-source. No password and no key: the reader says yes in the browser,
/// and iFind gets tokens that are good for an hour, and one to renew them.
enum Plan {
    static let issuer = "https://auth.openai.com", use = "chatgpt.tokens.use.direct", goal = "https://api.openai.com/v1"
    static func secret() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.web }
    static func form(_ o: [(String, String)]) -> String {
        o.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))!)" }.joined(separator: "&")
    }
    /// path: the token endpoint, or the one that ends a sign-in, as they stand in auth.openai.com/.well-known/openid-configuration.
    static func post(_ path: String, _ o: [(String, String)]) async throws -> Object {
        var r = URLRequest(url: URL(string: "\(web)auth.openai.com/api/accounts/oauth/\(path)")!, timeoutInterval: min(25, patience.0))
        r.httpMethod = "POST"; r.httpBody = Data(form(o).utf8); r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return try await call(.plan, r)
    }
    /// What iFind keeps, as one secret: all that a later start needs.
    static func tokens(_ r: Object, client: String, host: String, refresh: String = "") throws -> Object {
        let new = ["access": r["access_token"] as? String ?? "", "refresh": r["refresh_token"] as? String ?? refresh, "client": client, "host": host]
        guard new.values.allSatisfy(clean) else { throw Company.plan.why(500, "") }
        return (new as Object).merging(["until": Int(Date().timeIntervalSince1970) + (r["expires_in"] as? Int ?? 3600)] as Object) { $1 }
    }

    static func signIn(_ o: Object) async throws {
        let before = (o["client"] as? String).flatMap { clean($0) ? $0 : nil }, state = secret(), nonce = secret(), verifier = secret()
        guard let host = o["host"] as? String, clean(host), let door = Door() else { throw Failure("This Mac could not start the sign-in.") }
        let back = "http://127.0.0.1:\(door.port)/auth/callback"
        say("open", "\(web)auth.openai.com/api/accounts/authorize?" + form([("client_id", before ?? "dynamic_agent_client")] + (before == nil ? [("agent_name_hint", "iFind")] : []) + [
            ("ext_agent_host_id", host), ("response_type", "code"), ("redirect_uri", back), ("scope", "openid profile email offline_access resource.invoke \(use)"), ("resource", goal), ("state", state), ("nonce", nonce),
            ("code_challenge_method", "S256"), ("code_challenge", Data(SHA256.hash(data: Data(verifier.utf8))).web)]))
        let said = door.wait { $0["state"] == state && $0["iss"] ?? issuer == issuer && ($0["code"] ?? $0["error"]) != nil }
        say("back", "true") // the reader has answered: iFind comes to the front now, and not when all below is done
        if let error = said["error"] { throw Failure(error == "access_denied" ? "You did not allow it in the browser." : "ChatGPT did not finish the sign-in.") }
        // A first sign-in gives iFind a name of its own at OpenAI. A later one keeps it, or it is another account than the one that was picked.
        guard let code = said["code"], let client = said["client_id"] ?? before, clean(client), client != "dynamic_agent_client", before == nil || client == before else { throw Failure("ChatGPT did not finish the sign-in.") }
        let r = try await post("token", [("grant_type", "authorization_code"), ("client_id", client), ("code", code), ("code_verifier", verifier), ("redirect_uri", back), ("resource", goal)])
        guard try await isSigned(r["id_token"] as? String ?? "", for: client, nonce) else { throw Failure("iFind could not check this sign-in, so it did not take it.") }
        guard (r["scope"] as? String ?? "").split(separator: " ").contains(Substring(use)) else { throw Failure("You did not allow iFind to use your ChatGPT plan.") }
        say("tokens", json(try tokens(r, client: client, host: host)), last: true)
    }

    /// The ID token counts only when OpenAI signed it, for iFind, for this very sign-in, and it is not over.
    static func isSigned(_ token: String, for client: String, _ nonce: String) async throws -> Bool {
        let part = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init), five = 5.0 // seconds that two clocks may differ
        guard part.count == 3, let head = Data(web: part[0]).flatMap({ object($0) }), let said = Data(web: part[1]).flatMap({ object($0) }), let signature = Data(web: part[2]), head["alg"] as? String == "RS256", let kid = head["kid"] as? String else { return false }
        let keys = try await call(.plan, URLRequest(url: URL(string: "\(web)auth.openai.com/.well-known/jwks.json")!, timeoutInterval: min(25, patience.0)))["keys"] as? [Object] ?? []
        guard let key = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }), let n = Data(web: key["n"] as? String ?? ""), let e = Data(web: key["e"] as? String ?? ""),
              let rsa = SecKeyCreateWithData(list(n, e) as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil), SecKeyGetBlockSize(rsa) >= 256,
              SecKeyVerifySignature(rsa, .rsaSignatureMessagePKCS1v15SHA256, Data("\(part[0]).\(part[1])".utf8) as CFData, signature as CFData, nil) else { return false }
        let to = said["aud"] as? [String] ?? [said["aud"] as? String ?? ""], by = said["azp"] as? String
        return said["iss"] as? String == issuer && to.contains(client) && (by == client || by == nil && to.count == 1) && said["nonce"] as? String == nonce
            && said["exp"] as? Double ?? 0 > Date().timeIntervalSince1970 - five && !(said["sub"] as? String ?? "").isEmpty
    }
    /// macOS takes a public key only in the old form: a list of two whole numbers (PKCS #1).
    static func list(_ n: Data, _ e: Data) -> Data {
        func part(_ kind: UInt8, _ d: Data) -> Data {
            let size = withUnsafeBytes(of: UInt32(d.count).bigEndian) { Data($0.drop { $0 == 0 }) }
            return Data([kind]) + (d.count < 128 ? size : Data([0x80 | UInt8(size.count)]) + size) + d
        }
        func number(_ d: Data) -> Data { part(2, (d.first ?? 0) > 127 ? Data([0]) + d : d) } // or it would be less than nothing
        return part(0x30, number(n) + number(e))
    }

    /// The old tokens are worth nothing when this worked, so the new ones are said before anything else happens (`whole`).
    static func renew(_ t: Object) async throws -> Object {
        hold(); defer { whole.signal() }
        let refresh = t["refresh"] as? String ?? "", client = t["client"] as? String ?? "", host = t["host"] as? String ?? ""
        let r = try await post("token", [("grant_type", "refresh_token"), ("client_id", client), ("refresh_token", refresh), ("resource", goal)])
        let new = try tokens(r, client: client, host: host, refresh: refresh)
        say("tokens", json(new))
        return new
    }

    /// iFind has forgotten the tokens already, so nobody can ask for this later.
    static func part(_ t: Object) async throws {
        for wait in [0, 1, 4] {
            try? await Task.sleep(for: .seconds(wait))
            do { _ = try await post("revoke", [("token", t["refresh"] as? String ?? ""), ("token_type_hint", "refresh_token"), ("client_id", t["client"] as? String ?? "")]); say("done", last: true) }
            catch let e as Failure where e.final { break } catch {}
        }
        throw Failure("ChatGPT did not confirm this. You can also take iFind out in the settings of ChatGPT.")
    }
}
extension Data {
    /// Base64 as it stands in addresses.
    var web: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(web s: String) { self.init(base64Encoded: s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - s.count % 4) % 4)) }
}

/// Where the browser brings the reader back to: a port of 127.0.0.1 that macOS picks, so no other computer reaches it. It is open until the one right call came.
struct Door {
    let port: UInt16
    private let fd = socket(AF_INET, SOCK_STREAM, 0)
    init?() {
        var a = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        (a.sin_family, a.sin_addr.s_addr) = (sa_family_t(AF_INET), UInt32(0x7F00_0001).bigEndian)
        let fd = fd, open = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && listen(fd, 16) == 0 && getsockname(fd, $0, &size) == 0 } }
        port = UInt16(bigEndian: a.sin_port)
        _ = fcntl(fd, F_SETFL, O_NONBLOCK) // a guest who left before the door opened must not keep the others waiting
        if !open { return nil }
    }

    /// The first call for which `isRight` holds. Every page in the browser and every program of this Mac can knock here, so all others get a no and change nothing. Browsers also hold a line and say
    /// nothing: nobody waits for those.
    func wait(_ isRight: ([String: String]) -> Bool) -> [String: String] {
        var guests: [(fd: Int32, said: [UInt8], since: Date)] = []
        while true {
            var ready = ([fd] + guests.map(\.fd)).map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            guard poll(&ready, nfds_t(ready.count), 1000) >= 0 else { continue }
            for i in guests.indices.reversed() {
                var piece = [UInt8](repeating: 0, count: 4096)
                let n = ready[i + 1].revents == 0 ? 0 : read(guests[i].fd, &piece, piece.count)
                guests[i].said += piece[..<max(0, n)]
                let head = String(decoding: guests[i].said, as: UTF8.self), whole = head.contains("\r\n\r\n")
                if whole, let call = asked(head), isRight(call) {
                    answer(guests[i].fd, "200 OK", "<!doctype html><meta charset=utf-8><title>iFind</title><style>:root{color-scheme:light dark}body{font:17px -apple-system,sans-serif;text-align:center;margin-top:30vh}</style><p>You can go back to iFind.")
                    guests.forEach { close($0.fd) }; close(fd)
                    return call
                }
                if whole { answer(guests[i].fd, "404 Not Found", "") }
                if whole || ready[i + 1].revents != 0 && n <= 0 || guests[i].said.count > 16_000 || guests[i].since.timeIntervalSinceNow < -10 { close(guests[i].fd); guests.remove(at: i) }
            }
            if ready[0].revents != 0 {
                let guest = accept(fd, nil, nil); var yes: Int32 = 1
                guard guest >= 0 else { continue }
                setsockopt(guest, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) // one that hangs up is not the end of this program
                if guests.count < 32 { guests.append((guest, [], Date())) } else { close(guest) }
            }
        }
    }
    /// What stands behind the "?" of a call for this place, in the one way that the browser makes it. No page can make a browser call it by another name (Host), and nothing may stand there twice.
    private func asked(_ head: String) -> [String: String]? {
        let lines = head.components(separatedBy: "\r\n"), first = lines[0].components(separatedBy: " ")
        guard first.count == 3, first[0] == "GET", lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port)" }), let url = URLComponents(string: first[1]), url.path == "/auth/callback", url.host == nil else { return nil }
        let items = (url.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        return Set(items.map(\.0)).count == items.count ? Dictionary(uniqueKeysWithValues: items) : nil
    }
    private func answer(_ to: Int32, _ status: String, _ page: String) {
        let all = Array(("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
            + "X-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n\r\n" + page).utf8)
        _ = write(to, all, all.count) // less than the smallest buffer of macOS, so it goes in one piece
        shutdown(to, SHUT_WR)
    }
}

// ---------- the errand ----------

guard CommandLine.arguments.count == 2, let first = line() else { exit(2) }
let who = CommandLine.arguments[1], company = Company(rawValue: who) ?? .plan
guard who == "plan" || who == "part" || company.rawValue == who, let second = who == "plan" || who == "part" ? [] : line() else { exit(2) }
Thread.detachNewThread { // iFind closed this end, or is gone. Only a renewal is brought to its end first (`whole`), and iFind waits 30 seconds for that
    var rest = [UInt8](repeating: 0, count: 4096)
    while read(0, &rest, rest.count) > 0 {}
    _ = whole.wait(timeout: .now() + 28)
    _exit(0)
}
do {
    let tokens = object(first) ?? [:]
    switch who {
    case "plan":
        limit(patience.1, Failure("Nobody came back from the browser, so the sign-in is over."))
        try await Plan.signIn(tokens)
    case "part":
        limit(patience.0, Failure("ChatGPT did not confirm this. You can also take iFind out in the settings of ChatGPT."))
        try await Plan.part(tokens)
    default:
        guard let o = object(second) else { throw company.why(400, "") }
        if o["do"] as? String == "models" { limit(patience.0, company.why(URLError(.timedOut))) }
        guard company == .plan else {
            let key = String(decoding: first, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            guard clean(key) else { throw company.why(401, "") } // something else was on the clipboard, and it stays here
            try await answer(company, key, o)
            break
        }
        var now = tokens, fresh = false
        if now["until"] as? Double ?? 0 < Date().timeIntervalSince1970 + 300 { now = try await Plan.renew(now); fresh = true }
        do { try await answer(company, now["access"] as? String ?? "", o) } catch let e as Failure where e.over && !fresh && !spoke {
            now = try await Plan.renew(now) // OpenAI ended them before their time
            try await answer(company, now["access"] as? String ?? "", o)
        }
    }
} catch let e as Failure { say(e) } catch { say(company.why(error as? URLError ?? URLError(.cannotConnectToHost))) }
