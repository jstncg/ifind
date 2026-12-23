import AppKit
import Contacts
import os

/// How somebody lets iFind read the texts. Up to macOS 27.2 that is one switch, Full Disk Access. macOS 27.3 wants one folder in its place: an app no longer stands in the list by
/// itself, and no address opens that list any more. So iFind asks for the folder of Messages in an open panel, because an app may read what somebody picks there.
enum Access {
    static func macOS(atLeast wanted: String) -> Bool { let v = ProcessInfo.processInfo.operatingSystemVersion; return (ChatDB.env["IFIND_MACOS"] ?? "\(v.majorVersion).\(v.minorVersion)").compare(wanted, options: .numeric) != .orderedAscending }
    static let byFolder = macOS(atLeast: "27.3")
    static let button = "Allow This Folder"
    static let folder = URL(fileURLWithPath: ChatDB.messagesPath).deletingLastPathComponent(), files = folder.appendingPathComponent("Attachments")

    /// What iFind knows from before: "yes", it could read the texts; "folder", because somebody picked their folder. In the settings of the app, not in its store: without access iFind
    /// leaves that alone (Insides.allowed), and this word tells nobody anything.
    private static var kept = ChatDB.env["IFIND_HAD"] ?? (E2E.script == nil ? UserDefaults.standard.string(forKey: "access") : nil)
    private static var uptime: Double { ChatDB.env["IFIND_UPTIME"].flatMap(Double.init) ?? ProcessInfo.processInfo.systemUptime }
    private static var tried = false // the panel had its turn: you picked the folder, or closed the panel twice
    private(set) static var open = false // the texts can be read
    static var onTheWay = false // you clicked the button of the page, and its steps must stay on the screen
    /// The texts are open, or they were before. Until then iFind stands on its own: a new person looks for the window that they opened, and not beside Messages.
    static var settled: Bool { open || kept != nil }
    static var firstEver = false // the texts are open for the first time on this Mac, and what comes then has not happened yet

    /// Which words the page shows (index.html). "wait": macOS 27 can refuse the texts for the first minute or two after a restart of the Mac, also to an app that may read them
    /// (github.com/beeper/platform-imessage/pull/207). "none": there are no texts. "home": first iFind has to lie in Applications. "settings": the pick did not help, or macOS forgot it, and System Settings keeps what is allowed there.
    static var way: String {
        if unused { return "none" }
        if kept != nil, uptime < 180 { return "wait" }
        if Home.isGuest(Bundle.main.bundlePath) { return "home" } // it could not put itself into Applications
        return !byFolder ? "switch" : tried || kept == "folder" ? "settings" : "folder"
    }

    /// The folder of Messages opens, and no database lies in it: nobody has used Messages on this Mac yet, and no switch helps.
    private static var unused: Bool { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)).map { !$0.contains("chat.db") } ?? false }

    /// The page asked for the texts and got them.
    static func opened() {
        let first = !open
        if first { note("texts: open. photos: \(filesShut ? answer(files.path) : "open"). contacts: \(namesShut ? answer(ChatDB.addressBookRoot.path) : "open"), \(status.rawValue)") }
        open = true
        if kept == nil { firstEver = true }
        Hint.taken = false
        let now = tried || kept == "folder" ? "folder" : "yes"
        if kept != now { kept = now; if E2E.script == nil { UserDefaults.standard.set(now, forKey: "access") } }
        if first || onTheWay { DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.textsOpen() } }
    }

    static func refused() {
        open = false
        let way = way
        note("texts: \(answer(ChatDB.messagesPath)). the page shows: \(way)")
        if way != "wait", way != "none" { DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.comeForAccess() } }
    }

    /// From 27.3 the address of Full Disk Access is dead. Files & Folders is the page where an app gets one folder (mjtsai.com/blog/2026/11/17/full-disk-access-in-macos-27-3).
    private(set) static var pageSince: Date? // since then System Settings has the page that iFind asked for
    static func openSettings(_ page: String? = nil) {
        pageSince = nil
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (page ?? (byFolder ? "FilesAndFolders" : "AllFiles"))) { Outside.open(url) { pageSince = Date() } }
    }

    // MARK: The folder

    private(set) static var panel: NSOpenPanel?
    private static var guide: Guide?, closed = 0

    /// The open panel of macOS, standing in the folder already: one click on its button is enough.
    static func choose(_ wanted: URL, then: @escaping (_ picked: Bool) -> Void) {
        if let panel { return panel.makeKeyAndOrderFront(nil) }
        let p = NSOpenPanel(), g = Guide(wanted)
        p.directoryURL = wanted
        (p.canChooseDirectories, p.canChooseFiles, p.showsHiddenFiles) = (true, false, true) // ~/Library is hidden: who leaves the folder finds the way back
        p.message = wanted == folder ? "This folder holds your texts. iFind gets this folder and nothing else. A search never sends anything." : "This folder holds the photos and files in your texts. iFind never sends them."
        p.prompt = button
        p.delegate = g
        func done(_ picked: Bool) {
            note("panel for \(wanted.lastPathComponent): \(picked ? "picked" : "closed")")
            (panel, guide) = (nil, nil)
            Hint.shared.end()
            if wanted == folder { closed += 1; if picked || closed > 1 { tried = true } }
            then(picked)
        }
        #if IFIND_TESTS
        if E2E.script != nil { return done(g.picks(p)) }
        #endif
        (panel, guide) = (p, g)
        p.level = .modalPanel // iFind floats on its way, and must not lie over it
        NSApp.activate()
        p.begin { done($0 == .OK) }
        // The note stands at its button, and the welcome steps aside.
        Hint.shared.show(.folder, at: { [weak p] in p?.isVisible == true && p?.isOnActiveSpace == true ? p?.frame : nil }, found: { if wanted == folder, !open { (NSApp.delegate as? AppDelegate)?.stepAside() } })
    }

    /// Nothing inside the folder can be picked by mistake, and another folder does not help.
    final class Guide: NSObject, NSOpenSavePanelDelegate {
        let wanted: URL
        init(_ wanted: URL) { self.wanted = wanted }
        func panel(_ sender: Any, shouldEnable url: URL) -> Bool { !url.path.hasPrefix(wanted.path + "/") }
        func panel(_ sender: Any, validate url: URL) throws {
            guard url.resolvingSymlinksInPath().path != wanted.resolvingSymlinksInPath().path else { return }
            throw NSError(domain: "iFind", code: 1, userInfo: [NSLocalizedDescriptionKey: "This is not the folder that iFind needs.", NSLocalizedRecoverySuggestionErrorKey: "Click Cancel, then click Choose Folder again. The window opens in the right place."])
        }
        #if IFIND_TESTS
        static var seen: [String: Any] = [:]
        /// A test shows no panel. On a real Mac its button makes macOS open the folder, here the lock on a made-up folder comes off. IFIND_PICK has what you do the first times, before
        /// that: "useless", you pick the folder and it stays shut, or "cancel", you close the panel.
        private static var turns = (ChatDB.env["IFIND_PICK"] ?? "").split(separator: " ")
        func picks(_ p: NSOpenPanel) -> Bool {
            func takes(_ url: URL) -> Bool { panel(p, shouldEnable: url) && (try? panel(p, validate: url)) != nil }
            Guide.seen = ["at": p.directoryURL?.lastPathComponent ?? "", "button": p.prompt ?? "", "says": p.message ?? "", "onlyFolders": p.canChooseDirectories && !p.canChooseFiles && !p.allowsMultipleSelection,
                          "takes": takes(wanted), "inside": takes(wanted.appendingPathComponent("ab")), "other": takes(wanted.deletingLastPathComponent().appendingPathComponent("Other"))]
            let turn = Guide.turns.isEmpty ? "" : Guide.turns.removeFirst()
            if turn.isEmpty {
                chmod(wanted.path, 0o755)
                if wanted == Access.files { for file in (try? FileManager.default.contentsOfDirectory(atPath: wanted.path)) ?? [] { chmod(wanted.appendingPathComponent(file).path, 0o644) } }
            }
            return turn != "cancel"
        }
        #endif
    }

    // MARK: What the folder of Messages does not open

    /// Its photos and files have a lock of their own: the folder of Messages does not open them, and their own folder does (github.com/mattt/iMCP/pull/274, measured on macOS 27.2).
    static var filesShut: Bool {
        guard byFolder else { return false }
        guard let there = opendir(files.path) else { return errno != ENOENT }
        closedir(there)
        return false
    }

    /// The locked photos and files can still be seen on macOS 27.3, and not opened. Without this the symbol of a file would stay in the place of its picture, and an empty page would
    /// count as what is in it.
    static func hides(_ path: String) -> Bool { path.hasPrefix(files.path + "/") && filesShut }

    /// Full Disk Access opens the files of Contacts. With the folder of Messages alone they stay shut, and macOS asks about Contacts instead: one click, once.
    static var namesShut: Bool { byFolder && (try? FileManager.default.contentsOfDirectory(atPath: ChatDB.addressBookRoot.path)) == nil }

    /// For the page: "files", "names" when you said no to Contacts.
    static var locked: [String] { (filesShut ? ["files"] : []) + (namesShut && status == .denied ? ["names"] : []) }

    /// A question of macOS is on the screen, so no other one comes now.
    static var asking: Bool { panel != nil || naming }
    private static var naming = false

    /// False when there is nothing to ask.
    static func askForNames(then: @escaping (_ yes: Bool) -> Void) -> Bool {
        guard open, namesShut, status == .notDetermined, !naming else { return false }
        naming = true
        Hint.shared.show(.names, at: question)
        ask { DispatchQueue.main.async { naming = false; Hint.shared.end(); then(status == .authorized) } }
        return true
    }

    /// The question of macOS. Its place needs no permission.
    private static func question() -> NSRect? {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).lazy.filter { $0[kCGWindowOwnerName as String] as? String == "UserNotificationCenter" }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }.first { $0.width > 200 && $0.height > 100 }.map(AppDelegate.flipped)
    }

    /// Everybody in Contacts, when only macOS can hand them over.
    static func cards() -> [CNContact] {
        guard namesShut, status == .authorized else { return [] }
        #if IFIND_TESTS
        if madeUp { return file.flatMap { try? CNContactVCardSerialization.contacts(with: Data(contentsOf: $0)) } ?? [] }
        #endif
        let keys = [CNContactNamePrefixKey, CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey, CNContactNameSuffixKey, CNContactNicknameKey, CNContactOrganizationNameKey, CNContactTypeKey,
                    CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactThumbnailImageDataKey] as [CNKeyDescriptor]
        var all: [CNContact] = []
        try? store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { card, _ in all.append(card) }
        note("contacts: \(all.count) cards")
        return all
    }

    /// Changes when somebody in Contacts does, and with your yes.
    static var cardsStamp: String {
        guard namesShut else { return "" }
        #if IFIND_TESTS
        if madeUp { return "\(status.rawValue) \(People.stamp(file.map { [$0] } ?? []))" }
        #endif
        return "\(status.rawValue) \(status == .authorized ? store.currentHistoryToken?.base64EncodedString() ?? "" : "")"
    }

    private static let store = CNContactStore()
    private static var status: CNAuthorizationStatus {
        #if IFIND_TESTS
        if madeUp { return questions == 0 ? .notDetermined : file == nil ? .denied : .authorized }
        #endif
        return CNContactStore.authorizationStatus(for: .contacts)
    }
    private static func ask(_ then: @escaping () -> Void) {
        #if IFIND_TESTS
        if madeUp { questions += 1; return then() }
        #endif
        store.requestAccess(for: .contacts) { yes, error in note("contacts: \(yes ? "yes" : "no") \(error.map { "\($0)" } ?? "")"); then() }
    }
    static func photo(_ card: CNContact) -> Data? {
        #if IFIND_TESTS
        if madeUp { return card.imageData } // a card from a file has only the whole picture
        #endif
        return card.thumbnailImageData
    }

    #if IFIND_TESTS
    /// With made-up chats nobody asks macOS. IFIND_CARDS is a file of made-up cards (.vcf), for somebody who says yes; without it the answer is no. On a virtual Mac of its own the test
    /// build starts without made-up chats, and asks the real question.
    private static let madeUp = ChatDB.env["IFIND_CHAT_DB"] != nil, file = ChatDB.env["IFIND_CARDS"].map { URL(fileURLWithPath: $0) }
    private(set) static var questions = 0
    /// What macOS answers, in the log of the system: log show --last 5m --predicate 'eventMessage BEGINSWITH "iFind access"'. No names and no texts.
    static func note(_ what: @autoclosure () -> String) { let new = what(); if new != noted { noted = new; Logger(subsystem: "co.ryulabs.ifind.tests", category: "access").notice("iFind access: \(new, privacy: .public)") } }
    private static var noted = ""
    private static func answer(_ path: String) -> String { let f = Darwin.open(path, O_RDONLY); defer { if f >= 0 { close(f) } }; return f >= 0 ? "opens" : String(cString: strerror(errno)) }
    #else
    static func note(_: @autoclosure () -> String) {}
    private static func answer(_: String) -> String { "" }
    #endif
}
