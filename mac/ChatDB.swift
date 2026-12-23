import Foundation
import SQLite3
import LinkPresentation
import UniformTypeIdentifiers

enum ChatDBError: Error, CustomStringConvertible {
    case noAccess(String)
    case failed(String)
    var description: String {
        switch self {
        case .noAccess(let path): return "No access to \(path)."
        case .failed(let message): return message
        }
    }
}

struct ChatDB {
    /// From the list of users: the other ways ask a variable first.
    static let home = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
    #if IFIND_TESTS
    static let env = ProcessInfo.processInfo.environment
    static let messagesPath = madeUp("IFIND_CHAT_DB"), addressBookRoot = URL(fileURLWithPath: madeUp("IFIND_ADDRESSBOOK"))
    /// Where the made-up chats and contacts of a test lie. A test build does not know the real place: without a path it ends, also when the path leads to the real one,
    /// and when a variable still has the old name. Else one wrong word in a script, and a test reads somebody's texts.
    static func madeUp(_ name: String) -> String {
        let old = env.keys.filter { $0.hasPrefix("FIND_") }.sorted(), path = env[name].map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path } ?? ""
        let why = !old.isEmpty ? "\(old.joined(separator: ", ")) is an old name, it begins with IFIND_ now" : path.isEmpty ? "\(name) is not set" : ["Library/Messages", "Library/Application Support/AddressBook"].contains { path.hasPrefix(home.appendingPathComponent($0).path) } ? "\(name) leads to the real place" : nil
        if let why { FileHandle.standardError.write(Data("iFind Tests ends: \(why). A test build reads only made-up chats (fixtures/make_fixture.py).\n".utf8)); exit(64) }
        return env[name]!
    }
    #else
    static let env = Nothing() // nobody tells the released app where to read or to write
    struct Nothing { subscript(_: String) -> String? { nil } }
    static let messagesPath = home.appendingPathComponent("Library/Messages/chat.db").path, addressBookRoot = home.appendingPathComponent("Library/Application Support/AddressBook")
    #endif

    struct Stats {
        var rows = 0
        var kept = 0
        var withText = 0
        var fromAttributedBody = 0
        var chats = 0
        var named = 0
        var first: Date?
        var last: Date?
        var seconds = 0.0
    }

    static func open(_ path: String) throws -> OpaquePointer {
        var db: OpaquePointer?
        let uri = "file:\(path)?mode=ro&immutable=0"
        // temp_store: what SQLite sorts stays out of /var/tmp, where every program can look.
        if sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db,
           sqlite3_exec(db, "PRAGMA temp_store = MEMORY; SELECT count(*) FROM sqlite_master", nil, nil, nil) == SQLITE_OK { return db }
        let why = db.map { String(cString: sqlite3_errmsg($0)) } ?? ""
        sqlite3_close(db)
        let file = Darwin.open(path, O_RDONLY)
        guard file >= 0 else { throw ChatDBError.noAccess(path) }
        close(file)
        throw ChatDBError.failed(why) // macOS lets iFind read this file, so no permission helps: it is no whole database
    }

    static func digits(_ s: String) -> String {
        let d = s.filter(\.isNumber)
        return d.count > 10 ? String(d.suffix(10)) : d
    }

    struct Row {
        let statement: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func data(_ i: Int32) -> Data? { sqlite3_column_blob(statement, i).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, i))) } }
    }

    /// Runs a query and hands over each row. False: this database cannot run it, or it stopped on the way, so there may be more rows.
    @discardableResult static func each(_ db: OpaquePointer, _ sql: String, _ body: (Row) -> Void) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        while true {
            let step = sqlite3_step(statement)
            guard step == SQLITE_ROW else { return step == SQLITE_DONE }
            body(Row(statement: statement))
        }
    }

    /// The chat that Messages shows now, by the id that the page has for it, or "". Messages keeps it in its own settings, a moment after somebody opens a chat: "list-iMessage;-;+14165550101", and "pinned-" for a face at the top.
    /// Full Disk Access opens these settings too. With only the folder of macOS 27.3 macOS might ask one more question, so iFind does not try. Every program can write such a setting: what is no plain number, address or
    /// name of a chat ends here, and the most that a wrong one can do is to put another chat first.
    static func openChat() -> String {
        guard let db = try? open(messagesPath) else { return "" } // first the texts: before iFind may read them, macOS could ask at the very first start whether it may see the data of another app
        defer { sqlite3_close(db) }
        #if IFIND_TESTS
        let kept = env["IFIND_OPEN_CHAT"]
        #else
        let kept = ofMessages("CKLastSelectedItemIdentifier") as? String
        #endif
        let parts = (kept ?? "").split(separator: ";", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[2].count < 200, parts[2].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+@._-:".contains($0)) }) else { return "" }
        if parts[1] == "-" { return People.current().threadID(parts[2]) }
        var id = ""
        each(db, "SELECT ROWID FROM chat WHERE style = 43 AND chat_identifier = '\(parts[2])' ORDER BY ROWID DESC LIMIT 1") { id = String($0.int(0)) }
        return id
    }
    /// A setting of Messages, only read, and anew each time. As macOS hands it out, because that is the newest. When it gives none: straight from the file, which macOS 27 keeps in the closed folder of Messages.
    /// First it tries the texts: before iFind may read them, macOS could ask whether it may see the data of another app. A test never looks at the real ones.
    static func ofMessages(_ key: String, of app: String = "com.apple.MobileSMS") -> Any? {
        let file = "Preferences/\(app).plist"
        #if IFIND_TESTS
        let places = ["Library/\(file)"]
        #else
        guard !Access.byFolder, let db = try? open(messagesPath) else { return nil }
        sqlite3_close(db)
        if let now = CFPreferencesCopyAppValue(key as CFString, app as CFString) { return now }
        let places = ["Library/Containers/\(app)/Data/Library/\(file)", "Library/\(file)"]
        #endif
        return places.lazy.compactMap { NSDictionary(contentsOf: home.appendingPathComponent($0))?[key] }.first
    }

    /// Chat ROWID -> the phone numbers and emails in it (without mine).
    static func participants(_ db: OpaquePointer) -> [Int64: [String]] {
        var out: [Int64: [String]] = [:]
        each(db, "SELECT chj.chat_id, h.id FROM chat_handle_join chj JOIN handle h ON h.ROWID = chj.handle_id") { row in
            if let h = row.text(1) { out[row.int(0), default: []].append(h) }
        }
        return out
    }

    static func decodeAttributedBody(_ bytes: UnsafeRawBufferPointer) -> String? { attributedText(bytes).map { String(decoding: $0, as: UTF8.self) } }

    /// The text inside an attributed one: after the name of its class, "+" and its length. An empty one is empty, and nil is a form that we do not know.
    private static func attributedText(_ all: UnsafeRawBufferPointer) -> UnsafeRawBufferPointer? {
        guard all.count > 16, let base = all.baseAddress, let name = memmem(base, all.count, "NSString", 8) else { return nil }
        var p = base.distance(to: name) + 8
        guard let plus = all[p ..< min(p + 13, all.count)].firstIndex(of: 0x2B), plus + 1 < all.count else { return nil }
        p = plus + 1
        var length = Int(all[p]), more = 0
        if length == 0x81 { more = 2 } else if length == 0x82 { more = 4 }
        guard p + more < all.count else { return nil }
        if more > 0 { length = (1...more).reduce(0) { $0 | Int(all[p + $1]) << (8 * ($1 - 1)) } }
        p += 1 + more
        return p + length <= all.count ? UnsafeRawBufferPointer(rebasing: all[p ..< p + length]) : nil
    }

    static func appleDate(_ raw: Int64) -> Date {
        let seconds = raw.magnitude > 1_000_000_000_000 ? Double(raw) / 1_000_000_000 : Double(raw) // before 2001 it is below zero
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// JSON in plain ASCII, written as the rows come. To make a dictionary of each message first took three times as long, and with one emoji in it WebKit keeps every string of an answer twice as wide.
    struct JSONText {
        private(set) var bytes: [UInt8] = []
        mutating func add(_ s: StaticString) { s.withUTF8Buffer { bytes.append(contentsOf: $0) } }
        mutating func add(_ s: [UInt8]) { bytes.append(contentsOf: s) }
        mutating func add(_ n: Int64) { bytes.append(contentsOf: String(n).utf8) }
        mutating func quote(_ s: String) { var s = s; s.withUTF8 { quote(UnsafeRawBufferPointer($0)) } }
        mutating func quote(_ s: UnsafeRawBufferPointer) {
            bytes.append(0x22)
            if s.allSatisfy({ $0 >= 0x20 && $0 < 0x7F && $0 != 0x22 && $0 != 0x5C }) { bytes.append(contentsOf: s) } else {
                for unit in String(decoding: s, as: UTF8.self).utf16 {
                    if unit == 0x22 || unit == 0x5C { bytes.append(0x5C) }
                    if unit >= 0x20, unit < 0x7F { bytes.append(UInt8(unit)) } else { add("\\u"); for shift in [12, 8, 4, 0] { bytes.append(JSONText.hex[Int(unit >> shift & 15)]) } }
                }
            }
            bytes.append(0x22)
        }
        private static let hex = Array("0123456789abcdef".utf8)
    }

    struct Batch {
        var rows = JSONText() // one after the other, with commas between them
        var maxRowID: Int64 = 0
        var total: Int64 = 0
        var stats = Stats()
        var people: People
        var groupEvent = false // someone joined or left a group, or its name or photo changed
        var whole = false      // of the newest: there are no others
        var seen: [Int64: Int64] = [:] // rows that belong to a chat, of every kind, for each `month`
        var broken = false     // the database stopped on the way
        var dark = 0           // texts whose body has a form that we do not know
        var named: [String: Bool] = [:] // the chats, and whether each has a name
    }

    /// Reads messages with ROWID > after, at most `limit`, or only the `newest`. Lowest ROWID first. Rows are in the shape engine.js indexes.
    /// The newest go by their date: on a new Mac the old ones come from iCloud last, and have the highest ROWIDs.
    /// Messages may write at the same moment, so a reading that stops on the way is done once more. When it stops again, the page gets what came until then, and its count finds that some are missing.
    static func read(after: Int64, limit: Int = 1_000_000, newest: Bool = false) throws -> Batch {
        let first = try readOnce(after: after, limit: limit, newest: newest)
        if !first.broken { return first }
        usleep(300_000)
        return try readOnce(after: after, limit: limit, newest: newest)
    }
    #if IFIND_TESTS
    nonisolated(unsafe) static var breaks = Int(env["IFIND_READ_ERROR"] ?? "") ?? 0 // so often the database stops in the middle of the first texts
    nonisolated(unsafe) static var stopped = 0 // and so often it did
    #endif
    static let month: Int64 = 2_592_000_000_000_000 // 30 days, as Messages counts the time

    private static func readOnce(after: Int64, limit: Int, newest: Bool) throws -> Batch {
        let started = Date()
        let db = try open(messagesPath)
        defer { sqlite3_close(db) }
        let people = People.current()
        var batch = Batch(people: people)
        var statement: OpaquePointer?
        func text(_ i: Int32) -> String? {
            guard let c = sqlite3_column_text(statement, i) else { return nil }
            return String(cString: c)
        }

        // When it does not say where the last row is, that is no end: the page goes on until nothing more comes.
        if !each(db, "SELECT max(ROWID) FROM message", { batch.total = $0.int(0) }) { (batch.total, batch.broken) = (1 << 52, true) }

        sqlite3_exec(db, "BEGIN", nil, nil, nil) // or a text could come in between without its photo
        let participants = participants(db), some = newest ? "SELECT message_id FROM chat_message_join WHERE ?1 = ?1 ORDER BY message_date DESC LIMIT ?2" : "SELECT ROWID FROM message WHERE ROWID > ?1 ORDER BY ROWID LIMIT ?2"
        if newest { each(db, "SELECT count(*) FROM (SELECT 1 FROM chat_message_join LIMIT \(limit + 1))") { batch.whole = $0.int(0) <= limit } }
        let (files, cards, allFiles) = attachments(db, of: some, after: after, limit: limit)
        if !allFiles { batch.broken = true }

        let sql = """
        SELECT m.ROWID, m.guid, m.text, m.attributedBody, m.date, m.is_from_me, h.id, c.ROWID, c.display_name,
               c.chat_identifier, m.cache_has_attachments, c.style, m.associated_message_type, m.item_type, m.service, m.subject
        FROM message m
        JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
        JOIN chat c ON c.ROWID = cmj.chat_id
        LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE m.ROWID IN (\(some))
        ORDER BY m.ROWID
        """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ChatDBError.failed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, after)
        sqlite3_bind_int64(statement, 2, Int64(limit))
        batch.maxRowID = after
        // A full portion ends at its last row, also when no text in it belongs to a chat: Messages keeps thousands of such rows, one after the other, and who stops there never sees a newer text.
        // The rows of the last portion, which is not full, are read again the next time: a text that just came in may get its chat a moment later.
        if !newest, !each(db, "SELECT count(*), max(ROWID) FROM (SELECT ROWID FROM message WHERE ROWID > \(after) ORDER BY ROWID LIMIT \(limit))", { if $0.int(0) == limit { batch.maxRowID = $0.int(1) } }) { batch.broken = true }
        // The part of a row that is the same for each text of a chat, and for each of a person in it.
        var chats: [Int64: (identifier: String, json: [UInt8], them: [UInt8])] = [:], senders: [String: [UInt8]] = [:]
        func part(_ write: (inout JSONText) -> Void) -> [UInt8] { var j = JSONText(); write(&j); return j.bytes }
        let me = part { $0.add(",\"sender\":\"Me\",\"fromMe\":true") }
        var stats = Stats()
        var step = SQLITE_ROW
        func next() -> Bool {
            step = sqlite3_step(statement)
            #if IFIND_TESTS
            if breaks > 0, !newest, step == SQLITE_ROW, sqlite3_column_int64(statement, 0) == 5500 { breaks -= 1; stopped += 1; step = SQLITE_IOERR }
            #endif
            return step == SQLITE_ROW
        }
        while next() {
            let rowID = sqlite3_column_int64(statement, 0)
            batch.maxRowID = max(batch.maxRowID, rowID); batch.seen[sqlite3_column_int64(statement, 4) / month, default: 0] += 1
            // Reactions, edits-as-rows and group events are not searchable messages.
            if sqlite3_column_int(statement, 13) != 0 { batch.groupEvent = true }
            if sqlite3_column_int(statement, 12) != 0 || sqlite3_column_int(statement, 13) != 0 { continue }
            stats.rows += 1
            var body = sqlite3_column_text(statement, 2).map { UnsafeRawBufferPointer(start: $0, count: strlen($0)) }
            if body?.isEmpty != false, let blob = sqlite3_column_blob(statement, 3) {
                body = attributedText(UnsafeRawBufferPointer(start: blob, count: Int(sqlite3_column_bytes(statement, 3))))
                if body != nil { stats.fromAttributedBody += 1 }
            }
            // Most texts can go as they are. Only one with a sign from another script at an end, or with the sign that stands where a photo is, has to be cleaned.
            var cleaned: String?
            if let b = body, let head = b.first, let tail = b.last, !(0x21...0x7E ~= head && 0x21...0x7E ~= tail) || b.contains(0xEF) {
                cleaned = String(decoding: b, as: UTF8.self).replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // The subject line of an old MMS. Messages shows it above the text, and finds the text by it too.
            if let subject = text(15)?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty {
                let rest = cleaned ?? body.map { String(decoding: $0, as: UTF8.self) } ?? ""
                cleaned = rest.isEmpty ? subject : subject + "\n" + rest
            }
            let empty = cleaned?.isEmpty ?? (body?.isEmpty != false)
            if body == nil, sqlite3_column_bytes(statement, 3) > 0 { batch.dark += 1 }
            if empty && sqlite3_column_int(statement, 10) == 0 { continue }
            if !empty { stats.withText += 1 }
            let date = appleDate(sqlite3_column_int64(statement, 4)), fromMe = sqlite3_column_int(statement, 5) == 1, chatRow = sqlite3_column_int64(statement, 7), isGroup = sqlite3_column_int(statement, 11) == 43
            (stats.first, stats.last) = (min(stats.first ?? date, date), max(stats.last ?? date, date))
            if chats[chatRow] == nil {
                let handle = text(6) ?? "", identifier = text(9) ?? handle, display = text(8) ?? ""
                let name = !display.isEmpty ? display : isGroup ? people.title(participants[chatRow] ?? []) : people.name(identifier), thread = isGroup ? String(chatRow) : people.threadID(identifier)
                batch.named[thread] = name != identifier
                chats[chatRow] = (identifier, part {
                    $0.add(",\"chatId\":"); $0.quote(thread); $0.add(",\"chat\":"); $0.quote(name)
                    $0.add(isGroup ? ",\"group\":true" : ",\"group\":false")
                    if !identifier.isEmpty { $0.add(",\"handle\":"); $0.quote(identifier) }
                }, part { $0.add(",\"sender\":"); $0.quote(name); $0.add(",\"fromMe\":false") })
            }
            let chat = chats[chatRow]!
            var sender = fromMe ? me : chat.them
            if isGroup, !fromMe { // from: whose text it is. A name can belong to two people
                let handle = text(6) ?? "", who = handle.isEmpty ? chat.identifier : handle
                sender = senders[who] ?? part {
                    $0.add(",\"sender\":"); $0.quote(people.name(who)); $0.add(",\"fromMe\":false,\"from\":"); $0.quote(people.threadID(who))
                }
                senders[who] = sender
            }
            if stats.kept > 0 { batch.rows.add(",") }
            stats.kept += 1
            batch.rows.add("{\"rowid\":"); batch.rows.add(rowID)
            batch.rows.add(",\"guid\":")
            if let guid = sqlite3_column_text(statement, 1) { batch.rows.quote(UnsafeRawBufferPointer(start: guid, count: strlen(guid))) } else { batch.rows.quote(UUID().uuidString) }
            batch.rows.add(chat.json); batch.rows.add(sender)
            batch.rows.add(",\"t\":"); batch.rows.add(Int64((date.timeIntervalSince1970 * 1000).rounded()))
            batch.rows.add(",\"text\":")
            if let cleaned { batch.rows.quote(cleaned) } else { batch.rows.quote(body ?? UnsafeRawBufferPointer(start: nil, count: 0)) }
            batch.rows.add(",\"attachments\":"); batch.rows.add(Int64(files[rowID]?.count ?? 0))
            if fromMe, let service = text(14), service == "RCS" || service.hasSuffix("SMS") { batch.rows.add(",\"green\":true") } // Messages paints it green, here and in its search
            if let card = cards[rowID] { batch.rows.add(",\"card\":"); batch.rows.add(card.id) }
            if let list = files[rowID] {
                for (i, f) in list.enumerated() {
                    batch.rows.add(i == 0 ? ",\"files\":[" : ","); batch.rows.add("{\"id\":"); batch.rows.add(f.id); batch.rows.add(",\"key\":"); batch.rows.quote(f.key)
                    batch.rows.add(",\"mime\":"); batch.rows.quote(f.mime); batch.rows.add(",\"name\":"); batch.rows.quote(f.name); batch.rows.add(",\"bytes\":"); batch.rows.add(f.bytes); batch.rows.add("}")
                }
                batch.rows.add("]")
            }
            batch.rows.add("}")
        }
        stats.seconds = Date().timeIntervalSince(started)
        batch.stats = stats
        if step != SQLITE_DONE { batch.broken = true }
        return batch
    }

    /// What was edited or unsent of the newest 3,000 rows, with the text that it has now: a running page read these rows before that. Empty: it was unsent, and a Mac without this column has none.
    static func changed() -> [[String]] {
        guard let db = try? open(messagesPath) else { return [] }
        defer { sqlite3_close(db) }
        var out: [[String]] = []
        each(db, "SELECT guid, text, attributedBody, subject FROM message WHERE ROWID > (SELECT max(ROWID) FROM message) - 3000 AND date_edited > 0") { row in
            var text = row.text(1) ?? ""
            if text.isEmpty { text = row.data(2)?.withUnsafeBytes(decodeAttributedBody) ?? "" }
            let parts = [row.text(3) ?? "", text.replacingOccurrences(of: "\u{FFFC}", with: "")].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            out.append([row.text(0) ?? "", parts.filter { !$0.isEmpty }.joined(separator: "\n")])
        }
        return out
    }

    /// Every row that belongs to a chat, counted without portions: so many the page must have seen (`misses` in mac.js).
    /// For each `month`, so that a hole in the middle cannot hide behind texts that were deleted. nil: the count itself stopped on the way.
    static func rows(to last: Int64) -> [String: Int64]? {
        guard let db = try? open(messagesPath) else { return nil }
        defer { sqlite3_close(db) }
        var rows: [String: Int64] = [:]
        let all = each(db, "SELECT m.date / \(month), count(*) FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id JOIN chat c ON c.ROWID = cmj.chat_id WHERE cmj.message_id <= \(last) GROUP BY 1") { rows[String($0.int(0))] = $0.int(1) }
        return all ? rows : nil
    }

    private typealias Sent = [Int64: [(id: Int64, key: String, mime: String, name: String, bytes: Int64)]]
    /// The files of some messages, and the pictures of their links. The last one: did the database get to the end? No count finds a photo that is missing.
    private static func attachments(_ db: OpaquePointer, of some: String, after: Int64, limit: Int) -> (Sent, [Int64: (id: Int64, bytes: Int64)], Bool) {
        var files: Sent = [:], cards: [Int64: (id: Int64, bytes: Int64)] = [:], statement: OpaquePointer?
        let sql = """
        SELECT maj.message_id, a.ROWID, a.mime_type, a.transfer_name, a.filename, a.total_bytes, a.guid, a.is_sticker
        FROM message_attachment_join maj JOIN attachment a ON a.ROWID = maj.attachment_id WHERE maj.message_id IN (\(some))
        """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return (files, cards, false) }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, after)
        sqlite3_bind_int64(statement, 2, Int64(limit))
        let row = Row(statement: statement)
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            let name = row.text(3) ?? (row.text(4).map { ($0 as NSString).lastPathComponent } ?? "file"), message = row.int(0), bytes = row.int(5)
            // Messages keeps the picture of a link as an attachment too: nobody sent that. The largest is the picture, the others icons.
            if name.hasSuffix(".pluginPayloadAttachment") || row.text(4)?.hasSuffix(".pluginPayloadAttachment") == true {
                if bytes > cards[message]?.bytes ?? 0 { cards[message] = (row.int(1), bytes) }
                continue
            }
            if row.int(7) == 1 { continue }
            var mime = row.text(2) ?? ""
            if mime.isEmpty, let ext = UTType(filenameExtension: (name as NSString).pathExtension) { mime = ext.preferredMIMEType ?? "" }
            files[message, default: []].append((row.int(1), row.text(6) ?? "", mime, name, bytes))
        }
        return (files, cards, step == SQLITE_DONE)
    }

    /// Changes when a message or a contact may have. A poll that finds the same stamp reads nothing else.
    static var stamp: String { People.stamp([URL(fileURLWithPath: messagesPath), People.sharedFile]) + People.cardsStamp }

    #if IFIND_TESTS
    static func export() throws -> (Data, Stats) {
        var rows = Data("[".utf8), after: Int64 = 0, stats = Stats(), named: [String: Bool] = [:]
        let started = Date()
        while true {
            let b = try read(after: after, limit: 100_000)
            if rows.count > 1, !b.rows.bytes.isEmpty { rows.append(0x2C) }
            rows += b.rows.bytes
            stats.rows += b.stats.rows; stats.kept += b.stats.kept; stats.withText += b.stats.withText
            stats.fromAttributedBody += b.stats.fromAttributedBody
            if let f = b.stats.first { stats.first = min(stats.first ?? f, f) }
            if let l = b.stats.last { stats.last = max(stats.last ?? l, l) }
            named.merge(b.named) { a, _ in a } // a chat can span pages
            if b.maxRowID <= after || b.maxRowID >= b.total { break }
            after = b.maxRowID
        }
        stats.chats = named.count
        stats.named = named.values.filter { $0 }.count
        stats.seconds = Date().timeIntervalSince(started)
        return (rows + Data("]".utf8), stats)
    }
    #endif

    /// Path of one attachment, looked up by its ROWID so the page can never name an arbitrary file.
    static func attachmentPath(_ id: Int64) -> String? {
        guard let db = try? open(messagesPath) else { return nil }
        defer { sqlite3_close(db) }
        return attachmentPath(db, "ROWID = ?1") { sqlite3_bind_int64($0, 1, id) }
    }

    static func attachmentPath(guid: String, _ db: OpaquePointer) -> String? {
        attachmentPath(db, "guid = ?1") { sqlite3_bind_text($0, 1, guid, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
    }

    private static func attachmentPath(_ db: OpaquePointer, _ match: String, _ bind: (OpaquePointer?) -> Int32) -> String? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT filename FROM attachment WHERE \(match)", -1, &statement, nil) == SQLITE_OK,
              bind(statement) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Row(statement: statement).text(0).map { ($0 as NSString).expandingTildeInPath }
    }
}

/// What Messages knows about a link: its title, site and description.
enum LinkPreview {
    /// Messages wraps the link's metadata in a class of its own.
    @objc(iFindRichLink) final class RichLink: NSObject, NSSecureCoding {
        static let supportsSecureCoding = true
        let metadata: LPLinkMetadata?
        init?(coder: NSCoder) { metadata = coder.decodeObject(of: LPLinkMetadata.self, forKey: "richLinkMetadata") }
        func encode(with coder: NSCoder) {}
    }

    static func inside(_ payload: Data) -> Insides.Found {
        guard let meta = metadata(payload) else { return .init() }
        func value(_ name: String) -> String { meta.responds(to: Selector((name))) ? meta.value(forKey: name) as? String ?? "" : "" } // private, so asked first
        let url = meta.originalURL ?? meta.url, host = url?.host()?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? ""
        let line = summary(meta) ?? "" // "Song: ... by ...", for a link with no page title
        return .init(title: meta.title ?? (line.hasPrefix("Website") ? "" : line), site: value("siteName").isEmpty ? host : value("siteName"),
                     body: [value("summary"), line.hasPrefix("Website") ? "" : line].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private static func metadata(_ payload: Data) -> LPLinkMetadata? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: payload) else { return nil }
        coder.setClass(RichLink.self, forClassName: "RichLink")
        // Pictures and films are kept as attachments; what stands in their place here only has to decode.
        for (name, real) in [("RichLinkImageAttachmentSubstitute", "LPImage"), ("RichLinkVideoAttachmentSubstitute", "LPVideo"), ("RichLinkAudioAttachmentSubstitute", "LPAudio"),
                             ("RichLinkARAssetAttachmentSubstitute", "LPARAsset")] {
            if let known = NSClassFromString(real) { coder.setClass(known, forClassName: name) }
        }
        coder.decodingFailurePolicy = .setErrorAndReturn
        return coder.decodeObject(of: RichLink.self, forKey: NSKeyedArchiveRootObjectKey)?.metadata
    }

    /// The system's own sentence for it: "Song: ...", "Location: ...". Private; without it a link has only its title.
    private static func summary(_ meta: LPLinkMetadata) -> String? {
        if let maker = (NSClassFromString("LPLinkMetadataPreviewTransformer") as? NSObject.Type)?.init(),
           maker.responds(to: Selector(("setMetadata:"))), maker.responds(to: Selector(("previewSummary"))) {
            maker.setValue(meta, forKey: "metadata")
            if let line = maker.value(forKey: "previewSummary") as? String, !line.isEmpty { return line }
        }
        return nil
    }
}
