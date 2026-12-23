import AppKit

/// iFind stays up to date by itself. Ten minutes after its start, and then once a day, it starts a program of its own that looks for a new version and brings it (updater.swift). The new version goes in when iFind quits, with a click in the
/// menu, or by itself while nobody is at the Mac. Then iFind comes back as it was, and with the same id and the same certificate it keeps all that macOS allows it.
enum Updates {
    /// Only an iFind that was built for people knows where to ask (IFIND_UPDATES in build.sh). One that somebody builds stays as it was built. And who may not write here would load each version for nothing: then he brings it by hand.
    static let offered: Bool = {
        #if IFIND_TESTS
        if ChatDB.env["IFIND_UPDATES"] != nil { return true }
        #endif
        let here = Bundle.main.bundleURL
        return Bundle.main.infoDictionary?["SUFeedURL"] != nil && access(here.path, W_OK) == 0 && access(here.deletingLastPathComponent().path, W_OK) == 0
    }()
    /// The switch in the menu. Off: that program never runs, and a version that waits already does not go in.
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "updates") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "updates"); if newValue { look() } else { forget(); child?.end(grace: 0); ready = "" } }
    }
    /// The version that waits, or "".
    #if IFIND_TESTS
    private(set) static var ready = ChatDB.env["IFIND_UPDATES"] ?? ""
    #else
    private(set) static var ready = ""
    #endif
    private static var child: Seal.Child?, idle: () async -> Bool = { false }

    #if IFIND_TESTS
    static var minute = 0.1, slept = 0.0 // a test cannot let the Mac sleep: it puts the clock on the wall forward
    #else
    private static let minute = 60.0, slept = 0.0
    #endif
    /// idle: is there nothing on the panel that somebody would miss?
    static func start(idle: @escaping () async -> Bool) {
        self.idle = idle
        guard offered else { return }
        wait(9 * minute)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in noteTouch() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in if !ready.isEmpty, forgotten { now() } } // before somebody types the password: that is a touch
    }

    /// By the clock on the wall, for the other one stands still while the Mac sleeps. And then a minute more: a Mac that has just woken up has no internet yet.
    private static func wait(_ seconds: Double) {
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + seconds) { DispatchQueue.main.asyncAfter(deadline: .now() + minute) { look(); wait(1439 * minute) } }
    }

    static func look() {
        guard offered, on, child == nil else { return }
        var said = Data()
        child = Seal.keep(Bundle.main.bundlePath + "/Contents/Helpers/updater", [], quiet: 14_400) { more in // it says nothing while it loads: four hours for a slow line. When it hangs, the next day has a new one
            DispatchQueue.main.async {
                guard let more else { (child, ready) = (nil, ""); return }
                said += more
                guard ready.isEmpty, on, let line = said.firstRange(of: Data("\n".utf8)).map({ String(decoding: said[..<$0.lowerBound], as: UTF8.self) }), line.hasPrefix("ready ") else { return }
                ready = String(line.dropFirst(6).filter { "0123456789.".contains($0) }.prefix(12)) // it stands in the menu, and the page it comes from is not signed
                child?.rest() // now it waits for the quit, for days if it has to
                waitForNobody()
            }
        }
    }

    /// Puts it in now. iFind ends for a second or two. That can fail after its end, for the new version waits in the caches, for days, and people empty those. Then nobody but us opens iFind again, as the old one.
    static func now() {
        guard !ready.isEmpty else { return }
        for key in ["updated", "tried"] { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key) }
        began = ProcessInfo.processInfo.systemUptime
        Seal.openAgain(ifNobodyDoes: true)
        child?.feed { try $0.write(contentsOf: Data("now\n".utf8)) }
    }

    /// Did that begin less than a minute ago? Time in which the Mac slept does not count.
    static var going: Bool { ProcessInfo.processInfo.systemUptime - began < 60 }
    private static var began = -Double.infinity

    /// Ends the installer that waits for the quit. Somebody turned updates off, or puts another iFind into its place by hand: a version that waits would lay itself over that one, also when it is older, because Sparkle has looked at the version before.
    static func forget() { _ = Seal.ask("/bin/launchctl", ["remove", (Bundle.main.bundleIdentifier ?? "") + "-sparkle-updater"]) }

    /// Did iFind end a moment ago for a new version? Then it comes back without a window in front of anybody, and leaves the keyboard alone.
    static func cameBack() -> Bool {
        defer { UserDefaults.standard.removeObject(forKey: "updated") }
        return abs(Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "updated")) < 120
    }

    /// When somebody touched this Mac last, by the clock on the wall: the other one stands still while it sleeps. That is noted once a minute while a new version waits, and before each sleep, as nobody can tell afterwards on which side of it a
    /// touch was. It is the time of the note, so never too early.
    private static var touched = Date(), noted = 0.0
    private static var wall: Date { Date(timeIntervalSinceNow: slept) }
    private static func noteTouch() {
        if !AppDelegate.quiet(since: noted) { touched = wall }
        noted = ProcessInfo.processInfo.systemUptime
    }
    /// By itself iFind tries it once a day. If it fails each time, it would go and come back all night.
    private static var mayTry: Bool { abs(Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "tried")) > 1440 * minute }
    private static var forgotten: Bool { mayTry && wall.timeIntervalSince(touched) > 480 * minute }

    /// Most people never quit iFind. So it looks once a minute: has nobody touched this Mac for five minutes, and is nothing on the panel? What somebody typed or asked stays there for eight hours.
    private static func waitForNobody() {
        DispatchQueue.main.asyncAfter(deadline: .now() + minute) {
            guard !ready.isEmpty else { return }
            noteTouch()
            Task { @MainActor in
                guard mayTry else { return }
                if forgotten { return now() }
                if AppDelegate.quiet(since: ProcessInfo.processInfo.systemUptime - 5 * minute), await idle() { now() }
            }
            waitForNobody()
        }
    }
}
