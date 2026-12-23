import Accelerate
import CoreML
import Foundation
import SQLite3

/// What a text means, as 768 numbers: texts that mean the same point the same way, also when they share no word. "who got fired" finds
/// "they let marcus go". The model (all-mpnet-base-v2, Apache 2.0, trained for this job by mac/model/train.py) runs on this Mac. Each text is read once,
/// the newest first, in the background, and its numbers are kept in insides.db. Searching is a multiplication with all of them.
final class Meaning {
    static let shared = Meaning()
    static let size = 768
    /// One table per model: the numbers of two models say nothing about each other. The table of the model before goes.
    private static let table = "meaning_find1", old = "meaning_mpnet"

    /// What the model takes at once (mac/model/convert.py): 4 rows of 64 pieces, with up to 8 texts in a row that do not see each other. Most texts are short.
    private static let rows = 4, length = 64, inRow = 8

    private let queue = DispatchQueue(label: "co.ryulabs.ifind.meaning", qos: .utility), lock = NSLock(), disk = NSLock()
    private static let words: [String: Int32] = {
        guard let url = Bundle.main.url(forResource: "words", withExtension: "txt"), let all = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return Dictionary(all.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { (String($0.element), Int32($0.offset)) }, uniquingKeysWith: { a, _ in a })
    }()
    private var db: OpaquePointer?
    private var guids: [String] = [], known = Set<String>()
    /// 768 for each guid, in blocks of 8,192 texts. New ones go behind the others, so a search that looks at the block meanwhile sees only what it knows. shortcut: 768 bytes for each text; fewer numbers per text if that is ever too much
    private var numbers: [Block] = []
    /// Straight from macOS: what `malloc` gives goes back to iFind and not to macOS when nobody needs it any more.
    private final class Block {
        let start: UnsafeMutablePointer<Int8>
        init?() {
            guard let some = mmap(nil, Meaning.block * Meaning.size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0), some != MAP_FAILED else { return nil }
            start = some.assumingMemoryBound(to: Int8.self)
        }
        deinit { munmap(start, Meaning.block * Meaning.size) }
    }
    private static let block = 8192
    /// Are the guids and the numbers in memory? They go after ten minutes without a question, 130 MB with 200 thousand texts, and come back from the store before the next one. iFind always runs, and nobody searches most of the time.
    private var here = true, used = Date(), waits = false, stored = true // stored: the store has all of them. When the disk is full it has not, and then they stay
    #if IFIND_TESTS
    private(set) static var went = 0 // how often they went
    #endif
    private static let pause = Double(ChatDB.env["IFIND_PAUSE"] ?? "") ?? 600
    private var waiting = false, begun = false, complete = false
    private var stopped = false // the database stopped on the way, so not every text was looked at
    private var looked = Date.distantPast // at every text, for the last time
    private var edits: [String: Int64] = [:] // the last edit of a text that iFind has seen, by its guid
    private(set) var left = 0
    /// For the page: `left`, but only while most texts are not read yet, after an install or with a new model. A few new ones are no news.
    var learning: Int { mostlyNew ? left : 0 }
    private var mostlyNew = false

    // MARK: The model

    /// For one thread at a time, as Apple asks.
    private struct Model { let model: MLModel, turn = NSLock() }
    /// What works now. On the Neural Engine one is for the questions and one for the reading: a question waits for one prediction at most. They share the weights, so the second costs 2 MB.
    /// The first time, macOS prepares the model for this Mac: 10 seconds of work, and up to 80 with its queue. Until then the processor does both, with 50 to 90 ms for a question and not 3.
    private static var now: (asking: Model, reading: Model)?
    private static let models = NSLock(), began = DispatchTime.now(), preparing: DispatchGroup = {
        let group = DispatchGroup()
        _ = began
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            if ChatDB.env["IFIND_UNITS"] == "cpu" { return } // a test on a Mac where somebody waits for the Neural Engine: the processor does it all
            let before = prepared()
            // A second iFind prepares it and ends. The work leaves 150 MB in a program, and Core ML loads no other model there meanwhile, so not the one for the processor.
            if let find = Bundle.main.executablePath { _ = Seal.ask(find, ["--quiet", "--prepare"]) }
            guard let asking = load(.cpuAndNeuralEngine) else { return } // the screen keeps the graphics part for itself, and it is slower at this
            let reading = load(.cpuAndNeuralEngine) ?? asking
            models.withLock { now = (asking, reading) }
            // macOS never removes the old ones: 45 MB for each folder where the model was, and 208 MB for the processor. Builds without a certificate each have the model in the app and share this
            // folder, so there only the one for the processor goes. Every program can write here, and could lead iFind to the texts with a link. So `rm` does it, which may not go there.
            let all = prepared(), new = all.filter { before[$0.key] == nil }
            if new.values.contains(true) { _ = Seal.ask("/bin/rm", ["-rf"] + all.keys.filter { new[$0] == false || place != nil && new[$0] == nil }.map(\.path)) }
        }
        return group
    }()

    /// For `iFind --prepare`.
    static func prepare() { _ = load(ChatDB.env["IFIND_UNITS"] == "cpu" ? .cpuOnly : .cpuAndNeuralEngine) }

    /// What macOS prepared of the model: in the caches of iFind one bundle for each place of it and each kind of processor, and whether it is for the Neural Engine. Each has a part for the processor.
    /// The models of macOS that read photos lie in the same folder, without such a part. They are not in here: without them the next photos wait until macOS has prepared them again.
    static func prepared() -> [URL: Bool] {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first, let id = Bundle.main.bundleIdentifier,
              let all = FileManager.default.enumerator(at: caches.appendingPathComponent(id + "/com.apple.e5rt.e5bundlecache"), includingPropertiesForKeys: nil) else { return [:] }
        var out: [URL: Bool] = [:]
        for case let part as URL in all where part.lastPathComponent == "main_bnns" { // <name>.bundle/<chip>.bundle/main/main_bnns
            let bundle = (0..<3).reduce(part) { url, _ in url.deletingLastPathComponent() }
            guard bundle.pathExtension == "bundle" else { continue } // in another order of folders, three up could be the caches of all apps, and `rm` gets this path
            out[bundle] = FileManager.default.fileExists(atPath: part.deletingLastPathComponent().appendingPathComponent("main_ane").path)
        }
        return out
    }

    private static func model(asking: Bool) -> Model? {
        _ = preparing.wait(timeout: began + 0.5) // a prepared one is there in 0.05 seconds
        return models.withLock {
            if now == nil { now = load(.cpuOnly).map { ($0, $0) } }
            return asking ? now?.asking : now?.reading
        }
    }

    private static func load(_ units: MLComputeUnits) -> Model? {
        let c = MLModelConfiguration(); c.computeUnits = units
        for url in [place, inApp] { if let url, let model = try? MLModel(contentsOf: url, configuration: c) { return Model(model: model) } }
        return nil
    }

    private static let inApp = Bundle.main.url(forResource: "Meaning", withExtension: "mlmodelc")
    /// macOS finds a prepared model again by the path and the very file of its weights, and in the app both are new after each update. So the model lies in the folder of the team, where no
    /// other program may change it (Seal.swift), copied there once for each model.
    static let place: URL? = {
        guard let inApp, let folder = Seal.shut, let model = Bundle.main.object(forInfoDictionaryKey: "iFindModel") as? String else { return nil }
        let files = FileManager.default, name = "Meaning-" + model.prefix(12), copy = folder.appendingPathComponent(name + ".mlmodelc"), half = folder.appendingPathComponent(name + ".\(getpid())")
        guard !files.fileExists(atPath: copy.path) else { return copy }
        for old in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where old.hasPrefix("Meaning-") && !old.hasPrefix(name) { Seal.clear(folder.appendingPathComponent(old).path) }
        let whole = (try? files.copyItem(at: inApp, to: half)) != nil
        for part in files.enumerator(atPath: half.path)?.allObjects as? [String] ?? [] where part.contains(".") { Seal.mark(half.path + "/" + part) } // a copy of ours, which `clear` may delete
        if whole { try? files.moveItem(at: half, to: copy) } // all of it or nothing, also when two start at the same time or the disk is full
        Seal.clear(half.path)
        return files.fileExists(atPath: copy.path) ? copy : nil
    }()

    // MARK: Reading

    /// The page reads all texts at the start. Until it has them, the model reads only the newest 50: without the Neural Engine it takes every core, and the page needed 58 seconds and not 23.
    static var pageReads = false
    private var asked = Date.distantPast
    /// The page goes first, for a minute at most, and so does whoever searches.
    private func giveWay() { while Meaning.pageReads && .now() < Meaning.began + 60 || Date().timeIntervalSince(lock.withLock { asked }) < 1 { Thread.sleep(forTimeInterval: 0.1) } }

    /// Reads the texts that are new. Called at the start and each time Messages writes.
    func wake() {
        lock.lock(); defer { lock.unlock() }
        guard !waiting else { return }
        waiting = true
        _ = (Meaning.preparing, Meaning.opened)
        if !begun { queue.async(qos: .userInitiated, flags: .enforceQoS) { self.read(newest: true) } } // at the pace of a question: the newest texts can be found at once, also on a busy Mac
        defer { begun = true }
        queue.asyncAfter(deadline: .now() + (begun ? 1 : 0)) { self.lock.lock(); self.waiting = false; self.lock.unlock(); self.read() }
    }

    /// For tests and `iFind --stats --index`: reads all of it now.
    func readAll(until end: Date) { queue.sync { read(until: end) } }

    /// What was read before. A question waits for it, so it loads at the pace of a question and not at that of the reading.
    private static let opened: DispatchGroup = {
        let group = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: group) { shared.open() }
        return group
    }()

    private func open() {
        guard Insides.shared.usable, sqlite3_open_v2(Insides.path.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { db = nil; return }
        sqlite3_busy_timeout(db, 5000)
        sqlite3_exec(db, "PRAGMA journal_mode = WAL; DROP TABLE IF EXISTS \(Meaning.old); CREATE TABLE IF NOT EXISTS \(Meaning.table) (guid TEXT PRIMARY KEY, v BLOB) WITHOUT ROWID; CREATE TABLE IF NOT EXISTS edits (guid TEXT PRIMARY KEY, at INTEGER) WITHOUT ROWID", nil, nil, nil)
        ChatDB.each(db!, "SELECT guid, at FROM edits") { if let id = $0.text(0) { edits[id] = $0.int(1) } }
        let all = fill()
        lock.withLock { here = all }
        letGo(after: Meaning.pause)
    }

    /// All numbers from the store. false: some did not come, so the next question tries again.
    private func fill() -> Bool {
        lock.withLock { (guids, numbers) = ([], []) }
        var room = true
        // The texts lie scattered in the file: all of them take 4 to 6 seconds from the disk, and 0.3 when all of the file was read once from start to end.
        // Through the file of SQLite: to open and close it once more would take the locks of SQLite away.
        var file: UnsafeMutablePointer<sqlite3_file>?, some = [UInt8](repeating: 0, count: 4 << 20), at: Int64 = 0
        sqlite3_file_control(db, nil, SQLITE_FCNTL_FILE_POINTER, &file)
        while file?.pointee.pMethods?.pointee.xRead?(file, &some, Int32(some.count), at) == SQLITE_OK { at += Int64(some.count) }
        let all = ChatDB.each(db!, "SELECT guid, v FROM \(Meaning.table)") { row in
            guard let id = row.text(0), let v = row.data(1), v.count == Meaning.size else { return }
            v.withUnsafeBytes { if !add(id, $0.bindMemory(to: Int8.self)) { room = false } }
        }
        return all && room
    }

    /// Somebody is about to search. Nothing when the numbers are here.
    func ahead() { DispatchQueue.global(qos: .userInitiated).async { self.load() } }

    private func load() {
        Meaning.opened.wait()
        lock.withLock { used = Date() }
        guard !lock.withLock({ here }) else { return }
        disk.withLock { // nothing new is kept meanwhile, or it would come in twice
            guard !lock.withLock({ here }) else { return } // somebody else was faster
            let all = fill()
            lock.withLock { here = all }
        }
        letGo(after: Meaning.pause)
    }

    /// One timer, however many questions come.
    private func letGo(after seconds: Double) {
        guard lock.withLock({ waits ? false : { waits = true; return true }() }) else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [self] in
            let rest = lock.withLock { waits = false; return Meaning.pause - Date().timeIntervalSince(used) }
            if rest > 0 { return letGo(after: rest + 1) }
            disk.withLock { lock.withLock {
                guard stored, Date().timeIntervalSince(used) >= Meaning.pause else { return }
                (guids, numbers, here) = ([], [], false)
                #if IFIND_TESTS
                Meaning.went += 1
                #endif
            } }
            if lock.withLock({ here && stored }) { letGo(after: Meaning.pause) }
        }
    }

    /// For the search.
    @discardableResult private func add(_ id: String, _ v: UnsafeBufferPointer<Int8>) -> Bool {
        lock.lock(); defer { lock.unlock() } // for one text at a time: the window waits for this lock too
        if guids.count == numbers.count * Meaning.block { guard let new = Block() else { return false }; numbers.append(new) }
        (numbers[numbers.count - 1].start + guids.count % Meaning.block * Meaning.size).update(from: v.baseAddress!, count: Meaning.size)
        guids.append(known.insert(id).memberAfterInsert)
        return true
    }

    private func read(until end: Date = .distantFuture, newest: Bool = false) {
        Meaning.opened.wait()
        if !newest { giveWay() }
        guard db != nil, let new = unread(newest || complete && Date().timeIntervalSince(looked) < 86_400) else { return }
        left = new.reduce(0) { $0 + $1.ids.count }; mostlyNew = left > lock.withLock { known.count }
        var next = 0
        DispatchQueue.concurrentPerform(iterations: Insides.onBattery ? 1 : 2) { _ in // two: one cuts and saves while the model works for the other
            while Date() < end {
                lock.lock(); let part = new[next ..< min(next + min(500, 50 + next), new.count)]; next = part.endIndex; lock.unlock() // small ones first: the newest texts can be found at once
                if part.isEmpty { break }
                if part.startIndex > 0 { giveWay() }
                let began = Date()
                keep(Array(zip(part.map(\.ids), vectors(for: part.map(\.text), asking: false))))
                Insides.rest(after: Date().timeIntervalSince(began), plugged: 0)
            }
        }
        if next == new.count, !newest, !stopped { complete = true }
        mostlyNew = false
        if next > 0 { Insides.news?() }
    }

    /// The texts that are not read yet, the newest first, each once: "haha yes" comes with all its messages. `newest`: only among the last rows, enough when all was read once today.
    /// nil while iFind may not open the chats.
    private func unread(_ newest: Bool) -> [(text: String, ids: [String])]? {
        guard let chats = try? ChatDB.open(ChatDB.messagesPath) else { return nil }
        defer { sqlite3_close(chats) }
        forgetEdited(chats, newest)
        var out: [(text: String, ids: [String])] = [], at: [String: Int] = [:]
        let known = lock.withLock { self.known }
        var gone = newest ? [] : known
        stopped = !ChatDB.each(chats, """
        SELECT guid, text, attributedBody FROM message m WHERE ROWID > \(newest ? "(SELECT max(ROWID) FROM message) - 4000" : "0") AND ifnull(associated_message_type, 0) = 0
        AND ifnull(item_type, 0) = 0 AND (text IS NOT NULL OR attributedBody IS NOT NULL) AND EXISTS (SELECT 1 FROM chat_message_join WHERE message_id = m.ROWID) ORDER BY ROWID DESC
        """) { row in
            guard let id = row.text(0) else { return }
            if known.contains(id) { gone.remove(id); return }
            var text = row.text(1) ?? ""
            if text.isEmpty { text = row.data(2)?.withUnsafeBytes(ChatDB.decodeAttributedBody) ?? "" }
            guard let t = Meaning.worth(text) else { return }
            if let i = at[t] { out[i].ids.append(id) } else { at[t] = out.count; out.append((t, [id])) }
        }
        if !newest, !stopped { // what somebody deleted in Messages, or took back, goes from here too
            looked = Date()
            disk.withLock {
                gone = Insides.sure(gone, of: known, in: db, "missed_meaning")
                Insides.drop(gone, from: Meaning.table, by: "guid", in: db)
                let idle = Set(edits.keys).subtracting(known.subtracting(gone)).subtracting(out.flatMap(\.ids)) // it only says that the numbers are those of the last edit, and here are none and none will come
                Insides.drop(idle, from: "edits", by: "guid", in: db); idle.forEach { edits[$0] = nil }
                lock.withLock { if !gone.isEmpty, stored { self.known.subtract(gone); (guids, numbers, here) = ([], [], false) } } // the next question loads the others. When somebody recovers one, it is read again
            }
        }
        return out
    }

    /// An edited text has other words now, and one that was unsent has none: its numbers go, once for each edit, and it counts as not read.
    private func forgetEdited(_ chats: OpaquePointer, _ newest: Bool) {
        let known = lock.withLock { self.known }
        var new: [String: Int64] = [:]
        ChatDB.each(chats, "SELECT guid, date_edited FROM message WHERE date_edited > 0 \(newest ? "AND ROWID > (SELECT max(ROWID) FROM message) - 4000" : "")") { row in
            if let id = row.text(0), known.contains(id), edits[id] != row.int(1) { new[id] = row.int(1) }
        }
        guard !new.isEmpty else { return }
        edits.merge(new) { $1 }
        disk.withLock {
            Insides.drop(Set(new.keys), from: Meaning.table, by: "guid", in: db)
            var s: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO edits VALUES (?1, ?2)", -1, &s, nil) == SQLITE_OK {
                for (id, at) in new { sqlite3_bind_text(s, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)); sqlite3_bind_int64(s, 2, at); sqlite3_step(s); sqlite3_reset(s) }
            }
            sqlite3_finalize(s)
            lock.withLock {
                self.known.subtract(new.keys)
                for i in guids.indices where new[guids[i]] != nil { guids[i] = "" } // the page knows no text with that name
            }
        }
    }

    /// One word says too little, and a web address nothing.
    private static func worth(_ text: String) -> String? {
        var text = text.replacingOccurrences(of: "\u{FFFC}", with: "") // stands where a photo is
        if text.contains("http") { text = text.replacingOccurrences(of: "https?://\\S+", with: " ", options: .regularExpression) }
        let t = text.split(whereSeparator: \.isWhitespace)
        return t.count < 2 ? nil : String(t.joined(separator: " ").prefix(500))
    }

    /// Keeps what was read: on the disk, then for the search. A text without numbers failed, it comes again the next time iFind starts.
    private func keep(_ read: [(ids: [String], v: [Float]?)]) {
        let found = read.compactMap { r in r.v.map { (r.ids, $0.map { Int8(max(-127, min(127, ($0 * Meaning.scale).rounded()))) }) } }
        disk.lock() // one after the other. A search waits for it only when the numbers are not in memory
        var s: OpaquePointer?, whole = true
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO \(Meaning.table) VALUES (?1, ?2)", -1, &s, nil) == SQLITE_OK {
            for (ids, v) in found { for id in ids {
                sqlite3_bind_text(s, 1, id, -1, copy); sqlite3_bind_blob(s, 2, v, Int32(v.count), copy)
                if sqlite3_step(s) != SQLITE_DONE { whole = false }
                sqlite3_reset(s)
            } }
        } else { whole = false }
        sqlite3_finalize(s)
        if sqlite3_exec(db, "COMMIT", nil, nil, nil) != SQLITE_OK { whole = false }
        let there = lock.withLock { stored = stored && whole; return here }
        for (ids, v) in found { v.withUnsafeBufferPointer { v in ids.forEach { id in if there { add(id, v) } else if whole { _ = lock.withLock { known.insert(id) } } } } }
        disk.unlock()
        lock.lock(); left -= read.reduce(0) { $0 + $1.ids.count }; lock.unlock()
    }

    // MARK: Searching

    /// The texts closest in meaning: [[guid, likeness]], the closest first.
    func near(_ question: String, count: Int = 200) -> [[Any]] {
        lock.withLock { asked = Date() }
        ahead() // while the model works
        guard let q = vectors(for: [question], asking: true)[0] else { return [] }
        var ids: [String] = [], all: [Block] = []
        for _ in 0 ..< 2 { load(); if lock.withLock({ (ids, all) = (guids, numbers); return here }) { break } } // twice: they can go in the moment between
        let scaled = q.map { Int32(($0 * 1024).rounded()) }
        var scores = [Int32](repeating: 0, count: ids.count)
        scaled.withUnsafeBufferPointer { q in scores.withUnsafeMutableBufferPointer { out in
            DispatchQueue.concurrentPerform(iterations: all.count) { part in
                let from = part * Meaning.block, a = all[part].start
                for i in 0 ..< min(Meaning.block, ids.count - from) {
                    var sum: Int32 = 0
                    let at = i * Meaning.size
                    for k in 0 ..< Meaning.size { sum &+= Int32(a[at &+ k]) &* q[k] }
                    out[from + i] = sum
                }
            }
        } }
        guard !scores.isEmpty else { return [] }
        // The likeness of the count-th nearest: found by counting, sorting all of them takes longer than the search.
        var bins = [Int](repeating: 0, count: 4097), top = 4096, seen = 0
        let bin = { (s: Int32) in Int(max(0, min(4096, s / 101))) } // 1024 * 400 is a likeness of 1
        for s in scores { bins[bin(s)] += 1 }
        while top > 0, seen + bins[top] < count { seen += bins[top]; top -= 1 }
        return scores.indices.filter { bin(scores[$0]) >= top }.sorted { scores[$0] > scores[$1] }.prefix(count).map { [ids[$0], Double(scores[$0]) / 1024 / Double(Meaning.scale)] }
    }

    private static let scale: Float = 400 // a number is seldom above 0.3, so this fills the 8 bits

    /// What each text means, as 768 numbers whose squares add up to 1. nil for a text the model failed on.
    private func vectors(for texts: [String], asking: Bool) -> [[Float]?] {
        let cut = texts.map { t in let p = pieces(t); return p.count > Meaning.length ? Array(p.prefix(Meaning.length - 1)) + [2] : p } // 64 are about 45 words. A longer text goes by its beginning.
        var rows: [(full: Int, texts: [Int])] = []
        for i in cut.indices.sorted(by: { cut[$0].count > cut[$1].count }) { // the short ones fill what the long ones leave
            if let r = rows.firstIndex(where: { $0.full + cut[i].count <= Meaning.length && $0.texts.count < Meaning.inRow }) { rows[r].full += cut[i].count; rows[r].texts.append(i) }
            else { rows.append((cut[i].count, [i])) }
        }
        var out = [[Float]?](repeating: nil, count: texts.count)
        for first in stride(from: 0, to: rows.count, by: Meaning.rows) { autoreleasepool {
            let r = Meaning.rows as NSNumber, l = Meaning.length as NSNumber, some = rows[first ..< min(first + Meaning.rows, rows.count)]
            guard let ids = try? MLMultiArray(shape: [r, l], dataType: .int32), let at = try? MLMultiArray(shape: [r, l], dataType: .int32),
                  let part = try? MLMultiArray(shape: [r, Meaning.inRow as NSNumber, l], dataType: .float32) else { return }
            // ids: the pieces, 1 where there is none. at: the place of each in its text. part: 1 where a piece belongs to that text of the row.
            ids.withUnsafeMutableBufferPointer(ofType: Int32.self) { ids, _ in at.withUnsafeMutableBufferPointer(ofType: Int32.self) { at, _ in part.withUnsafeMutableBufferPointer(ofType: Float.self) { part, _ in
                ids.update(repeating: 1); at.update(repeating: 0); part.update(repeating: 0)
                for (r, row) in some.enumerated() {
                    var x = 0
                    for (t, i) in row.texts.enumerated() { for (k, piece) in cut[i].enumerated() {
                        ids[r * Meaning.length + x] = piece; at[r * Meaning.length + x] = Int32(k); part[(r * Meaning.inRow + t) * Meaning.length + x] = 1
                        x += 1
                    } }
                }
            } } }
            guard let input = try? MLDictionaryFeatureProvider(dictionary: ["ids": ids, "at": at, "part": part]), let m = Meaning.model(asking: asking),
                  let found = m.turn.withLock({ try? m.model.prediction(from: input) })?.featureValue(for: "v")?.multiArrayValue else { return }
            let step = found.strides.map(\.intValue)
            found.withUnsafeBufferPointer(ofType: Float.self) { v in
                for (r, row) in some.enumerated() { for (t, i) in row.texts.enumerated() {
                    let from = r * step[0] + t * step[1]
                    if v[from].isFinite { out[i] = Array(v[from ..< from + Meaning.size]) }
                } }
            }
        } }
        return out
    }

    /// The words of a text in the pieces the model knows, as BERT cuts them: lower case, no accents, "raytracer" as ray ##tra ##cer.
    func pieces(_ text: String) -> [Int32] {
        var parts: [String] = [], word = ""
        func done() { if !word.isEmpty { parts.append(word); word = "" } }
        for c in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch c.properties.generalCategory {
            case .nonspacingMark: continue
            case .spaceSeparator, .lineSeparator, .paragraphSeparator, .control: done()
            case .format, .surrogate, .privateUse, .unassigned: continue
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: done(); parts.append(String(c))
            default:
                if c.isASCII && !(c.properties.isAlphabetic || ("0"..."9").contains(c)) || (0x4E00...0x9FFF).contains(c.value) || (0x3400...0x4DBF).contains(c.value) { done(); parts.append(String(c)) } else { word.unicodeScalars.append(c) }
            }
        }
        done()
        var out: [Int32] = [0] // start 0, end 2, padding 1, a word it does not know 104
        for part in parts {
            let chars = Array(part.unicodeScalars)
            var from = 0, found: [Int32] = []
            while from < chars.count, chars.count <= 100 {
                var to = chars.count, hit: Int32?
                while to > from {
                    var s = String.UnicodeScalarView(); s.append(contentsOf: chars[from..<to])
                    if let id = Meaning.words[(from > 0 ? "##" : "") + String(s)] { hit = id; break }
                    to -= 1
                }
                guard let hit else { found = []; break }
                found.append(hit); from = to
            }
            out += found.isEmpty ? [104] : found
        }
        return out + [2]
    }

    /// Counts only, for `iFind --stats`.
    func counts() -> String { lock.lock(); defer { lock.unlock() }; return "meaning of \(known.count) texts, \(left) to go" }
}
