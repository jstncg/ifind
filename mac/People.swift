import Contacts
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers

/// Who a phone number or an email belongs to, and their photo. Read straight from the files Contacts and Messages keep
/// on this Mac: Full Disk Access covers them, so there is no separate Contacts permission. Only when somebody gave iFind the folder of Messages alone
/// (macOS 27.3), macOS hands the cards over, after a yes of its own (Access.swift).
struct People {
    final class Person {
        let id: String
        var name: String
        var first: String              // as Messages shortens it in a group: usually the given name; a company stays whole
        let initials: String           // "" when there is no letter to show
        var aliases: [String] = []     // the other name, phones, emails (for search)
        var handles = Set<String>(), sources = Set<String>(), links = Set<String>()
        var photo: (() -> Data?)?
        init(id: String, name: String, first: String, initials: String) { (self.id, self.name, self.first, self.initials) = (id, name, first, initials) }
    }

    var all: [Person] = []
    /// Changes when a name or a number in Contacts does. The page then loads its texts again under the new names.
    private(set) var namesStamp = ""
    private var exact: [String: Person] = [:]    // full digits, or an email
    private var national: [String: Person] = [:] // saved with no country code: digits after the leading 0
    private var loose: [String: Person] = [:]    // last 10 digits, when nothing better matches

    // MARK: Lookup

    subscript(handle: String) -> Person? {
        if handle.contains("@") { return exact[handle.lowercased()] }
        let number = People.number(handle)
        guard !number.digits.isEmpty else { return nil }
        if let p = exact[number.digits] { return p }
        let local = number.full ? String(number.digits.dropFirst(People.countryCodeLength(number.digits))) : number.digits
        if let p = national[String(local.drop { $0 == "0" })] { return p }
        return number.digits.count >= 10 ? loose[String(number.digits.suffix(10))] : nil
    }

    func name(_ handle: String) -> String { self[handle]?.name ?? People.formatted(handle) }
    func first(_ handle: String) -> String { self[handle]?.first ?? People.formatted(handle) }

    /// The title of a group with no name, as Messages writes it: "Mom, Priya & Dev".
    func title(_ handles: [String]) -> String {
        var seen = Set<String>() // someone in the group by phone and by email is one person
        let names = handles.filter { seen.insert(threadID($0)).inserted }.map(first)
        return names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
    }

    private typealias Format = @convention(c) (NSString, UnsafeMutablePointer<Int>) -> Unmanaged<NSString>?
    private static let format: Format? = dlopen("/System/Library/PrivateFrameworks/IMFoundation.framework/IMFoundation", RTLD_NOW)
        .flatMap { dlsym($0, "IMFormattedDisplayStringForID") }.map { unsafeBitCast($0, to: Format.self) }
    private static let formatLock = NSLock()
    private static var written: [String: String] = [:]

    /// A number as Messages writes it: +14165550199 -> +1 (416) 555-0199. Private API; without it the number stays as it is.
    static func formatted(_ handle: String) -> String {
        guard let format, !handle.contains("@"), !handle.contains(":") else { return handle }
        formatLock.lock(); defer { formatLock.unlock() }
        if let known = written[handle] { return known }
        var kind = 0
        let text = format(handle as NSString, &kind)?.takeUnretainedValue() as String? ?? handle
        written[handle] = text
        return text
    }

    /// One thread per person: their SMS and iMessage chats (and phone + email) merge when Contacts knows them.
    func threadID(_ handle: String) -> String {
        if let p = self[handle] { return p.id }
        let key = handle.contains("@") ? handle.lowercased() : ChatDB.digits(handle)
        return "h:" + (key.isEmpty ? handle : key)
    }

    /// Digits of a number as someone typed it, without "ext 22" or ",,123". full: it starts with its country code.
    static func number(_ s: String) -> (digits: String, full: Bool) {
        let dialed = s.replacingOccurrences(of: "(0)", with: "").prefix { !$0.isLetter && !",;#".contains($0) }
        let digits = String(dialed.compactMap(\.wholeNumberValue).map(String.init).joined())
        if dialed.first(where: { $0.isNumber || $0 == "+" }) == "+" { return (digits, true) }
        if digits.hasPrefix("00") { return (String(digits.dropFirst(2)), true) }
        if digits.hasPrefix("011"), digits.count >= 13 { return (String(digits.dropFirst(3)), true) }
        return (digits, digits.count == 11 && digits.hasPrefix("1"))
    }

    static let twoDigitCodes = Set([20, 27, 30, 31, 32, 33, 34, 36, 39, 40, 41, 43, 44, 45, 46, 47, 48, 49, 51, 52, 53, 54, 55, 56, 57, 58,
                                    60, 61, 62, 63, 64, 65, 66, 81, 82, 84, 86, 90, 91, 92, 93, 94, 95, 98].map(String.init))
    static func countryCodeLength(_ digits: String) -> Int {
        digits.hasPrefix("1") || digits.hasPrefix("7") ? 1 : twoDigitCodes.contains(String(digits.prefix(2))) ? 2 : 3
    }

    // MARK: Loading

    private static let lock = NSLock()
    private static var cached: (stamp: String, people: People)?

    static var files: [URL] { ([ChatDB.addressBookRoot] + accounts).map { $0.appendingPathComponent("AddressBook-v22.abcddb") }.filter { FileManager.default.fileExists(atPath: $0.path) } }
    static let sources = ChatDB.addressBookRoot.appendingPathComponent("Sources")
    /// A folder for each account.
    static var accounts: [URL] { ((try? FileManager.default.contentsOfDirectory(atPath: sources.path)) ?? []).sorted().map(sources.appendingPathComponent) }

    /// Changes when any of these databases does, so a poll reads Contacts again only then.
    static func stamp(_ files: [URL]) -> String {
        files.flatMap { [$0.path, $0.path + "-wal"] }.map { path in
            let a = try? FileManager.default.attributesOfItem(atPath: path)
            return "\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0):\(a?[.size] ?? 0)"
        }.joined(separator: ",")
    }

    /// Changes when somebody in Contacts does, whoever hands the cards over.
    static var cardsStamp: String { stamp(files) + Access.cardsStamp }

    /// Contacts > Settings > General: Prefer nicknames, Short name format. Messages follows both.
    static let nameSettings = ["NSPersonNameDefaultShouldPreferNicknamesPreference", "NSPersonNameDefaultShortNameFormat"]

    static func current() -> People {
        lock.lock(); defer { lock.unlock() }
        let files = files, now = cardsStamp + nameSettings.map { "\(UserDefaults.standard.object(forKey: $0) ?? "-")" }.joined()
        if let cached, cached.stamp == now { return cached.people }
        let people = People(files, Access.cards())
        cached = (now, people)
        return people
    }

    private init(_ files: [URL], _ contacts: [CNContact]) {
        struct Card { let key, name, first, initials: String, others: [String], link: String?; var handles: [String] = [], photo: (() -> Data?)? }
        var byName: [String: [Person]] = [:]
        let formatter = PersonNameComponentsFormatter(), short = PersonNameComponentsFormatter(), letters = PersonNameComponentsFormatter()
        formatter.style = .long // family name first where the script wants it
        letters.style = .abbreviated
        short.style = .short // follows both settings by itself
        let preferNick = UserDefaults.standard.object(forKey: People.nameSettings[0]) as? Bool ?? true
        /// A card under the name that Messages would show. Nil when it has none.
        func card(_ given: PersonNameComponents, nick: String?, organization: String?, isCompany: Bool, link: String?, photo: (() -> Data?)?) -> Card? {
            var c = given
            let full = c.givenName ?? c.familyName != nil ? formatter.string(from: c).trimmingCharacters(in: .whitespaces) : ""
            let company = isCompany ? organization : nil // the card is marked "Company"
            guard let name = company ?? (preferNick ? nick : nil) ?? (full.isEmpty ? nick ?? organization : full) else { return nil }
            c.nickname = nick
            let brief = company ?? short.string(from: c), initials = letters.string(from: c)
            return Card(key: full.isEmpty ? name : full, name: name, first: brief.isEmpty ? name : brief,
                        initials: company != nil || full.isEmpty && nick == nil ? People.company : initials.allSatisfy(\.isLetter) ? initials : "",
                        others: [nick, full.isEmpty ? nil : full].compactMap { $0 }, link: link, photo: photo)
        }
        /// The people on the cards of one account.
        func take(_ cards: [Card], from source: String) {
            for card in cards where !card.handles.isEmpty {
                let keys = Set(card.handles.map { $0.contains("@") ? $0.lowercased() : People.number($0).digits })
                // The same name in another account is the same person. Two cards in one account are two people, unless
                // Contacts linked them or they share a number.
                let same = byName[card.key] ?? []
                let person = same.first { !$0.handles.isDisjoint(with: keys) || card.link.map($0.links.contains) == true }
                    ?? same.first { !$0.sources.contains(source) }
                    ?? {
                        let p = Person(id: "p:" + card.key + (same.isEmpty ? "" : "#\(same.count + 1)"), name: card.name, first: card.first, initials: card.initials)
                        byName[card.key, default: []].append(p)
                        all.append(p)
                        return p
                    }()
                if card.name != card.key, person.name == card.key { (person.name, person.first) = (card.name, card.first) } // the nickname is on this card
                person.handles.formUnion(keys)
                person.sources.insert(source)
                if let link = card.link { person.links.insert(link) }
                if person.photo == nil { person.photo = card.photo }
                for alias in card.others + card.handles where !person.aliases.contains(alias) { person.aliases.append(alias) }
                for handle in card.handles { add(handle, person) }
            }
        }
        for file in files {
            guard let db = try? ChatDB.open(file.path) else { continue }
            defer { sqlite3_close(db) }
            var cards: [Int64: Card] = [:], order: [Int64] = []
            ChatDB.each(db, """
            SELECT Z_PK, ZTITLE, ZFIRSTNAME, ZMIDDLENAME, ZLASTNAME, ZSUFFIX, ZNICKNAME, ZORGANIZATION, ZLINKID, ZDISPLAYFLAGS & 1,
                   ZTHUMBNAILIMAGEDATA IS NOT NULL OR ZIMAGEDATA IS NOT NULL FROM ZABCDRECORD ORDER BY Z_PK
            """) { row in
                func text(_ i: Int32) -> String? {
                    guard let s = row.text(i)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
                    return s
                }
                var c = PersonNameComponents()
                (c.namePrefix, c.givenName, c.middleName, c.familyName, c.nameSuffix) = (text(1), text(2), text(3), text(4), text(5))
                let id = row.int(0)
                guard let one = card(c, nick: text(6), organization: text(7), isCompany: row.int(9) == 1, link: text(8), photo: row.int(10) != 0 ? { People.cardPhoto(file, id) } : nil) else { return }
                cards[id] = one
                order.append(id)
            }
            for sql in ["SELECT ZOWNER, ZFULLNUMBER FROM ZABCDPHONENUMBER", "SELECT ZOWNER, ZADDRESS FROM ZABCDEMAILADDRESS"] {
                ChatDB.each(db, sql) { row in if let h = row.text(1) { cards[row.int(0)]?.handles.append(h.trimmingCharacters(in: .whitespaces)) } }
            }
            take(order.compactMap { cards[$0] }, from: file.path)
        }
        take(contacts.compactMap { one in
            func text(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
            var c = PersonNameComponents()
            (c.namePrefix, c.givenName, c.middleName, c.familyName, c.nameSuffix) = (text(one.namePrefix), text(one.givenName), text(one.middleName), text(one.familyName), text(one.nameSuffix))
            var found = card(c, nick: text(one.nickname), organization: text(one.organizationName), isCompany: one.contactType == .organization, link: nil, photo: { Access.photo(one) })
            found?.handles = one.phoneNumbers.map(\.value.stringValue) + one.emailAddresses.map { $0.value as String }
            return found
        }, from: "Contacts")
        for p in all { p.aliases.removeAll { $0 == p.name } }
        var hash = Hasher()
        for p in all { hash.combine(p.name); hash.combine(p.first); hash.combine(p.aliases) }
        namesStamp = String(hash.finalize())
    }

    private mutating func add(_ handle: String, _ person: Person) {
        func claim(_ map: inout [String: Person], _ key: String) { if map[key] == nil { map[key] = person } }
        if handle.contains("@") { return claim(&exact, handle.lowercased()) }
        let number = People.number(handle)
        guard !number.digits.isEmpty else { return }
        claim(&exact, number.digits)
        let local = String(number.digits.drop { $0 == "0" })
        if !number.full, local.count >= 6 { claim(&national, local) }
        if number.digits.count >= 10 { claim(&loose, String(number.digits.suffix(10))) }
    }

    // MARK: Photos

    /// The photo on a contact card: the cropped one, else the full one.
    static func cardPhoto(_ file: URL, _ id: Int64) -> Data? {
        guard let db = try? ChatDB.open(file.path) else { return nil }
        defer { sqlite3_close(db) }
        var out: Data?
        ChatDB.each(db, "SELECT ZTHUMBNAILIMAGEDATA, ZIMAGEDATA FROM ZABCDRECORD WHERE Z_PK = \(id)") { row in
            for column in [Int32(0), 1] where out == nil {
                guard let blob = row.data(column), let kind = blob.first else { continue }
                if kind == 1 { out = blob.dropFirst() } // the image follows
                if kind == 2, let name = UUID(uuidString: String(decoding: blob.dropFirst().prefix(36), as: UTF8.self)) { // the image is in a file
                    out = try? Data(contentsOf: file.deletingLastPathComponent()
                        .appendingPathComponent(".AddressBook-v22_SUPPORT/_EXTERNAL_DATA/\(name.uuidString)"))
                }
            }
        }
        return out
    }

    static var sharedFolder: URL { URL(fileURLWithPath: ChatDB.messagesPath).deletingLastPathComponent().appendingPathComponent("NickNameCache") }
    static var sharedFile: URL { sharedFolder.appendingPathComponent("handledNicknamesKeyStore.db") }

    /// The photos people share in Messages (Share Name and Photo): phone number or email -> image file.
    static func sharedPhotos() -> [String: URL] {
        var out: [String: URL] = [:]
        guard let db = try? ChatDB.open(sharedFile.path) else { return out }
        defer { sqlite3_close(db) }
        ChatDB.each(db, "SELECT key, value FROM kvtable") { row in
            guard let key = row.text(0), let data = row.data(1),
                  let card = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSData.self, NSDate.self], from: data) as? [String: Any],
                  let image = card["ai"] as? [String: Any], (image["contentIsSensitive"] as? Bool) != true,
                  let path = image["imageFilePath"] as? String else { return }
            out[key.contains("@") ? key.lowercased() : number(key).digits] = URL(fileURLWithPath: path)
        }
        return out
    }

    /// Changes when a contact or shared photo may have.
    static var photoStamp: String { stamp([sharedFile]) + cardsStamp }

    static let company = "🏢"

    /// What to draw for each chat: {images: [data URL], chats: {thread id: [slot, ...]}}. A slot is an index in images, or
    /// initials ("" for someone not in Contacts, `company` for a company). A group has its own photo, else up to four members.
    static func faces() throws -> [String: Any] {
        let db = try ChatDB.open(ChatDB.messagesPath)
        defer { sqlite3_close(db) }
        let people = current(), shared = sharedPhotos(), members = ChatDB.participants(db)
        var images: [String] = [], chats: [String: [Any]] = [:], inside: [String: [String]] = [:] // inside: who is in a group
        var known: [String: Int?] = [:]
        func add(_ data: Data?) -> Int? {
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil), let jpeg = small(source, side: 128).flatMap({ jpeg($0) }) else { return nil }
            images.append("data:image/jpeg;base64," + jpeg.base64EncodedString())
            return images.count - 1
        }
        func face(_ handle: String) -> Int? {
            let id = people.threadID(handle)
            if let hit = known[id] { return hit }
            let person = people[handle]
            let keys = [handle.contains("@") ? handle.lowercased() : number(handle).digits] + (person?.handles.sorted() ?? [])
            let index = add(person?.photo?()) ?? keys.lazy.compactMap { shared[$0] }.first.flatMap { add(try? Data(contentsOf: $0)) }
            known[id] = .some(index)
            return index
        }
        ChatDB.each(db, "SELECT ROWID, style, chat_identifier, properties FROM chat") { row in
            let id = row.int(0)
            func slot(_ handle: String) -> Any { face(handle) ?? people[handle]?.initials ?? (handle.hasPrefix("urn:biz") ? company : "") as Any }
            guard row.int(1) == 43 else {
                if let handle = row.text(2) { chats[people.threadID(handle)] = [slot(handle)] }
                return
            }
            var seen = Set<String>() // by phone and by email is one person
            inside[String(id)] = (members[id] ?? []).filter { seen.insert(people.threadID($0)).inserted }.map { people.name($0) }
            for h in members[id] ?? [] where chats[people.threadID(h)] == nil { chats[people.threadID(h)] = [slot(h)] } // also who has no chat of their own
            if let data = row.data(3), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let guid = plist["groupPhotoGuid"] as? String, let path = ChatDB.attachmentPath(guid: guid, db),
               let i = add(try? Data(contentsOf: URL(fileURLWithPath: path))) {
                chats[String(id)] = [i]
                return
            }
            let slots = (members[id] ?? []).map(slot)
            chats[String(id)] = Array((slots.filter { $0 is Int } + slots.filter { $0 is String }).prefix(4))
        }
        return ["images": images, "chats": chats, "members": inside]
    }
}

/// An image scaled to fit `side` pixels, as a JPEG. Clear areas become light gray, not black.
private let readers = DispatchSemaphore(value: 4) // of whole photos. Eight at the same time took twice as long for 20 photos of 12 megapixels, and each needs its memory
/// A small copy of a picture, `side` points at its long side. square: at its short side, because only the middle shows, and a panorama would be a blur.
func small(_ source: CGImageSource, side: Int, square: Bool = false) -> CGImage? {
    readers.wait(); defer { readers.signal() }
    let make = { (how: CFString, long: Double) in CGImageSourceCreateThumbnailAtIndex(source, 0, [how: true, kCGImageSourceThumbnailMaxPixelSize: Int(long), kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) }
    let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    guard square, let w = about?[kCGImagePropertyPixelWidth] as? Double, let h = about?[kCGImagePropertyPixelHeight] as? Double, min(w, h) > 0 else { return make(kCGImageSourceCreateThumbnailFromImageAlways, Double(side)) }
    let shape = max(w, h) / min(w, h), long = Double(side) * min(30, shape)
    // A phone puts a small copy into each of its photos. When that one is large enough and has the shape of the photo, nobody has to read the whole photo. Some cameras put in a tiny one with black bars.
    if let copy = make(kCGImageSourceCreateThumbnailFromImageIfAbsent, long) {
        let (a, b) = (Double(max(copy.width, copy.height)), Double(min(copy.width, copy.height)))
        if a >= min(long, max(w, h)) - 1, abs(a / b - shape) < 0.05 * shape { return copy }
    }
    return make(kCGImageSourceCreateThumbnailFromImageAlways, long)
}

/// square: the middle of the picture, so many points wide and high.
func jpeg(_ image: CGImage, square: Int? = nil) -> Data? {
    let short = min(image.width, image.height), side = min(square ?? short, short), scale = square == nil ? 1 : Double(side) / Double(short)
    let size = square == nil ? CGSize(width: image.width, height: image.height) : CGSize(width: side, height: side), whole = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
    guard let canvas = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    canvas.setFillColor(gray: 0.86, alpha: 1)
    canvas.fill(CGRect(origin: .zero, size: size))
    canvas.interpolationQuality = .high
    canvas.draw(image, in: CGRect(x: (size.width - whole.width) / 2, y: (size.height - whole.height) / 2, width: whole.width, height: whole.height))
    let out = NSMutableData()
    guard let flat = canvas.makeImage(), let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    return CGImageDestinationFinalize(dest) ? out as Data : nil
}
