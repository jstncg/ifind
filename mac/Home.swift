import AppKit
import Security

/// iFind lives in Applications. Somebody opens it right in the window of the disk image, or in Downloads: there macOS runs it from a place that is gone later, and with it goes what you allowed. So iFind puts
/// itself into Applications and goes on from there, before its first window and without a question.
enum Home {
    static let place = URL(fileURLWithPath: "/Applications/iFind.app")

    /// The disk image, the folder of downloads, or the place of its own where macOS runs an app that nobody moved.
    static func isGuest(_ path: String, home: String = NSHomeDirectory()) -> Bool { path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") || path.hasPrefix(home + "/Downloads/") }

    /// True when the one in Applications was opened: then this one has to end. When macOS does not open it, this one goes on, and the welcome says where it belongs.
    static func moveIn() -> Bool {
        let here = Bundle.main.bundleURL
        guard isGuest(here.path), !CommandLine.arguments.contains("--quiet"), move(here, to: place) else { return false }
        for _ in 0..<5 { // right after a copy macOS can say no for a moment. Longer than 1.5 seconds nobody waits before an empty screen
            if Seal.ask("/bin/sh", ["-c", "/usr/bin/open -n \"$0\" && echo yes", place.path]) == Data("yes\n".utf8) { return true } // -n: for macOS this one here is the same app
            usleep(300_000)
        }
        return false
    }

    /// One iFind at a time: whoever holds a file of its own runs. macOS lets go of it when a program ends, in whatever way, so two that start at the same moment never both go on.
    /// The one in Applications ends the one that waits in the disk image. Any other second one shows the first, and says false: then it has to end.
    static func alone(_ path: String = runs, app: (pid_t) -> URL? = app(of:), show: (URL) -> Void = bring) -> Bool {
        let here = Bundle.main.bundleURL.standardizedFileURL, home = here == place.standardizedFileURL
        if home { others.filter { $0.bundleURL?.standardizedFileURL != here || isGone($0.processIdentifier) }.forEach(end) }
        for _ in 0..<40 {
            let (file, holder) = hold(path)
            if file >= 0 { held = file; return true }
            if holder < 0 { return true } // the file cannot be made: then nobody can tell, and iFind goes on
            if let first = app(holder) {
                guard home, first != here else { show(first); return false }
                end(holder)
            } else if isGone(holder) { end(holder) }
            usleep(40_000) // that one ends, or it took the file just now and its number is not in there yet
        }
        return true // another program has the file
    }
    private static func bring(_ first: URL) {
        NSWorkspace.shared.openApplication(at: first, configuration: .init()) { _, _ in }
        usleep(400_000)
    }

    /// In the folder of iFind. A build without a certificate gets there only with Full Disk Access, and macOS would ask: that one takes the folder of its caches.
    private static var runs: String {
        let folder = Seal.shut ?? ChatDB.home.appendingPathComponent("Library/Caches/\(Bundle.main.bundleIdentifier ?? "iFind")")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("runs").path
    }
    private static var held: Int32 = -1
    /// file: this one has it now. holder: the number of the one that has it, 0 as long as it is not in the file, -1 when there can be no file.
    private static func hold(_ path: String) -> (file: Int32, holder: pid_t) {
        let file = Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { return (-1, -1) }
        if flock(file, LOCK_EX | LOCK_NB) == 0 {
            let me = Array("\(getpid())".utf8)
            ftruncate(file, 0); pwrite(file, me, me.count, 0)
            return (file, 0)
        }
        var words = [UInt8](repeating: 0, count: 15)
        let size = pread(file, &words, 15, 0)
        Darwin.close(file)
        return (-1, pid_t(String(decoding: words.prefix(max(0, size)), as: UTF8.self)) ?? 0)
    }

    /// The iFind that this process is, also one that starts in this moment and stands in no list yet. nil: it is no iFind.
    private static func app(of pid: pid_t) -> URL? {
        var raw = [CChar](repeating: 0, count: 4096)
        guard pid > 0, pid != getpid(), proc_pidpath(pid, &raw, 4096) > 0 else { return nil }
        let program = URL(fileURLWithPath: String(cString: raw))
        return program.lastPathComponent == Bundle.main.executableURL?.lastPathComponent ? program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL : nil
    }

    /// An iFind that still runs, although somebody deleted its app: an emptied Trash, or a new version in its place. macOS gives no path for it any more, and nobody can open it: so another one takes its place.
    private static func isGone(_ pid: pid_t) -> Bool {
        var raw = [CChar](repeating: 0, count: 4096)
        guard pid > 0, pid != getpid(), proc_pidpath(pid, &raw, 4096) <= 0, let id = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == id && !helps(pid)
    }

    /// Also those that are still starting. The helpers of iFind have its id too.
    private static var others: [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { (app(of: $0.processIdentifier) != nil || isGone($0.processIdentifier)) && !helps($0.processIdentifier) } }

    /// The helper that prepares the model is the same program with this word, for up to 80 seconds after the first start. It is no second iFind: else the one that comes back after "Quit & Reopen" would end itself.
    private static func helps(_ pid: pid_t) -> Bool {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return false }
        var words = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &words, &size, nil, 0) == 0 else { return false }
        return words.prefix(size).split(separator: 0).contains { $0.elementsEqual("--prepare".utf8) }
    }

    /// Two at the same time would both want the shortcut and the place beside Messages, so the next step waits until it is gone.
    private static func end(_ one: NSRunningApplication) { end(one.processIdentifier) }
    private static func end(_ pid: pid_t) {
        Updates.forget() // before it ends: else a version that waits for that moment lays itself over this one
        if NSRunningApplication(processIdentifier: pid)?.terminate() != true { kill(pid, SIGTERM) }
        for _ in 0..<15 where kill(pid, 0) == 0 { usleep(100_000) }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) } // nothing is lost: iFind writes what it keeps at once
    }

    static func build(_ app: URL) -> String { (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String) ?? "0" }

    /// True when a whole iFind lies at `to` afterwards. First a copy beside it, then the name: nobody ever finds half an app there. One by the same maker that lies there already stays when it is as new, else it
    /// goes into the Trash. One by somebody else always stays.
    static func move(_ from: URL, to: URL, mine: (URL) -> Bool = sameMaker, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }, quit: () -> Void = { others.forEach(end) }) -> Bool {
        let files = FileManager.default, folder = to.deletingLastPathComponent(), start = ".\(to.lastPathComponent).", half = folder.appendingPathComponent(start + "\(getpid())"), there = files.fileExists(atPath: to.path)
        if there {
            guard mine(to) else { return false }
            if build(to).compare(build(from), options: .numeric) != .orderedAscending { return unmark(to) } // with the mark macOS would run it from a place of its own, and there it would start itself again and again
        }
        for old in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where old.hasPrefix(start) { // half copies of ended ones
            if let pid = pid_t(old.dropFirst(start.count)), kill(pid, 0) != 0 { Seal.remove(folder.appendingPathComponent(old).path) }
        }
        defer { Seal.remove(half.path) }
        do {
            try files.copyItem(at: from, to: half)
            // You said yes to this download when you opened it, so macOS need not ask the same once more for the copy.
            guard unmark(half) else { return false }
            if there { try trash(to) }
            try files.moveItem(at: half, to: to)
        } catch { return false } // no right to write there: the welcome says where it belongs
        if there { quit() }
        return true
    }

    /// Takes the mark of a download off an app. False when it is still there.
    private static func unmark(_ app: URL) -> Bool {
        for path in [app.path] + (FileManager.default.enumerator(atPath: app.path)?.compactMap { ($0 as? String).map { app.path + "/" + $0 } } ?? []) { removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW) }
        return getxattr(app.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) < 0
    }

    /// Is the app at this place signed with the certificate of this one?
    private static func sameMaker(_ app: URL) -> Bool {
        var me: SecCode?, mine: SecStaticCode?, its: SecStaticCode?, rule: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine, SecCodeCopyDesignatedRequirement(mine, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCreateWithPath(app as CFURL, [], &its) == errSecSuccess, let its else { return false }
        return SecStaticCodeCheckValidity(its, SecCSFlags(rawValue: 1 << 29), rule) == errSecSuccess
    }

    #if IFIND_TESTS
    /// With small made-up apps in a folder of the test: a new one, one that lies there already, and one by somebody else. It quits nobody: the other tests that run now have the same id.
    static func check(in folder: String) -> [String] {
        let files = FileManager.default, root = URL(fileURLWithPath: folder).appendingPathComponent("home"), from = root.appendingPathComponent("disk/iFind.app"), to = root.appendingPathComponent("Applications/iFind.app"), bin = root.appendingPathComponent("Trash")
        try? files.removeItem(at: root)
        for d in [from.appendingPathComponent("Contents/MacOS"), to.deletingLastPathComponent(), bin] { try? files.createDirectory(at: d, withIntermediateDirectories: true) }
        let part = from.appendingPathComponent("Contents/MacOS/iFind"), marked = { (u: URL) in getxattr(u.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0 }
        func write(_ text: String, _ build: String) { try? Data(text.utf8).write(to: part); (["CFBundleVersion": build] as NSDictionary).write(to: from.appendingPathComponent("Contents/Info.plist"), atomically: true); for u in [from, part] { setxattr(u.path, "com.apple.quarantine", "0083;0;Safari;", 14, 0, 0) } }
        func says(_ app: URL) -> String { (try? String(contentsOf: app.appendingPathComponent("Contents/MacOS/iFind"), encoding: .utf8)) ?? "" }
        let toBin = { (u: URL) in try files.moveItem(at: u, to: bin.appendingPathComponent("\((try? files.contentsOfDirectory(atPath: bin.path).count) ?? 0).app")) }
        write("one", "9"); let first = move(from, to: to, mine: { _ in true }, trash: toBin, quit: {}) && says(to) == "one" && marked(part) && !marked(to) && !marked(to.appendingPathComponent("Contents/MacOS/iFind"))
        let half = to.deletingLastPathComponent().appendingPathComponent(".iFind.app.999999"), theirs = root.appendingPathComponent("theirs/chat.db") // a half copy from before, with a link in it to a folder of somebody else
        for d in [half.appendingPathComponent("Contents/MacOS"), theirs.deletingLastPathComponent()] { try? files.createDirectory(at: d, withIntermediateDirectories: true) }
        for f in [half.appendingPathComponent("Contents/MacOS/iFind"), theirs] { try? Data("x".utf8).write(to: f) }
        try? files.createSymbolicLink(at: half.appendingPathComponent("Contents/link"), withDestinationURL: theirs.deletingLastPathComponent())
        write("two", "10"); let second = move(from, to: to, mine: { _ in true }, trash: toBin, quit: {}) && says(to) == "two" && says(bin.appendingPathComponent("0.app")) == "one"
        write("old", "9"); let older = move(from, to: to, mine: { _ in true }, trash: toBin, quit: {}) && says(to) == "two"; write("same", "10"); setxattr(to.path, "com.apple.quarantine", "0083;0;Safari;", 14, 0, 0); let same = move(from, to: to, mine: { _ in true }, trash: toBin, quit: {}) && says(to) == "two" && !marked(to)
        write("three", "11"); let third = !move(from, to: to, mine: { _ in false }, trash: toBin, quit: {}) && says(to) == "two"
        let clean = (try? files.contentsOfDirectory(atPath: to.deletingLastPathComponent().path)) == ["iFind.app"] && files.fileExists(atPath: theirs.path)
        let helper = Process(); (helper.executableURL, helper.arguments) = (URL(fileURLWithPath: "/bin/sh"), ["-c", "sleep 2; true", "--prepare"]); try? helper.run(); usleep(100_000)
        let known = helps(helper.processIdentifier) && !helps(getpid())
        // Another one took the file a moment ago, with the number of one that ended long ago in it, and its own number comes 50 ms later. Then it has no number at all, then it is gone, then there is no place for a file.
        let lock = root.appendingPathComponent("runs").path, other = Darwin.open(lock, O_RDWR | O_CREAT, 0o600); var shown: [URL] = []
        func write(_ number: String) { ftruncate(other, 0); pwrite(other, number, number.utf8.count, 0) }
        func goesOn(_ path: String) -> Bool { alone(path, app: { $0 == getpid() ? to : nil }, show: { shown.append($0) }) }
        flock(other, LOCK_EX); write("99999999"); DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { write("\(getpid())") }
        let late = !goesOn(lock) && shown == [to]
        write(""); let silent = goesOn(lock); Darwin.close(other)
        let free = goesOn(lock) && !goesOn(lock); Darwin.close(held)
        let again = Date(), nowhere = goesOn(root.path + "/none/runs") && Date().timeIntervalSince(again) < 1 // and it does not wait 1.6 seconds for that
        let single = late && silent && free && nowhere && shown.count == 2 && app(of: getpid()) == nil && app(of: helper.processIdentifier) == nil
        let guests = isGuest("/Volumes/iFind/iFind.app") && isGuest("/private/var/folders/x/AppTranslocation/1/d/iFind.app") && isGuest("/x/a/Downloads/iFind.app", home: "/x/a") && !isGuest(place.path) && !isGuest("/x/a/Apps/iFind.app", home: "/x/a")
        return [(first, "opened in the disk image: it puts itself into Applications, and macOS asks no second time"), (second, "one that lies there already goes into the Trash"), (third, "one by somebody else stays, and nothing moves"), (older && same, "an older one in the disk image, or the same, replaces nothing"),
                (clean, "no half app is left there, also none from before, and what a link in it leads to stays"), (known, "the helper that prepares the model is no second iFind"), (single, "whoever holds the file runs, and a second one shows the first, also when both start at the same moment" + (single ? "" : ": number late \(late), no number \(silent), free \(free), no place \(nowhere)")), (guests, "only the disk image, Downloads and the place of macOS count, and no other folder")].map { ($0.0 ? "ok  " : "BAD ") + $0.1 }
    }
    #endif
}
