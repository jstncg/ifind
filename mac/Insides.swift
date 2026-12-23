import AppKit
import IOKit.ps
import PDFKit
import QuickLookThumbnailing
import SQLite3
import UniformTypeIdentifiers
import Vision

/// What is inside the links, files and photos of your chats: a page's title, the text of a document, the words in a picture and
/// what it shows. Read once in the background, newest first, and kept in a database of our own on this Mac. The page gets it in
/// pages (/api/insides) and searches it together with the texts.
final class Insides {
    static let shared = Insides()
    static let path = real(ChatDB.env["IFIND_STORE"].map { URL(fileURLWithPath: $0) }
        ?? ChatDB.env["IFIND_CHAT_DB"].map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("insides.db") }
        ?? Seal.folder.appendingPathComponent("insides.db"))
    /// The file, in the folder where that really is. Another program could put a link in place of the file that leads to chat.db, and iFind would write into that: so it is opened
    /// with NOFOLLOW. SQLite then refuses a link in the way there too, and a home may lie behind one.
    private static func real(_ file: URL) -> URL {
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let way = realpath(folder.path, nil) else { return file }
        defer { free(way) }
        return URL(fileURLWithPath: String(cString: way)).appendingPathComponent(file.lastPathComponent)
    }

    struct Job { let kind, key, guid: String, path: String, type: UTType?, name: String, payload: Data? }
    struct Found { var title = "", site = "", body = "", labels = "" }

    private let queue = DispatchQueue(label: "co.ryulabs.ifind.insides", qos: .background)
    private let lock = NSLock()
    private var db: OpaquePointer?
    private var done = Set<String>(), waiting = false, newest: Int64 = 0
    private var looked = Date.distantPast, visit = Date.distantPast, forgot = Date.distantPast, stuck = 0, hurry = false
    private var away = Set<String>(), awayVersion = 0 // the photos and files that are not on this Mac, by the guid of the attachment
    private(set) var left = 0, total = 0
    static let keepText = 20_000 // characters of one document

    /// Without Full Disk Access there is nothing to read and to keep. iFind leaves its folder alone then: without a certificate, macOS would ask about it.
    static var allowed: Bool { access(ChatDB.messagesPath, R_OK) == 0 }

    // MARK: The last searches, and the people of the start page

    /// Here and not in the settings of the app: `defaults read` shows those to every program.
    static func kept() -> [String: String] {
        guard let db = try? ChatDB.open(path.path) else { return [:] } // of its own: the reader may be busy, and the page waits for this
        defer { sqlite3_close(db) }
        var out: [String: String] = [:]
        ChatDB.each(db, "SELECT name, value FROM kept") { if let name = $0.text(0) { out[name] = $0.text(1) } }
        return out
    }
    private static let keeper = DispatchQueue(label: "co.ryulabs.ifind.keeper")
    /// now: waits until it is written, so never on the main thread.
    static func keep(_ values: [String: String], now: Bool = false) {
        let write = { for (name, value) in values { shared.write("INSERT OR REPLACE INTO kept (name, value) VALUES (?1, ?2)", [name, value]) } }
        now ? keeper.sync(execute: write) : keeper.async(execute: write)
    }

    /// iFind has read something new in a file, or all texts by their meaning: the page wants to know.
    static var news: (() -> Void)?
    var usable: Bool { db != nil }
    private init() {
        guard sqlite3_open_v2(Insides.path.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { db = nil; return }
        sqlite3_busy_timeout(db, 10_000) // Meaning.swift writes to the same file
        // It holds words from your chats: for this user only.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Insides.path.path)
        // And only on this Mac: Time Machine leaves the folder out. iFind can read all of it again, except the last searches.
        var folder = Insides.path.deletingLastPathComponent(), here = URLResourceValues()
        here.isExcludedFromBackup = true
        try? folder.setResourceValues(here)
        sqlite3_exec(db, """
        PRAGMA journal_mode = WAL;
        CREATE TABLE IF NOT EXISTS inside (seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, key TEXT UNIQUE, guid TEXT, title TEXT, site TEXT, body TEXT, labels TEXT, tries INTEGER);
        CREATE TABLE IF NOT EXISTS kept (name TEXT PRIMARY KEY, value TEXT);
        """, nil, nil, nil)
        // What an older reader gave up on gets a new chance from a newer one. Raise the number when the reader changes.
        let reader = 2
        var known = 0
        ChatDB.each(db!, "PRAGMA user_version") { known = Int($0.int(0)) }
        if known < reader { sqlite3_exec(db, "DELETE FROM inside WHERE tries > 0; PRAGMA user_version = \(reader)", nil, nil, nil) }
        // tries is 1 while a file is being read. One that took iFind down with it stays at 2 and is left alone.
        ChatDB.each(db!, "SELECT key FROM inside WHERE tries != 1") { if let k = $0.text(0) { self.done.insert(k) } }
    }

    // MARK: What is only in iCloud

    /// Messages keeps old photos and files in iCloud and gets one when a person clicks it there. Its agent takes that order only from
    /// apps with a permission of Apple's own ("com.apple.imagent.chat"), so iFind cannot ask. It can say so, and look again.
    func cloud() -> (keys: Set<String>, version: Int) { lock.lock(); defer { lock.unlock() }; return (away, awayVersion) }

    /// iFind sent someone to Messages, where a click loads a photo: for three minutes, look at all of them each time Messages writes.
    func lookSoon() { lock.lock(); visit = Date(); lock.unlock() } // not on the queue: the first read can hold that for long

    /// Counts and sizes only, for `iFind --stats`.
    static func cloudCounts() -> String {
        guard let db = try? ChatDB.open(ChatDB.messagesPath) else { return "" }
        defer { sqlite3_close(db) }
        var kinds: [String: (n: Int64, bytes: Int64, unknown: Int64)] = [:], chats: [Int64: (n: Int64, bytes: Int64)] = [:], synced = Set<String>(), inCloud: Int64 = 0, seen = Set<String>()
        ChatDB.each(db, "SELECT guid FROM attachment WHERE ck_record_id IS NOT NULL AND ck_record_id != ''") { if let g = $0.text(0) { synced.insert(g) } }
        ChatDB.each(db, """
        SELECT a.guid, a.filename, a.mime_type, a.total_bytes, c.chat_id FROM attachment a JOIN message_attachment_join j ON j.attachment_id = a.ROWID JOIN chat_message_join c ON c.message_id = j.message_id
        WHERE a.is_sticker = 0 AND a.filename IS NOT NULL AND a.filename NOT LIKE '%.pluginPayloadAttachment'
        """) { row in
            guard let guid = row.text(0), let raw = row.text(1), seen.insert(guid).inserted, !FileManager.default.fileExists(atPath: (raw as NSString).expandingTildeInPath) else { return }
            let mime = row.text(2) ?? "", bytes = row.int(3), kind = mime.hasPrefix("image/") ? "photos" : mime.hasPrefix("video/") ? "videos" : "files"
            let old = kinds[kind] ?? (0, 0, 0), chat = chats[row.int(4)] ?? (0, 0)
            kinds[kind] = (old.n + 1, old.bytes + bytes, old.unknown + (bytes == 0 ? 1 : 0))
            chats[row.int(4)] = (chat.n + 1, chat.bytes + bytes)
            if synced.contains(guid) { inCloud += 1 }
        }
        let mb = { (b: Int64) in "\(b / 1_000_000) MB" }
        let top = chats.values.sorted { $0.n > $1.n }
        return "not on this Mac: " + kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.n), \(mb($0.value.bytes)), size unknown \($0.value.unknown)" }.joined(separator: "; ")
            + "; with an iCloud record \(inCloud); in \(chats.count) chats, the largest: " + top.prefix(8).map { "\($0.n) (\(mb($0.bytes)))" }.joined(separator: ", ")
            + "; the 5 largest together \(top.prefix(5).reduce(0) { $0 + $1.n }) (\(mb(top.prefix(5).reduce(0) { $0 + $1.bytes })))"
    }

    // MARK: Reading

    /// Looks for links, files and photos that are not read yet. Called at the start and each time Messages writes.
    func wake() {
        lock.lock(); defer { lock.unlock() }
        guard !waiting, db != nil else { return }
        waiting = true
        queue.asyncAfter(deadline: .now() + (newest == 0 ? 0 : 2)) { // while it reads, run() itself sees `waiting`
            self.lock.lock(); let due = self.waiting; self.lock.unlock()
            if due { self.run() }
        }
    }

    private func run() {
        lock.lock(); waiting = false; lock.unlock()
        forget()
        var jobs = Array(todo().reversed()), known = Set(jobs.map(\.key)) // the last one is next
        total = done.count + jobs.count
        var skipped = 0
        while let job = jobs.popLast() {
            lock.lock(); let full = stuck >= 8; lock.unlock()
            if full, job.kind != "link" { skipped += 1; continue }
            left = jobs.count + 1 + skipped
            let began = Date()
            autoreleasepool { if let found = patient(job) { save(job, found) } }
            if job.kind != "link" { Insides.rest(after: Date().timeIntervalSince(began)) }
            // What came in meanwhile goes before the old ones.
            lock.lock(); let more = waiting; lock.unlock()
            if more {
                Thread.sleep(forTimeInterval: 2)
                lock.lock(); waiting = false; lock.unlock()
                let new = todo().filter { known.insert($0.key).inserted || $0.kind == "link" }
                let again = Set(new.map(\.key))
                jobs = jobs.filter { !again.contains($0.key) } + new.reversed()
                total = done.count + jobs.count
            }
        }
        left = skipped // the menu says so. They come when a slow one ends, or with the next start
    }

    /// Reads one, but not forever: a broken file must not stop the others. It stays marked, so iFind leaves it alone.
    /// The first photo can take long, because macOS then prepares its models for this Mac.
    private func patient(_ job: Job) -> Found? {
        if job.kind == "link" { return read(job) }
        let done = DispatchSemaphore(value: 0), box = Box()
        mark(job)
        DispatchQueue.global(qos: hurry ? .userInitiated : .utility).async { 
            let f = autoreleasepool { self.read(job) }
            self.lock.lock(); let late = box.late; if late { self.stuck -= 1 } else { box.found = f }; self.lock.unlock()
            done.signal()
            if late { self.wake() }
        }
        if done.wait(timeout: .now() + (job.kind == "photo" ? 300 : 30)) == .success { return box.found }
        lock.lock(); let there = box.found; if there == nil { box.late = true; stuck += 1 }; lock.unlock() // its thread still works. With eight of them the others wait until one ends
        if let there { return there }
        mark(job)
        self.done.insert(job.key)
        return nil
    }
    private final class Box { var found: Found?, late = false }

    /// Half the time at rest, more on battery, and none of the work while the Mac is hot or saves power. `plugged` is the rest on power, as a share of the work.
    static func rest(after busy: TimeInterval, plugged: Double = 1) {
        if ChatDB.env["IFIND_CHAT_DB"] != nil { return } // tests do not wait
        while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue || ProcessInfo.processInfo.isLowPowerModeEnabled { Thread.sleep(forTimeInterval: 30) }
        Thread.sleep(forTimeInterval: min(5, busy * (Insides.onBattery ? 4 : plugged)))
    }

    static var onBattery: Bool {
        let now = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(now)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey
    }

    /// Messages takes what somebody deleted out of its chat at once, and keeps the row for some weeks.
    private static let inChat = "EXISTS (SELECT 1 FROM chat_message_join WHERE message_id = m.ROWID)"
    private func todo() -> [Job] {
        guard let chats = try? ChatDB.open(ChatDB.messagesPath) else { return [] }
        defer { sqlite3_close(chats) }
        // A link gets its title some seconds after its text: look at the last texts again.
        // Every ten minutes at all of them, and after a visit to Messages: a photo that was still in iCloud may be here now.
        lock.lock(); let visited = visit; lock.unlock()
        let from = Date().timeIntervalSince(looked) > 600 || Date().timeIntervalSince(visited) < 180 ? 0 : max(0, newest - 200)
        if from == 0 { looked = Date() }
        var cloud = Set<String>(), fresh = false
        defer {
            if from == 0 { lock.lock(); if cloud != away { away = cloud; awayVersion += 1 }; lock.unlock() }
            if fresh { DispatchQueue.global().asyncAfter(deadline: .now() + 3) { self.lookSoon(); self.wake() } }
        }
        var links: [Job] = [], files: [Job] = [], photos: [Job] = []
        ChatDB.each(chats, "SELECT ROWID, guid, payload_data FROM message m WHERE ROWID > \(from) AND balloon_bundle_id = 'com.apple.messages.URLBalloonProvider' AND payload_data IS NOT NULL AND \(Insides.inChat) ORDER BY ROWID DESC") { row in
            guard let guid = row.text(1), !self.done.contains(guid), let payload = row.data(2) else { return }
            links.append(Job(kind: "link", key: guid, guid: guid, path: "", type: nil, name: "", payload: payload))
        }
        ChatDB.each(chats, """
        SELECT a.guid, m.guid, a.filename, a.mime_type, a.uti, a.transfer_name FROM message_attachment_join j JOIN attachment a ON a.ROWID = j.attachment_id
        JOIN message m ON m.ROWID = j.message_id WHERE m.ROWID > \(from) AND a.filename IS NOT NULL AND a.is_sticker = 0 AND \(Insides.inChat) ORDER BY m.date DESC
        """) { row in
            guard let key = row.text(0), !self.done.contains(key), let guid = row.text(1), let raw = row.text(2), !raw.hasSuffix(".pluginPayloadAttachment") else { return }
            let path = (raw as NSString).expandingTildeInPath
            let type = row.text(3).flatMap { UTType(mimeType: $0) } ?? row.text(4).flatMap { UTType($0) } ?? UTType(filenameExtension: (path as NSString).pathExtension)
            let photo = type?.conforms(to: .image) == true
            if type?.conforms(to: .audiovisualContent) == true { return }
            guard FileManager.default.fileExists(atPath: path), !Access.hides(path) else { cloud.insert(key); return } // still in iCloud: see `looked`
            // It may still be on its way: half a photo must not count as read.
            if !self.hurry, let changed = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.attributeModificationDateKey]))?.attributeModificationDate, abs(changed.timeIntervalSinceNow) < 3 { fresh = true; return }
            let job = Job(kind: photo ? "photo" : "file", key: key, guid: guid, path: path, type: type, name: row.text(5) ?? (path as NSString).lastPathComponent, payload: nil)
            if photo { photos.append(job) } else { files.append(job) }
        }
        ChatDB.each(chats, "SELECT max(ROWID) FROM message") { self.newest = $0.int(0) }
        return links + files + photos
    }

    private func read(_ job: Job) -> Found {
        switch job.kind {
        case "link": return job.payload.map(LinkPreview.inside) ?? Found()
        case "photo": return Insides.picture(URL(fileURLWithPath: job.path))
        default: return Insides.document(URL(fileURLWithPath: job.path), job.type)
        }
    }

    // MARK: Pictures

    static func picture(_ url: URL) -> Found {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1800,
                                                                         kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return Found() }
        return see(onWhite(image), name: true)
    }

    /// A picture with a clear background would turn black, and its text with it.
    private static func onWhite(_ image: CGImage) -> CGImage {
        let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo),
              let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        c.setFillColor(gray: 1, alpha: 1); c.fill(box); c.draw(image, in: box)
        return c.makeImage() ?? image
    }

    /// Apple's own models, on this Mac: the text in a picture and what it shows.
    static func see(_ image: CGImage, name: Bool) -> Found {
        let words = VNRecognizeTextRequest(), things = VNClassifyImageRequest()
        words.recognitionLevel = .accurate
        words.automaticallyDetectsLanguage = true
        if ChatDB.env["IFIND_UNITS"] == "cpu" { // a test, as in Meaning.swift: the accurate reader waits for the Neural Engine whatever one asks, the quick one never does, and it can read the made-up photos too
            words.recognitionLevel = .fast
            for (stage, devices) in (try? things.supportedComputeStageDevices) ?? [:] { things.setComputeDevice(devices.first { if case .cpu = $0 { true } else { false } }, for: stage) }
        }
        try? VNImageRequestHandler(cgImage: image).perform(name ? [words, things] : [words])
        let lines = (words.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.3 }.map(\.string)
        var seen = (things.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.6) && $0.confidence > 0.05 }.sorted { $0.confidence > $1.confidence }.prefix(14)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        let text = lines.joined(separator: "\n")
        // The model seldom says "receipt", but a paper with a total, a tax or a card and two amounts is one.
        let amounts = text.ranges(of: #/\d+[.,]\d{2}\b/#).count
        if name, amounts >= 2, text.range(of: "\\b(sub)?total\\b|\\bamount\\b|\\bvisa\\b|\\bmastercard\\b|\\btax\\b|\\bHST\\b", options: [.regularExpression, .caseInsensitive]) != nil { seen.insert("receipt", at: 0) }
        return Found(body: String(text.prefix(6000)), labels: seen.joined(separator: ", "))
    }

    // MARK: Documents

    static func document(_ url: URL, _ type: UTType?) -> Found {
        let end = url.pathExtension.lowercased()
        if type?.conforms(to: .pdf) == true || end == "pdf" { return pdf(url) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size < 60_000_000 else { return Found() }
        func cut(_ s: String) -> Found { Found(body: String(s.prefix(keepText))) }
        switch end {
        case "docx", "doc", "rtf", "odt", "rtfd":
            let kinds: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument, "rtfd": .rtfd]
            return cut((try? NSAttributedString(url: url, options: [.documentType: kinds[end]!], documentAttributes: nil))?.string ?? "")
        case "pptx": return cut(plain(unzip(url, "ppt/slides/slide*.xml", "ppt/notesSlides/*.xml")))
        case "xlsx": return cut(plain(unzip(url, "xl/sharedStrings.xml", "xl/workbook.xml")))
        case "pages", "numbers", "key": // their text is packed; the picture of the first page is not
            guard let source = CGImageSourceCreateWithData(unzip(url, "preview.jpg") as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return Found() }
            return see(image, name: false)
        case "html", "htm": return cut(plain((try? Data(contentsOf: url)) ?? Data()))
        default:
            guard type?.conforms(to: .text) == true || ["txt", "md", "csv", "json", "vcf", "ics", "srt", "log"].contains(end), size < 5_000_000, let data = try? Data(contentsOf: url) else { return Found() }
            return cut(String(decoding: data, as: UTF8.self))
        }
    }

    private static func pdf(_ url: URL) -> Found {
        guard let doc = PDFDocument(url: url) else { return Found() }
        var text = ""
        for i in 0..<min(doc.pageCount, 60) where text.count < keepText { text += (doc.page(at: i)?.string ?? "") + "\n" }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 { // a scan: read its pictures
            for i in 0..<min(doc.pageCount, 4) {
                guard let page = doc.page(at: i) else { continue }
                let box = page.bounds(for: .cropBox), scale = 1800 / max(box.width, box.height, 1)
                let shot = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .cropBox)
                if let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) { text += see(image, name: false).body + "\n" }
            }
        }
        let title = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) ?? ""
        return Found(title: title, site: "\(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s")", body: String(text.prefix(keepText)))
    }

    private static func unzip(_ url: URL, _ parts: String...) -> Data {
        Seal.ask("/usr/bin/unzip", ["-p", "/dev/fd/0"] + parts, about: url.path) ?? Data()
    }

    /// The text of a page without its tags. One walk from start to end, so a page made of open tags costs no more than another.
    private static func plain(_ xml: Data) -> String {
        let b = [UInt8](xml.prefix(5_000_000)), open = UInt8(ascii: "<"), shut = UInt8(ascii: ">"), space = UInt8(ascii: " ")
        var out: [UInt8] = [], i = 0
        out.reserveCapacity(min(b.count, 200_000))
        func says(_ word: String, at i: Int) -> Bool { let w = Array(word.utf8); return i + w.count <= b.count && !w.indices.contains { b[i + $0] | 32 != w[$0] | 32 } }
        while i < b.count, out.count < keepText * 6 {
            guard b[i] == open else { out.append(b[i]); i += 1; continue }
            if let end = ["script", "style"].first(where: { says($0, at: i + 1) }) {
                i += 1
                while i < b.count, !(b[i] == open && says("/" + end, at: i + 1)) { i += 1 }
            }
            while i < b.count, b[i] != shut { i += 1 }
            i += 1
            if out.last != space { out.append(space) }
        }
        return String(decoding: out, as: UTF8.self)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    // MARK: The store

    /// What somebody deleted in Messages, or took back, goes from here too. It looks at each start of iFind, and then once a day. The numbers of its text go in the same way (Meaning.swift).
    private func forget() {
        guard Date().timeIntervalSince(forgot) > 86_400, let chats = try? ChatDB.open(ChatDB.messagesPath) else { return }
        defer { sqlite3_close(chats) }
        var gone = done
        for there in ["SELECT guid FROM message m WHERE payload_data IS NOT NULL AND \(Insides.inChat)",
                      "SELECT a.guid FROM message_attachment_join j JOIN attachment a ON a.ROWID = j.attachment_id JOIN message m ON m.ROWID = j.message_id WHERE \(Insides.inChat)"] {
            guard ChatDB.each(chats, there, { if let key = $0.text(0) { gone.remove(key) } }) else { return } // the database stopped on the way, so nobody can tell
        }
        gone = Insides.sure(gone, of: done, in: db, "missed_inside")
        Insides.drop(gone, from: "inside", by: "key", in: db)
        done.subtract(gone); forgot = Date()
    }
    /// Which of the missing ones somebody has really deleted: those that two looks have missed, a day apart. While iCloud fills the database of Messages, for days and with pauses, many are missing that will come,
    /// and a photo that is only in iCloud could not be read again. So as soon as more than a twentieth of all is missing, or one comes back, it is slow, until a month after that: only what is missing for a month goes.
    /// And nothing goes before it has looked on ten days since then, with no two weeks without a look among them: while the Mac is off, nothing can come back.
    static func sure(_ missing: Set<String>, of all: Set<String>, in db: OpaquePointer?, _ table: String) -> Set<String> {
        guard let db else { return [] }
        var since: [String: Int64] = [:], s: OpaquePointer?
        sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS \(table) (key TEXT PRIMARY KEY, at INTEGER) WITHOUT ROWID", nil, nil, nil)
        ChatDB.each(db, "SELECT key, at FROM \(table)") { if let key = $0.text(0) { since[key] = $0.int(1) } }
        let now = Int64(Date().timeIntervalSince1970), month: Int64 = 2_592_000, day: Int64 = 72_000 // 20 hours: who starts the Mac each morning starts it a little earlier now and then
        // Three rows of their own, no guid begins with a space: on how many days it looked, on which one last, and when so much was missing or something came back.
        var looks = since.removeValue(forKey: " looks") ?? 0, last = since.removeValue(forKey: " last") ?? 0, many = since.removeValue(forKey: " many") ?? 0
        if now - last > 1_209_600 { looks = 0 }
        if now - last > day { (looks, last) = (looks + 1, now) }
        if missing.count * 20 > all.count { if now - many >= month || since.count * 20 <= all.count { looks = 1 }; many = now } // only looks since then count, not those of ordinary days before
        if since.keys.contains(where: { all.contains($0) && !missing.contains($0) }) { (since, looks, many) = ([:], 1, now) }
        let wait = now - many < month ? month : day
        if wait == day, looks >= 10 { many = 0 } // over
        let sure: Set<String> = many > 0 && looks < 10 ? [] : missing.filter { since[$0].map { now - $0 > wait } ?? false }
        sqlite3_exec(db, "BEGIN; DELETE FROM \(table)", nil, nil, nil)
        if sqlite3_prepare_v2(db, "INSERT INTO \(table) VALUES (?1, ?2)", -1, &s, nil) == SQLITE_OK {
            for (key, at) in missing.subtracting(sure).map({ ($0, since[$0] ?? now) }) + [(" looks", looks), (" last", last), (" many", many)] {
                sqlite3_bind_text(s, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)); sqlite3_bind_int64(s, 2, at); sqlite3_step(s); sqlite3_reset(s)
            }
        }
        sqlite3_finalize(s)
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
        return sure
    }
    /// Deletes rows, and nothing of them stays in the file or in its journal.
    static func drop(_ keys: Set<String>, from table: String, by column: String, in db: OpaquePointer?) {
        guard !keys.isEmpty else { return }
        var s: OpaquePointer?
        sqlite3_exec(db, "PRAGMA secure_delete = ON; BEGIN", nil, nil, nil)
        if sqlite3_prepare_v2(db, "DELETE FROM \(table) WHERE \(column) = ?1", -1, &s, nil) == SQLITE_OK {
            for key in keys { sqlite3_bind_text(s, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)); sqlite3_step(s); sqlite3_reset(s) }
        }
        sqlite3_finalize(s)
        sqlite3_exec(db, "COMMIT; PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil)
    }

    private func mark(_ job: Job) {
        write("INSERT INTO inside (kind, key, guid, tries) VALUES (?1, ?2, ?3, 1) ON CONFLICT (key) DO UPDATE SET tries = tries + 1", [job.kind, job.key, job.guid])
    }

    private func save(_ job: Job, _ f: Found) {
        // A link with no title yet comes again.
        if job.kind == "link", f.title.isEmpty { return }
        if write("INSERT OR REPLACE INTO inside (kind, key, guid, title, site, body, labels, tries) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 0)", [job.kind, job.key, job.guid, f.title, f.site, f.body, f.labels]) { done.insert(job.key); Insides.news?() }
    }

    @discardableResult private func write(_ sql: String, _ values: [String]) -> Bool {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(s) }
        for (i, v) in values.enumerated() { sqlite3_bind_text(s, Int32(i + 1), v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        return sqlite3_step(s) == SQLITE_DONE
    }

    /// What was read after `seq`: [kind, key, guid, title, site, body, labels].
    func rows(after seq: Int64, limit: Int) -> [String: Any] {
        var out: [[String]] = [], last = seq
        if let db {
            ChatDB.each(db, "SELECT seq, kind, key, guid, title, site, body, labels FROM inside WHERE seq > \(seq) AND tries = 0 ORDER BY seq LIMIT \(limit)") { row in
                last = row.int(0)
                out.append((1...7).map { row.text(Int32($0)) ?? "" })
            }
        }
        return ["rows": out, "seq": last, "left": left, "total": total, "cloud": cloud().version]
    }

    private var times: [String: [Double]] = [:]
    /// Counts and times only, for `iFind --stats`.
    func counts() -> String {
        var out: [String] = ["\(left) of \(total) to go, \(cloud().keys.count) only in iCloud"] + times.sorted { $0.key < $1.key }.map { k, v in
            let s = v.sorted(); return "\(k) seconds first \(String(format: "%.2f", v[0])) median \(String(format: "%.2f", s[s.count / 2])) longest \(String(format: "%.2f", s.last!))"
        }
        if let db { ChatDB.each(db, "SELECT kind, count(*), sum(title != ''), sum(body != ''), sum(labels != ''), sum(tries > 0) FROM inside GROUP BY kind") { r in
            out.append("\(r.text(0) ?? "?") \(r.int(1)) with-title \(r.int(2)) with-text \(r.int(3)) with-things \(r.int(4)) not-read \(r.int(5))")
        } }
        return out.joined(separator: "; ")
    }

    /// Reads everything now, without rest. For tests and for `iFind --index SECONDS`.
    func readAll(until end: Date) {
        queue.sync {
            looked = .distantPast; hurry = true
            let jobs = todo()
            (total, left) = (done.count + jobs.count, jobs.count)
            for job in jobs where Date() < end {
                let began = Date()
                autoreleasepool { if let found = patient(job) { save(job, found) } }
                left -= 1
                times[job.kind, default: []].append(Date().timeIntervalSince(began))
            }
            hurry = false
        }
    }
}

/// The first page of a document, as Quick Look draws it.
func firstPage(_ url: URL, side: Int) -> CGImage? {
    let ask = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 1, representationTypes: .thumbnail), wait = DispatchSemaphore(value: 0)
    var out: CGImage?
    QLThumbnailGenerator.shared.generateBestRepresentation(for: ask) { made, _ in out = made?.cgImage; wait.signal() }
    return wait.wait(timeout: .now() + 4) == .success ? out : nil
}
