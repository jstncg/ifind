import AppKit
import Carbon.HIToolbox
import ServiceManagement
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
import WebKit

func json(_ object: Any) -> Data { plain((try? JSONSerialization.data(withJSONObject: object)) ?? Data("null".utf8)) }

/// The same JSON in ASCII, with \u for every other letter. WebKit keeps all strings of an answer twice as wide as soon as one emoji is in it, also "ok".
func plain(_ json: Data) -> Data {
    var out = [UInt8](), hex = Array("0123456789abcdef".utf8)
    json.withUnsafeBytes { bytes in
        guard var next = bytes.firstIndex(where: { $0 > 127 }) else { return }
        out.reserveCapacity(json.count * 5 / 4)
        var from = 0
        while next < bytes.count {
            out += bytes[from..<next]
            from = bytes[next...].firstIndex { $0 < 128 } ?? bytes.count
            for u in String(decoding: bytes[next..<from], as: UTF8.self).utf16 { out += [92, 117, hex[Int(u >> 12)], hex[Int(u >> 8 & 15)], hex[Int(u >> 4 & 15)], hex[Int(u & 15)]] }
            next = bytes[from...].firstIndex { $0 > 127 } ?? bytes.count
        }
        out += bytes[from...]
    }
    return out.isEmpty ? json : Data(out)
}

/// Serves the page and a small local API on ifind://app. Nothing here touches the network.
final class Files: NSObject, WKURLSchemeHandler {
    /// The page shows the texts of strangers. It loads nothing from outside the app, and runs only the scripts that came with it.
    static let policy = "default-src 'none'; script-src ifind://app/mac/ ifind://app/src/; style-src ifind: 'unsafe-inline'; img-src ifind: data:; connect-src ifind:; base-uri 'none'; form-action 'none'"
    /// Four ways to open a connection that the policy does not cover. WebKit has a switch for each, with no public name; doors.sh tries them.
    static func hangUp(_ settings: WKPreferences) {
        let list = Selector(("_features")), turn = Selector(("_setEnabled:forFeature:"))
        guard WKPreferences.responds(to: list), settings.responds(to: turn), let all = (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject] else { return }
        let set = unsafeBitCast(settings.method(for: turn), to: (@convention(c) (WKPreferences, Selector, Bool, NSObject) -> Void).self)
        for f in all where ["PeerConnectionEnabled", "WebTransportEnabled", "LinkPreconnect", "LinkDNSPrefetchEnabled"].contains(f.value(forKey: "key") as? String) { set(settings, turn, false, f) }
    }
    let thumbs = { let c = NSCache<NSString, NSData>(); c.totalCostLimit = 32 << 20; return c }() // 32 MB, about 2,000 photos of the grid
    // WebKit throws if we answer a task it already stopped (reload, image scrolled away), so remember stopped ones.
    var stopped = Set<ObjectIdentifier>()
    // Pictures wait here until it is their turn. One that has left the screen meanwhile is not made.
    private var waiting: [(task: ObjectIdentifier, make: () -> Void)] = [], making = 0
    static let words = NLEmbedding.wordEmbedding(for: .english)

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = url.path.isEmpty || url.path == "/" ? "/mac/index.html" : url.path
        let query = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { ($0.name, $0.value ?? "") } ?? [],
                               uniquingKeysWith: { a, _ in a })
        // Reading chat.db and making thumbnails can take a while: keep it off the main thread.
        let answer = {
            let (body, type) = self.respond(path, query)
            DispatchQueue.main.async {
                if self.stopped.remove(ObjectIdentifier(task)) != nil { return }
                guard let body else { return task.didFailWithError(NSError(domain: "iFind", code: 404)) }
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": type, "Content-Length": String(body.count), "Cache-Control": path.hasPrefix("/file/") ? "max-age=3600" : "no-store",
                                                              "Content-Security-Policy": Files.policy, "X-Content-Type-Options": "nosniff"])!
                task.didReceive(response)
                task.didReceive(body)
                task.didFinish()
            }
        }
        guard path.hasPrefix("/file/") else { return DispatchQueue.global(qos: .userInitiated).async(execute: answer) }
        waiting.append((ObjectIdentifier(task), answer))
        makeNext()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        if let i = waiting.firstIndex(where: { $0.task == ObjectIdentifier(task) }) { waiting.remove(at: i) } else { stopped.insert(ObjectIdentifier(task)) }
    }

    private func makeNext() {
        while making < 12, !waiting.isEmpty {
            let next = waiting.removeFirst()
            making += 1
            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool(invoking: next.make)
                DispatchQueue.main.async { self.making -= 1; self.makeNext() }
            }
        }
    }

    func respond(_ path: String, _ q: [String: String]) -> (Data?, String) {
        switch path {
        case "/api/batch":
            // Nothing new on disk since the page last asked: no need to open a database.
            let stamp = ChatDB.stamp
            if let seen = q["stamp"], seen == stamp { return (json(["same": true]), "application/json") }
            do {
                let b = try ChatDB.read(after: Int64(q["after"] ?? "") ?? 0, limit: Int(q["limit"] ?? "") ?? 50_000, newest: q["newest"] != nil)
                if q["after"] == "0", DispatchQueue.main.sync(execute: { (NSApp.delegate as? AppDelegate)?.remembersNow() == true }) { return (json(["again": true]), "application/json") }
                Access.opened()
                var out: [String: Any] = ["max": b.maxRowID, "total": b.total, "whole": b.whole, "broken": b.broken, "seen": Dictionary(uniqueKeysWithValues: b.seen.map { (String($0.key), $0.value) }), "dark": b.dark, "groupEvent": b.groupEvent, "stamp": stamp,
                                          "names": b.people.namesStamp, "faces": People.photoStamp]
                if q["after"] != "0" { out["changed"] = ChatDB.changed() }
                if q["after"] == "0" {
                    out["aliases"] = Dictionary(b.people.all.map { ($0.name, $0.aliases) }, uniquingKeysWith: +)
                    out["first"] = Dictionary(b.people.all.map { ($0.name, $0.first) }, uniquingKeysWith: { a, _ in a })
                    out["locked"] = Access.locked
                }
                return (Data("{\"rows\":[".utf8) + b.rows.bytes + Data("],".utf8) + json(out).dropFirst(), "application/json")
            } catch ChatDBError.noAccess(_) {
                Access.refused()
                return (json(["error": "no access", "way": Access.way]), "application/json")
            } catch {
                return (json(["error": String(describing: error)]), "application/json")
            }
        case "/api/rows":
            var count: [String: Any] = (ChatDB.rows(to: Int64(q["to"] ?? "") ?? 0) ?? ChatDB.rows(to: Int64(q["to"] ?? "") ?? 0)).map { ["rows": $0] } ?? [:]
            #if IFIND_TESTS
            count["stopped"] = ChatDB.stopped; count["went"] = Meaning.went
            #endif
            return (json(count), "application/json")
        case "/api/insides":
            return (json(Insides.shared.rows(after: Int64(q["after"] ?? "") ?? 0, limit: 1000).merging(["meaning": Meaning.shared.learning, "locked": Access.locked]) { a, _ in a }), "application/json")
        case "/api/meaning":
            return (json(Meaning.shared.near(q["q"] ?? "", count: min(5000, Int(q["n"] ?? "") ?? 200))), "application/json")
        case "/api/cloud":
            return (json(Array(Insides.shared.cloud().keys)), "application/json")
        case "/api/lengths": // of films, in seconds
            let films = (q["ids"] ?? "").split(separator: ",").prefix(100).compactMap { Int64($0) }
            return (json(Dictionary(films.compactMap { id in ChatDB.attachmentPath(id).flatMap(filmLength).map { (String(id), $0) } }, uniquingKeysWith: { a, _ in a })), "application/json")
        case "/api/open":
            return (json(["id": ChatDB.openChat()]), "application/json")
        case "/api/faces":
            return ((try? People.faces()).map(json), "application/json")
        case "/api/related":
            var out: [String: [[Any]]] = [:]
            for w in (q["w"] ?? "").split(separator: ",").map(String.init).prefix(8) where w.count >= 3 && Files.words?.contains(w) == true { // a word that is not in here is not English
                out[w] = (Files.words?.neighbors(for: w, maximumCount: 12) ?? []).filter { $0.1 <= 0.92 }.map { [$0.0, $0.1] }
            }
            return (json(out), "application/json")
        default:
            if path.hasPrefix("/icon/") { return (Files.appIcon(String(path.dropFirst(6))), "image/png") }
            if path.hasPrefix("/file/"), let id = Int64(path.dropFirst(6)) {
                let picture = thumbnail(id, side: min(1600, Int(q["side"] ?? "") ?? 480), square: q["square"] != nil)
                return (picture, picture?.first == 0x89 ? "image/png" : "image/jpeg")
            }
            let type = UTType(filenameExtension: (path as NSString).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            if let folder = ChatDB.env["IFIND_WEB"] { return (FileManager.default.contents(atPath: folder + path), type) } // a test of the page in this folder
            return (Seal.page(String(path.dropFirst())), type)
        }
    }

    /// The icon of an app that things are shared from. Only these, so the page cannot ask what is installed.
    static func appIcon(_ name: String) -> Data? {
        let apps = ["Notes": "com.apple.Notes", "Shared Album": "com.apple.Photos", "Reminders": "com.apple.reminders", "Freeform": "com.apple.freeform", "iCloud Drive": "com.apple.finder",
                    "Pages": "com.apple.iWork.Pages", "Numbers": "com.apple.iWork.Numbers", "Keynote": "com.apple.iWork.Keynote"]
        if name == "iFind" { return icon(Bundle.main.bundlePath) }
        guard let id = apps[name], let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return icon(app.path)
    }

    /// The icon of a file or an app, clear around its edges.
    static func icon(_ path: String) -> Data? {
        var box = NSRect(x: 0, y: 0, width: 256, height: 256)
        return NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: &box, context: nil, hints: nil).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// A picture, the first page of a document, a frame of a film, or else the icon of the file. square: only the middle, with `side` as its short side, as the grid of photos shows it.
    func thumbnail(_ id: Int64, side: Int, square: Bool = false) -> Data? {
        let key = "\(id) \(side)\(square ? " square" : "")" as NSString
        if let hit = thumbs.object(forKey: key) { return hit as Data }
        guard let path = ChatDB.attachmentPath(id), FileManager.default.fileExists(atPath: path), !Access.hides(path) else { return nil }
        let url = URL(fileURLWithPath: path)
        let sound = UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true // Quick Look only has a note on a white square for it
        let picture = sound ? nil : CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { small($0, side: side, square: square) } ?? firstPage(url, side: square ? 2 * side : side)
        guard let out = picture.flatMap({ jpeg($0, square: square ? side : nil) }) ?? Files.icon(path) else { return nil }
        thumbs.setObject(out as NSData, forKey: key, cost: out.count)
        return out
    }
}

/// How long a film is, in seconds. The number stands in a box "mvhd" inside of "moov", in every kind of film that a phone sends. Only the heads of the boxes are read, and no decoder
/// opens the film for it: a stranger may have sent it.
func filmLength(_ path: String) -> Double? {
    guard !Access.hides(path), let file = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? file.close() }
    func read(_ at: UInt64, _ count: Int) -> [UInt8]? {
        guard (try? file.seek(toOffset: at)) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
        return [UInt8](data)
    }
    func number(_ bytes: ArraySlice<UInt8>) -> UInt64 { bytes.reduce(0) { $0 << 8 | UInt64($1) } }
    var at: UInt64 = 0
    for _ in 0..<1000 {
        guard let head = read(at, 8) else { return nil }
        let name = String(decoding: head[4...], as: UTF8.self)
        var size = number(head[..<4]), inside: UInt64 = 8
        if size == 1, let long = read(at + 8, 8) { size = number(long[...]); inside = 16 }
        if name == "mvhd" {
            guard let box = read(at + inside, 32) else { return nil }
            let wide = box[0] == 1, scale = number(wide ? box[20..<24] : box[12..<16]), time = number(wide ? box[24..<32] : box[16..<20])
            let seconds = Double(time) / Double(scale)
            return seconds > 0 && seconds < 360_000 ? seconds : nil // 0 / 0 and "unknown" are no length
        }
        let next = at.addingReportingOverflow(name == "moov" ? inside : size)
        guard size >= inside, !next.overflow, next.partialValue < 1 << 60 else { return nil }
        at = next.partialValue
    }
    return nil
}

/// The keyboard is in Messages most of the time: it goes there after every click on a text. A click in iFind counts then too, and iFind feels the pointer.
/// A web view does neither: it keeps the first click for itself, and it follows the pointer only in the window that has the keyboard.
final class Page: WKWebView {
    private var pointer: Pointer?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if pointer == nil { pointer = Pointer(over: self) } }
}

extension WKWebView {
    /// Calls back when all that the page was told so far is painted and on its way to the screen.
    func painted(_ then: @escaping () -> Void) {
        let next = Selector(("_doAfterNextPresentationUpdate:"))
        guard responds(to: next) else { return then() }
        unsafeBitCast(method(for: next), to: (@convention(c) (WKWebView, Selector, @escaping @convention(block) () -> Void) -> Void).self)(self, next, then)
    }
}

/// Tells the page where the pointer is (window.__point), at most once per frame. With no place: it left, or another window lies over iFind there.
final class Pointer: NSObject {
    private unowned let web: WKWebView
    private var place: NSPoint?, told: NSPoint?, resting = false

    init(over web: WKWebView) {
        self.web = web
        super.init()
        web.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @objc(mouseEntered:) func entered(_ event: NSEvent) { tell(event.locationInWindow) }
    @objc(mouseMoved:) func moved(_ event: NSEvent) { tell(event.locationInWindow) }
    @objc(mouseExited:) func exited(_ event: NSEvent) { tell(nil) }

    private func tell(_ p: NSPoint?) {
        place = p
        guard !resting, let window = web.window else { return }
        let ours = { E2E.script != nil || NSWindow.windowNumber(at: window.convertPoint(toScreen: $0), belowWindowWithWindowNumber: 0) == window.windowNumber } // a test window lies off the screen, where macOS 26 finds none
        let here = p.flatMap { ours($0) ? web.convert($0, from: nil) : nil }
        guard here != told else { return }
        told = here
        web.evaluateJavaScript("window.__point?.(\(here.map { "\($0.x), \($0.y)" } ?? ""))")
        resting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in if let self { resting = false; tell(place) } }
    }
}

/// All that iFind opens outside of itself: Messages, the browser, Preview, Finder, System Settings. A test opens nothing, it only remembers what it would have
/// opened: a check that clicks a place would put a window of the Finder in front of somebody at work. mac/e2e/run.sh fails when another line opens something.
enum Outside {
    static var last: URL?
    private static let testing = E2E.script != nil || LiveTest.on
    /// then: iFind does not wait for the other app, and hears when it has the address. The first start of System Settings can take ten seconds (seen on macOS 26.0), and iFind would stand still for as long.
    static func open(_ url: URL, then: (() -> Void)? = nil) {
        last = url
        guard let then else { if !testing { NSWorkspace.shared.open(url) }; return }
        if !testing { NSWorkspace.shared.open(url, configuration: .init()) { _, _ in DispatchQueue.main.async(execute: then) } } else { then() }
    }
    static func show(_ file: URL) { last = file; if !testing { NSWorkspace.shared.activateFileViewerSelecting([file]) } } // in Finder
}

/// A Spotlight-style panel: takes the keyboard without pulling Messages out of the front.
final class Panel: NSPanel {
    /// You clicked iFind or called it, and it still has the keyboard. Else it may not get it: at a start macOS gives it to the window, also in the background, and what you type in another app would end here.
    var asked = false
    // Not in a test run: its window is off the screen, and what somebody types at this Mac must not go there.
    override var canBecomeKey: Bool { E2E.script == nil && asked }
    override var canBecomeMain: Bool { E2E.script == nil }
    override func sendEvent(_ event: NSEvent) {
        let app = NSApp.delegate as? AppDelegate
        if [.leftMouseDown, .keyDown].contains(event.type) { app?.unused = false; app?.stands = false }
        if event.type == .leftMouseDown { asked = true; app?.panelClicked() }
        if [.leftMouseDown, .leftMouseUp].contains(event.type), event.clickCount == 2, app?.isEdge(event.locationInWindow.x) == true { // AppKit would pull the edge to the end of the screen
            if event.type == .leftMouseUp { app?.forgetWidth() }
            return
        }
        super.sendEvent(event)
    }
    // The edge that one drags sticks to the window next to it, and Messages is always next to iFind. AppKit asks this; it is private, and without it the edge only sticks.
    @objc(_resizingShouldSnapToWindows) func resizingShouldSnapToWindows() -> Bool { false }
    // Test runs park the panel off-screen; let them.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        E2E.script != nil ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

/// A narrow panel beside the Messages window, there whenever Messages is (Docking.swift). ⌥⌘ or a click starts a search, ⌥Space from any app.
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var glass: NSVisualEffectView!
    var glass27: NSView?        // in its place on macOS 27, see SidebarGlass; `glass` then only keeps the state
    var web: WKWebView!
    var ready = false
    var statusItem: NSStatusItem!
    var hotKey: EventHotKeyRef? // nil when another app keeps ⌥Space for itself
    var bothKeys = BothKeys()
    // The docked panel, see Docking.swift
    let files = Files()
    var docked = false          // with the Messages window, beside it or over its right edge
    var beside = false          // beside it, in the same layer
    var away = true             // another app is in front of Messages
    var dismissed = false       // closed by hand: stays away until Messages comes forward again
    /// Started by a person, who has not typed or clicked in it yet. Until then it stays in front: after "Quit & Reopen" System Settings is still there, and the click that closes it would put the window away again.
    var unused = false
    var keepKeyUntil = 0.0      // see panelClicked() and takeKeyboard()
    var looks = 0               // see lookAgain()
    var recent: [String] = [], day = "" // the last searches, and the people of the start page
    var closing = false
    let started = CACurrentMediaTime()
    var atLogin = false        // macOS started it, and nobody waits for it
    var mayCome = false, stands = false // at login: its page may come by itself, see comeForAccess; and it stands there, and nobody has touched it
    var settling = false, leaving = false // on its way beside Messages for the first time; and it ends to start anew
    var floatFrame = NSRect.zero // on its own, over another app
    var follow: CADisplayLink?
    var messagesWinID = CGWindowID(0) // the window that iFind stands beside
    var mainWinID = CGWindowID(0)     // the first one it found: when that comes back, iFind goes back to it
    var tellsChatWindows = false      // this macOS says which windows are chat windows, see WindowServer.chatWindows
    var stillFrames = 0
    // Room for iFind beside Messages, see makeRoom()
    enum Room { case untouched, made, refused } // since Messages opened: iFind moved it over, and you moved it back
    var room = Room.untouched
    var opened: Double?         // since when Messages is open or on another screen; nil once iFind has looked for room there
    var gone = false            // its window was closed, minimized or hidden
    var came = false            // Messages came forward since iFind started: you opened it, and look at it
    var display = UInt32(0)     // the one that Messages is on
    var moving: NSRect?         // Messages was asked to leave this place
    var reveal: CADisplayLink?  // see move(to:)
    var revealTicks = 0, painted = false
    var shownSize = CGSize.zero // the size the window server knows, from when the panel was last on the screen
    var drag: Drag?             // you drag an edge of iFind, see Resizing.swift

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let look = ChatDB.env["IFIND_APPEARANCE"] { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // pictures from your chats stay in memory, never in a cache on disk
        config.setURLSchemeHandler(files, forURLScheme: "ifind")
        Files.hangUp(config.preferences)
        config.preferences.inactiveSchedulingPolicy = .none // else macOS stops the page while another window covers iFind: after a start before its texts are in, and later until you look at it
        config.userContentController.add(self, name: "ifind")
        remember()
        #if IFIND_TESTS
        // macOS gives a page that nobody sees one timer a second. A test would wait for that, and measure it.
        if E2E.script != nil, config.preferences.responds(to: Selector(("_setHiddenPageDOMTimerThrottlingEnabled:"))) { config.preferences.setValue(false, forKey: "hiddenPageDOMTimerThrottlingEnabled") }
        #endif
        dress(config.userContentController, NSApp.effectiveAppearance)
        web = Page(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 560), styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none // a panel zooms in and fades out by default; this one belongs to the Messages window
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.title = "iFind"
        let bar = panel.contentLayoutRect.height
        panel.toolbar = NSToolbar() // empty and clear, for the corners: macOS 26 gives a window with a toolbar 26 points, as Messages has, and all others 16. macOS 27 makes no difference
        panel.toolbarStyle = .unified
        panel.minSize = NSSize(width: AppDelegate.thinnest, height: AppDelegate.lowest - max(0, bar - panel.contentLayoutRect.height)) // AppKit adds the height of the toolbar to it
        panel.maxSize = NSSize(width: AppDelegate.widest, height: .greatestFiniteMagnitude)
        panel.delegate = self
        window = panel
        // The material of the Messages sidebar.
        glass = NSVisualEffectView()
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass27 = SidebarGlass.make(for: panel) { [unowned self] in glass.state == .active }
        let back = glass27 == nil ? glass! : NSView()
        for view in [glass27, web].compactMap({ $0 }) {
            view.frame = back.bounds
            view.autoresizingMask = [.width, .height]
            back.addSubview(view)
        }
        window.contentView = back
        followSystemLook()
        placeCentered()
        floatFrame = window.frame
        buildMenu()
        loadPage()
        drawing = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            guard let self else { return }
            seeThatItDraws()
            if E2E.script == nil, !window.occlusionState.contains(.visible) { timer.fireDate = .distantFuture } // until somebody sees it: windowDidChangeOcclusionState
        }
        Insides.news = { [weak self] in DispatchQueue.main.async {
            guard let self, !self.tellingSoon else { return } // it reads many files, and the page looks once for all of them
            self.tellingSoon = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.tellingSoon = false; self.web.evaluateJavaScript("window.__wake?.()") }
        } }
        Meaning.pageReads = true
        if Insides.allowed { Insides.shared.wake(); Meaning.shared.wake() } // they do not wait for the page, but give it the processor
        #if IFIND_TESTS
        if E2E.script != nil {
            // Headless: render off-screen, never take focus, no menu-bar item or hotkey.
            window.level = .normal
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            window.orderFrontRegardless()
            AppDelegate.checkDockMath()
            BothKeys.check()
            (atLogin, mayCome) = (ChatDB.env["IFIND_LOGIN"] != nil, ChatDB.env["IFIND_LOGIN"] != nil)
            return
        }
        #endif
        atLogin = launchedAtLogin()
        mayCome = atLogin
        buildStatusItem()
        registerHotKey()
        startDocking()
        bothKeys.start { [weak self] in if let self, messagesInFront || window.isKeyWindow { show() } }
        LiveTest.start(self)
        claimHotKey() // the old iFind had ⌥Space until it quit just now
        // Also when Messages is open: beside it, behind other windows, nobody sees that iFind is there. So it seemed that it never came back after "Quit & Reopen" of macOS. --quiet: started after an install, takes no focus
        let updated = Updates.cameBack()
        if updated { NSWorkspace.shared.menuBarOwningApplication?.activate() } // the installer opened iFind, and with that macOS took the keyboard away from whoever types
        if !atLogin, !updated || !Access.settled, !CommandLine.arguments.contains("--quiet") { show(); unused = true }
        Updates.start { [weak self] in await self?.isEmpty ?? true }
    }

    /// Nothing is typed, chosen or answered on the panel, also when it is closed, and Preview got no copy since yesterday, which would go with iFind: then nobody misses anything when iFind goes for a moment (Updates.swift).
    var isEmpty: Bool {
        get async {
            let copies = (try? FileManager.default.contentsOfDirectory(at: AppDelegate.copies, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] // a folder for each: its date is that of the copying, and a copy has the date of its file
            guard !copies.contains(where: { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { $0.timeIntervalSinceNow > -86_400 } ?? false }) else { return false }
            return (try? await web.evaluateJavaScript("!document.querySelector('#q').value && !document.querySelector('.pill, .chip.on, .spot.on, .ask .read, .ask .answer, .ask .talk')")) as? Bool == true
        }
    }

    func loadPage() { web.load(URLRequest(url: AppDelegate.page)) }

    /// macOS can end the program that draws the page: it needs the memory, or the page broke. WebKit alone loads the page again once, and only when somebody sees it. After that iFind
    /// stayed empty until its next start. Now it comes back each time, and waits longer when that happens again and again.
    private var ended: [Double] = []
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let now = ProcessInfo.processInfo.systemUptime
        ended = ended.filter { now - $0 < 120 } + [now]
        DispatchQueue.main.asyncAfter(deadline: .now() + [0, 2, 10, 30][min(ended.count, 4) - 1]) { [weak self] in self?.loadPage() }
    }

    /// The program that draws for the page: its number, 0 when there is none, nil when this macOS does not tell.
    var drawer: pid_t? { web.responds(to: Selector(("_gpuProcessIdentifier"))) ? web.value(forKey: "_gpuProcessIdentifier") as? pid_t : nil }

    /// WebKit draws in another program than the page, and ends that one when it hangs for 15 seconds, as it can while the Mac starts. The page goes on then and says that it draws, but nothing comes to the
    /// screen any more, also not when it is loaded again: iFind stayed white until its next start. Only a page with a new program draws again. In all other cases WebKit starts the next one
    /// itself: after a crash within 14 ms, and when macOS took the memory of a page that nobody saw, as soon as somebody sees it. So the sign is that there is none, twice in a row, while iFind can be seen.
    private var drew = false, missed = 0
    func seeThatItDraws() {
        guard let drawer else { return }
        if drawer > 0 { (drew, missed) = (true, 0); return }
        guard drew, window.occlusionState.contains(.visible) || E2E.script != nil else { missed = 0; return } // it never drew, or nobody sees it. A test is off the screen
        missed += 1
        guard missed > 1 else { return }
        (drew, missed) = (false, 0)
        let end = Selector(("_killWebContentProcessAndResetState")) // webViewWebContentProcessDidTerminate then loads the page
        if web.responds(to: end) { web.perform(end) }
    }

    var lookWatch: NSKeyValueObservation?
    var fileWatches: [any DispatchSourceFileSystemObject] = []
    var opens = 0 // texts opened in Messages, see openAgain
    var lookingSoon = false, tellingSoon = false
    var drawing: Timer?         // see seeThatItDraws
    var looking: Timer?         // see startDocking

    /// Light and dark, accent, highlight, contrast, date format: iFind changes with them, with no restart.
    /// (Reduce Transparency needs nothing here: the sidebar material turns solid by itself.)
    func followSystemLook() {
        lookWatch = window.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { self?.applyLook() } }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(applyLook), name: NSColor.systemColorsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(applyLook), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applyLook),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        Look.loadAvatarColors { [weak self] in self?.applyLook() }
    }

    @objc func applyLook() {
        web.evaluateJavaScript(Look.script(window.effectiveAppearance))
        dress(web.configuration.userContentController, window.effectiveAppearance)
    }

    /// The look a page starts with, so a reload never shows the one from before.
    func dress(_ controller: WKUserContentController, _ appearance: NSAppearance) {
        controller.removeAllUserScripts()
        let day = String(decoding: json([day]), as: UTF8.self), recent = String(decoding: json(recent), as: UTF8.self)
        for source in [Look.script(appearance), "window.__recent = \(recent); window.__day = \(day); window.__model = \(Ask.offered)", besideScript] + (Insides.allowed ? [] : ["document.documentElement.classList.add('new')"]) + (E2E.script == nil ? [] : ["document.documentElement.classList.add('e2e')"]) {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
    }

    var besideScript: String { "document.documentElement.classList.toggle('beside', \(beside))" }
    /// Beside Messages the search field stands on one line with the field of Messages (mac.css). A hidden window then comes in clear, as with
    /// another size (move): it would still show the other place of the field for a moment.
    func markBeside() {
        shownSize = .zero
        web.evaluateJavaScript(besideScript)
        DispatchQueue.main.async { [self] in dress(web.configuration.userContentController, window.effectiveAppearance) } // a page that is not there yet starts with it
    }

    /// What iFind kept for the start page. A test starts with nothing, or with IFIND_KEPT, and keeps nothing. Says whether there is something new for the page.
    private var remembers = false
    @discardableResult func remember() -> Bool {
        guard !remembers, Insides.allowed else { return false }
        remembers = true
        let kept = E2E.script == nil && !LiveTest.on ? Insides.kept() : ["recent": ChatDB.env["IFIND_KEPT"] ?? ""]
        recent = (try? JSONDecoder().decode([String].self, from: Data((kept["recent"] ?? "").utf8))) ?? []
        day = kept["day"] ?? ""
        return !(recent.isEmpty && day.isEmpty)
    }

    /// macOS refused the texts when iFind started, and with them what iFind kept. Now both are open: the page starts once more with that, before it has any text. Else it would write its empty list over it.
    func remembersNow() -> Bool {
        guard remember() else { return false }
        dress(web.configuration.userContentController, window.effectiveAppearance)
        return true
    }

    func keep() { if E2E.script == nil, !LiveTest.on { Insides.keep(["recent": String(decoding: json(recent), as: UTF8.self), "day": day]) } }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Opening iFind.app again (Finder, Spotlight, Dock) brings the panel up.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !settling, !window.isKeyWindow, CACurrentMediaTime() - started > 6 { show() } // macOS opens it once more, three seconds after "Quit & Reopen", and by then somebody types in Messages
        return false
    }

    func launchedAtLogin() -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func placeCentered() {
        guard let screen = NSScreen.main?.visibleFrame else { return window.center() }
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + screen.height * 0.62 - size.height / 2))
    }

    @objc func show() {
        (mayCome, stands) = (false, false)
        opens += 1 // the second opening of a link (openAgain) would take the keyboard to Messages again
        dismissed = false
        if messagesInFront, attach { dock(auto: false) } else { docked = false }
        if !docked {
            if window.isVisible, beside || window.frame.size != floatFrame.size { putAway() } // it waits behind another app, in its narrow size
            setLayer(beside: false)
            move(to: floatFrame)
        }
        showActive()
        (window as? Panel)?.asked = true
        window.makeKeyAndOrderFront(nil)
        let key = Ask.shared.focus(within: 600) // who went to the browser for a key pastes it there. Hours later somebody wants to search
        if !key { window.makeFirstResponder(web) }
        web.evaluateJavaScript("\(key ? "" : "window.focusSearch?.(); ")window.__wake?.()")
    }

    @objc func hide() {
        guard E2E.script == nil, !closing else { return }
        Access.onTheWay = false
        stands = false
        keepKeyUntil = 0
        closing = true // taking a key panel off the screen says "no longer key", which would close it again
        dismissed = docked
        putAway()
        closing = false
        if !dismissed { dock(auto: true) } // back to its place beside Messages
    }

    @objc func toggle() { unused = false; window.isVisible && window.isKeyWindow ? hide() : show() } // who knows the shortcut has used it

    func windowDidBecomeKey(_ notification: Notification) { if Insides.allowed { Meaning.shared.ahead() } }

    /// Clicking anywhere else puts the floating panel away, like Spotlight. The docked one stays beside Messages.
    func windowDidResignKey(_ notification: Notification) {
        if CACurrentMediaTime() < keepKeyUntil, !Access.asking { return DispatchQueue.main.async { self.window.makeKey() } }
        (window as? Panel)?.asked = false
        if !docked, Access.settled, !settling, !Access.onTheWay, !Access.asking, !unused { hide() }
        if !docked, !Access.settled, !Access.onTheWay, E2E.script == nil { window.level = .normal } // the welcome: a click somewhere else does not send it away, as it would look lost. But other windows may lie over it
    }

    /// You go to give iFind access. From here on small notes stand right at the windows of macOS and say what comes next (Hint.swift), and the welcome steps aside. Without an answer it is back.
    func setOut() {
        (atLogin, stands) = (false, false) // now somebody waits for it
        Access.onTheWay = true
        guard E2E.script == nil else { return }
        if docked { setLayer(beside: beside) }
    }

    /// The way through System Settings. When that window goes away, or you clicked "Later" and not "Quit & Reopen", iFind starts anew: macOS tells a program only at its start that it may read the texts.
    func guide() {
        guard E2E.script == nil else { return }
        if Access.way == "switch" { Hint.shared.show(Hint.first, at: AppDelegate.settingsFrame, found: { [weak self] in self?.stepAside() }, lost: { [weak self] in self?.startAnew() }, isGone: { AppDelegate.settingsGone }) } else { standBySettings() }
    }

    func stepAside() {
        guard !docked else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; window.animator().alphaValue = 0 }) { [weak self] in
            guard let self else { return }
            if Access.onTheWay || Access.panel != nil { window.orderOut(nil) }
            window.alphaValue = 1
        }
    }

    /// Opens iFind again as soon as this one is gone. A test build gets its made-up chats again: without them it would look for the real ones.
    func openAfterwards() { Seal.openAgain() }
    func startAnew() { openAfterwards(); leaving = true; NSApp.terminate(nil) }

    /// "Quit & Reopen" of System Settings: macOS opens iFind again itself, but only after three seconds, and by then you think that it is gone. Not when you quit it, and not when you log out.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Access.onTheWay, !leaving, E2E.script == nil, Seal.quitToReopen { openAfterwards() }
        return .terminateNow
    }

    /// From macOS 27.3 on, when the folder window did not help: the page has the steps, so it stands beside System Settings and moves along. Without room beside it iFind stays where it is.
    private func standBySettings(_ seen: NSRect? = nil) {
        guard Access.onTheWay, !docked, window.isVisible, Access.panel == nil else { return }
        let settings = AppDelegate.settingsFrame()
        if let settings, settings != seen, let screen = AppDelegate.screen(for: settings)?.visibleFrame, let to = AppDelegate.beside(settings, size: window.frame.size, screen: screen) {
            NSAnimationContext.runAnimationGroup { $0.duration = seen == nil ? 0.35 : 0; window.animator().setFrame(NSRect(origin: to, size: window.frame.size), display: true) } // not setFrameOrigin: with a duration the animator does nothing with that
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (seen == nil ? 0.1 : 0.03)) { [weak self] in self?.standBySettings(settings ?? seen) }
    }

    /// macOS started iFind at login, and it may not read the texts: you restarted in the middle of the first steps, or the access is gone. With nothing but the icon in the menu bar it would look lost.
    /// So its page comes and leaves the keyboard to whoever types: once for each time that the access is lost, and not at each login. Beside Messages it can be seen already. When the texts open by themselves, it goes again.
    func comeForAccess() {
        guard mayCome, !docked else { return }
        mayCome = false
        guard !UserDefaults.standard.bool(forKey: "cameForAccess") || E2E.script != nil else { return }
        (stands, unused) = (true, true)
        guard E2E.script == nil else { return }
        UserDefaults.standard.set(true, forKey: "cameForAccess")
        move(to: floatFrame)
        window.level = .normal
        window.orderFrontRegardless()
    }
    private func goAgain() {
        mayCome = false
        guard E2E.script == nil else { return stands = false }
        UserDefaults.standard.removeObject(forKey: "cameForAccess")
        guard stands else { return }
        (stands, unused) = (false, false)
        putAway()
        dock(auto: true)
    }

    // MARK: The first time

    /// You may use iFind now, and press nothing for it: System Settings goes, Messages comes, and iFind goes beside it, slowly enough that you see where. Then a note shows once where iFind lives.
    func firstTime() {
        guard E2E.script == nil, Access.firstEver, !atLogin, !CommandLine.arguments.contains("--quiet") else { return }
        Access.firstEver = false
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.hide()
        settling = true
        show()
        bringMessages()
        goBeside()
    }

    private func goBeside(_ tries: Int = 80) {
        guard tries > 0, window.isVisible, attach else { settling = false; return showHome() } // Messages did not come: iFind stays in the middle until you used it
        guard messagesInFront, let m = chatWindow(messagesWindows()), let screen = AppDelegate.screen(for: m.frame) else {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.goBeside(tries - 1) }
        }
        let (to, beside) = AppDelegate.dockFrame(messages: m.frame, screen: screen.visibleFrame, width: AppDelegate.width)
        guard beside else { settling = false; return showHome() } // no room: it would cover the chat. It stays in the middle until you used it, and macOS asks later if iFind may make room
        window.orderFrontRegardless()
        web.evaluateJavaScript("document.documentElement.classList.add('beside')") // the field takes its lower place on the way, and does not jump there at the end
        NSAnimationContext.runAnimationGroup({
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.55
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            window.animator().setFrame(to, display: true)
        }) { [weak self] in
            guard let self else { return }
            (settling, unused) = (false, false)
            dock(auto: false)
            if !beside { markBeside() }
            takeKeyboard()
            showHome()
        }
    }

    /// Once: a note at the icon in the menu bar. It goes after some seconds, or with a click.
    private func showHome() {
        guard !UserDefaults.standard.bool(forKey: "hinted") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, iconPlace() != nil else { return }
            UserDefaults.standard.set(true, forKey: "hinted")
            Hint.shared.show(.menu, at: { [weak self] in self?.iconPlace() })
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { if Hint.shared.step == .menu { Hint.shared.end() } }
        }
    }

    /// Where the icon stands. nil when macOS hides it, behind the camera of a MacBook or because the bar is full: then the note would point at nothing.
    func iconPlace() -> NSRect? {
        guard let w = statusItem?.button?.window, w.occlusionState.contains(.visible), let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: w.frame.midX, y: w.frame.midY)) }), w.frame.midY > screen.frame.maxY - 60 else { return nil }
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, w.frame.maxX > left.maxX, w.frame.minX < right.minX { return nil }
        return w.frame
    }

    /// The window of System Settings. Its place needs no permission. Which window it is, that is looked up four times a second: the list of all windows takes some milliseconds, and the notes ask at each frame.
    static func settingsFrame() -> NSRect? {
        if CACurrentMediaTime() - settings.looked < 0.25 { return settings.id == 0 ? nil : WindowServer.frame(settings.id).map(flipped) ?? settings.frame }
        settings = (0, .zero, CACurrentMediaTime())
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first else { return nil }
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier, w[kCGWindowLayer as String] as? Int == 0, let b = w[kCGWindowBounds as String] as? NSDictionary, let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 600, r.height > 300 else { continue } // its questions are smaller
            settings = (id, flipped(r), CACurrentMediaTime())
            lastSettings = id
            return settings.frame
        }
        return nil
    }
    /// Closed for good, and not only on another desktop.
    static var settingsGone: Bool { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty || lastSettings != 0 && WindowServer.isGone(lastSettings) }
    private static var lastSettings = CGWindowID(0)
    private static var settings = (id: CGWindowID(0), frame: NSRect.zero, looked: 0.0)

    /// Left of a window, else right of it, at the height of its upper edge. Nil when there is no room.
    static func beside(_ w: NSRect, size: NSSize, screen: NSRect) -> NSPoint? {
        let left = w.minX - 12 - size.width, right = w.maxX + 12
        guard left >= screen.minX || right + size.width <= screen.maxX else { return nil }
        return NSPoint(x: left >= screen.minX ? left : right, y: max(screen.minY, w.maxY - size.height))
    }

    /// The texts are open, or you do not go on: iFind goes back to its place.
    func arrived() {
        guard Access.onTheWay else { return }
        Access.onTheWay = false
        Hint.shared.end()
        if E2E.script == nil, docked { setLayer(beside: beside) }
        takeKeyboard()
    }

    /// macOS takes its panel, or its question, off the screen a moment after the answer, and gives the keyboard to the app that was in front before. iFind takes it back: whoever says yes wants to type now.
    func takeKeyboard() {
        guard E2E.script == nil else { return }
        if docked {
            (window as? Panel)?.asked = true
            window.makeKey()
            window.makeFirstResponder(web)
            web.evaluateJavaScript("window.focusSearch?.()")
        } else { show() }
        keepKeyUntil = CACurrentMediaTime() + 1.5
    }

    /// The texts can be read, for the first time since iFind started, or because of the steps on the page.
    func textsOpen() {
        goAgain()
        let mine = Access.onTheWay || window.isKeyWindow // or somebody types in another app when the question comes
        arrived()
        // Now, and not when all texts are read: by then somebody types already, and the question of macOS takes the keyboard.
        let asks = Access.askForNames { [weak self] yes in
            guard let self else { return }
            web.evaluateJavaScript("window.__wake?.(\(yes))")
            if mine { takeKeyboard() }
            firstTime()
        }
        if !asks { firstTime() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in self?.startAtLogin() } // macOS shows a note of its own for that, and it should not lie over the first minute
    }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        claimHotKey()
    }

    /// ⌥Space. shortcut: fixed hotkey; add a picker if it clashes with another app.
    func claimHotKey() {
        guard hotKey == nil else { return }
        func register(_ options: Int, _ ref: inout EventHotKeyRef?) -> OSStatus {
            RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: OSType(0x46494E44), id: 1),
                                GetApplicationEventTarget(), OptionBits(options), &ref)
        }
        // A normal registration succeeds even when another app owns the key, and then never fires. Only an exclusive
        // one reports that, so try it first, then give it back: iFind does not keep the key from other apps.
        var probe: EventHotKeyRef?
        guard register(kEventHotKeyExclusive, &probe) == noErr else { return }
        UnregisterEventHotKey(probe)
        if register(0, &hotKey) != noErr { hotKey = nil }
    }

    static let hotKeyTaken = "Another app uses ⌥Space. In Messages, press ⌥⌘", reading = "Getting to know your messages"

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "iFind")
        statusItem.button?.toolTip = "iFind"
        statusItem.menu = makeMenu()
        if Access.settled { startAtLogin() }
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "", action: #selector(update), keyEquivalent: "").tag = 3
        let open = menu.addItem(withTitle: "Search Texts", action: #selector(show), keyEquivalent: " ")
        open.keyEquivalentModifierMask = [.option]
        menu.addItem(withTitle: AppDelegate.hotKeyTaken, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: AppDelegate.reading, action: nil, keyEquivalent: "").tag = 1
        menu.addItem(withTitle: "Show Beside Messages", action: #selector(toggleAttach), keyEquivalent: "")
        menu.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        menu.addItem(withTitle: "Update Automatically", action: #selector(toggleUpdates), keyEquivalent: "")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").tag = 2
        menu.addItem(.separator())
        menu.addItem(withTitle: "About iFind", action: #selector(about), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit iFind", action: #selector(quit), keyEquivalent: "q")
        menu.delegate = self
        return menu
    }
    @objc func update() { Updates.now() }
    @objc func toggleUpdates() { Updates.on.toggle() }

    /// Once: start at login, so iFind is there each time Messages opens. The menu turns it off. Only the installed app: a test build must not add itself to Login Items.
    func startAtLogin() {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"), !UserDefaults.standard.bool(forKey: "loginWithMessages") else { return }
        UserDefaults.standard.set(true, forKey: "loginWithMessages")
        try? SMAppService.mainApp.register()
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        if service.status == .enabled { try? service.unregister(); return }
        try? service.register()
        if service.status != .enabled { SMAppService.openSystemSettingsLoginItems() } // somebody turned it off there, and then macOS takes a yes only there
    }

    /// An action of its own: beside AppKit's own one macOS 26 draws a symbol, and then this title alone stands further right than all others.
    @objc func quit() { NSApp.terminate(nil) }

    /// ⌘, opens the menu of the icon in the panel. macOS hides an icon that finds no room in the menu bar, and then nothing else leads to it.
    @objc func openMenu() { statusItem?.menu?.popUp(positioning: nil, at: web.convert(NSPoint(x: 10, y: window.frame.height - 48), from: nil), in: web) }

    /// Which version this is, under which license, and where all that iFind keeps lies on this Mac.
    @objc func about() {
        let center = NSMutableParagraphStyle(); center.alignment = .center; center.paragraphSpacing = 6
        let look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: center]
        let words = NSMutableAttributedString(string: "Search never leaves your Mac.\nWhat iFind keeps of your texts lies in ", attributes: look)
        func link(_ title: String, _ to: String) { words.append(NSAttributedString(string: title, attributes: look.merging([.link: to]) { $1 })) }
        link("this folder", URL(fileURLWithPath: Seal.folder.path).absoluteString)
        words.append(NSAttributedString(string: ".\nFree software, GPL-3.0 license. ", attributes: look))
        link("Source code", AppDelegate.source)
        let before = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: words])
        guard before != .current, let about = NSApp.windows.first(where: { $0.isVisible && $0 != window && $0.styleMask.contains(.closable) }) else { return }
        var closed: NSObjectProtocol?
        closed = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: about, queue: .main) { _ in // else the next letters go to nobody
            closed.map(NotificationCenter.default.removeObserver)
            before?.activate()
        }
    }
    static let source = "https://github.com/jstncg/ifind" // only a click opens it, in the browser

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openMenu), keyEquivalent: ",")
        appMenu.addItem(withTitle: "Close", action: #selector(hide), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit iFind", action: #selector(quit), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Find", action: #selector(focusSearch), keyEquivalent: "f")
        edit.addItem(withTitle: "Search", action: #selector(focusSearch), keyEquivalent: "k")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    /// Messages writes every change into these files, and Contacts and the photos that people share have theirs. iFind looks as soon as one changes, and never by the clock: at rest it does nothing.
    /// The folders tell of a file that was not there: Messages makes its journal when it starts, and a new account in Contacts makes a folder and then a database in it.
    func watchDatabase() {
        fileWatches.forEach { $0.cancel() }
        let ours: [String] = [ChatDB.messagesPath, People.sharedFile.path], there = { (path: String) in access(path, F_OK) == 0 }
        let files: () -> [String] = { (ours + People.files.map(\.path)).flatMap { [$0, $0 + "-wal"] }.filter(there) }
        let folders: () -> Set<String> = {
            let contacts = [ChatDB.addressBookRoot, People.sources] + People.accounts
            return Set(ours.map { ($0 as NSString).deletingLastPathComponent } + contacts.map(\.path).filter(there))
        }
        let now = files(), places = folders()
        fileWatches = (now + Array(places)).compactMap { path in
            let file = Darwin.open(path, O_EVTONLY), folder = places.contains(path)
            guard file >= 0 else { return nil }
            let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: folder ? [.write] : [.write, .extend, .delete, .rename], queue: .main)
            watch.setEventHandler { [weak self, unowned watch] in
                guard let self else { return }
                if folder, files() == now, folders() == places { return } // another file in it, such as a photo
                let look = { self.web.evaluateJavaScript("window.__wake?.()"); Insides.shared.wake(); Meaning.shared.wake() }
                // What came between the change of the files and the new watch would be lost: so it looks once more then.
                if folder || !watch.data.isDisjoint(with: [.delete, .rename]) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.watchDatabase(); look() } }
                guard !lookingSoon else { return } // one text is many writes
                lookingSoon = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.lookingSoon = false; look() }
            }
            watch.setCancelHandler { Darwin.close(file) }
            watch.resume()
            return watch
        }
    }

    /// Somebody can see the window again.
    func windowDidChangeOcclusionState(_ notification: Notification) { if window.occlusionState.contains(.visible) { drawing?.fireDate = Date().addingTimeInterval(3) } }

    @objc func focusSearch() { window.makeFirstResponder(web); web.evaluateJavaScript("window.focusSearch?.()") }

    /// In about 1 of 30 first clicks Messages stops a few texts off: it guesses the height of texts that it never drew. The same link once more, when they are
    /// drawn, lands exactly (9 of 9 on December 22, 2026), and changes nothing when it was right. Not when you did something since, or opened another text.
    func openAgain(_ url: URL, after wait: TimeInterval, last: Bool = false) {
        opens += 1
        let mine = opens, asked = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, opens == mine, AppDelegate.quiet(since: asked) else { return }
            guard messagesInFront else { if !last { openAgain(url, after: 1.5, last: true) }; return } // it still starts
            if LiveTest.on { LiveTest.opened(url.absoluteString, again: true) } else { Outside.open(url) }
        }
    }

    /// You did nothing since then: no key, no click, no scroll. The time that really passed counts, so this may run late.
    static func quiet(since: TimeInterval) -> Bool {
        let last = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        return min(last, LiveTest.quiet) > ProcessInfo.processInfo.systemUptime - since - 0.05
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "open":
            if let link = body["url"] as? String, let url = URL(string: link), ["http", "https"].contains(url.scheme ?? "") || link.hasPrefix("sms://open?message-guid=") {
                if url.scheme == "sms" { Insides.shared.lookSoon() }
                if E2E.script != nil { return } // tests read window.__opened instead
                if docked { giveKeyboardBack() }
                if LiveTest.on { LiveTest.opened(link); bringMessages() } else { Outside.open(url) }
                if url.scheme == "sms" { openAgain(url, after: 1.1) }
                if !docked || !beside { hide() } // over the chat it would cover what was just found
            }
        case "recent":
            guard let list = body["list"] as? [String] else { return }
            recent = Array(list.prefix(5)); day = body["day"] as? String ?? day
            keep()
            dress(web.configuration.userContentController, window.effectiveAppearance) // or a reload of the page would bring back what was removed
        case "copy":
            guard let text = body["text"] as? String else { return }
            E2E.pasteboard.clearContents()
            E2E.pasteboard.setString(text, forType: .string)
        case "ask": // the other half of the switch under the field, see Ask.swift
            Ask.shared.receive(body, from: web)
        case "hide": // esc with nothing typed. Beside Messages iFind stays, and the next letter goes to the chat. ⌥Space and ⌘W close it
            if docked, beside { arrived(); giveKeyboardBack() } else { hide() }
        case "menu": // a right click on a text, a photo, a file, a link or a place. Tests read window.__test.menu() instead
            guard E2E.script == nil, let names = body["names"] as? [String] else { return }
            let menu = NSMenu()
            for (i, name) in names.enumerated() {
                let item = name == "-" ? .separator() : NSMenuItem(title: name, action: #selector(pickFromMenu), keyEquivalent: "")
                (item.target, item.tag) = (self, i)
                menu.addItem(item)
            }
            if !menu.popUp(positioning: nil, at: web.convert(window.mouseLocationOutsideOfEventStream, from: nil), in: web) { web.evaluateJavaScript("window.__picked(-1)") } // it waits here until the menu is closed
        case "drag": // a photo or a document leaves the list: the file itself goes along, under the picture that its card shows
            guard let id = (body["id"] as? NSNumber)?.int64Value, let given = handOut(id) else { return }
            if E2E.script != nil { Outside.last = given.file; return } // a test looks at the file, and no drag starts
            guard NSEvent.pressedMouseButtons & 1 == 1, let event = mouse(.leftMouseDragged, at: window.mouseLocationOutsideOfEventStream) else { return } // you let go already
            let picture = files.thumbnail(id, side: 240).flatMap(NSImage.init(data:)) ?? NSWorkspace.shared.icon(forFile: given.file.path), at = web.convert(event.locationInWindow, from: nil)
            let part = 96 / max(picture.size.width, picture.size.height, 1), size = NSSize(width: picture.size.width * part, height: picture.size.height * part)
            let item = NSDraggingItem(pasteboardWriter: given.item)
            item.setDraggingFrame(NSRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), contents: picture)
            web.beginDraggingSession(with: [item], event: event, source: self)
        case "copyFile":
            guard let id = (body["id"] as? NSNumber)?.int64Value, let given = handOut(id) else { return }
            E2E.pasteboard.clearContents()
            E2E.pasteboard.writeObjects([given.item])
        case "openFile", "revealFile":
            guard let id = (body["id"] as? NSNumber)?.int64Value, let path = ChatDB.attachmentPath(id) else { return }
            let url = URL(fileURLWithPath: path)
            // Never launch programs someone texted: anything that is not a document or media is shown in Finder instead.
            let type = UTType(filenameExtension: url.pathExtension)
            let safe = type.map { t in !t.conforms(to: .svg) && [UTType.image, .audiovisualContent, .pdf].contains { t.conforms(to: $0) } } ?? false // an SVG can carry a script
            guard kind == "openFile", safe, let copy = copied(url) else { return Outside.show(url) }
            if !docked { hide() }
            Outside.open(copy)
        case "settings":
            if body["page"] as? String == "contacts" { return Access.openSettings("Contacts") }
            setOut()
            Access.openSettings()
            guide()
        case "folder":
            let files = body["files"] as? Bool == true
            setOut()
            Access.choose(files ? Access.files : Access.folder) { [weak self] picked in
                if files || !picked { self?.arrived() } // the texts bring iFind back by themselves, when they open
                if picked, !files { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if !Access.open { self?.arrived() } } } // or the page with the other way does
                if files { Insides.shared.lookSoon(); Insides.shared.wake() }
                #if IFIND_TESTS
                self?.web.evaluateJavaScript("window.__panel = \(String(decoding: json(Access.Guide.seen), as: UTF8.self))")
                #endif
                self?.web.evaluateJavaScript("window.__wake?.()")
            }
        case "busy":
            Meaning.pageReads = true
            // macOS gives a page that nobody sees the last place in the line for the processor, and iFind mostly starts unseen. A page whose script the app awaits has the place of one in use. Not longer than 30 seconds after the start, measured on macOS 27.2.
            web.callAsyncJavaScript("await window.__busy", in: nil, in: .page)
        case "ready":
            Meaning.pageReads = false
            applyLook()
            markActive()
            if Access.open { watchDatabase() } // this runs on the main thread, and a file that is still locked may make it wait for the answer to a question
            if Insides.allowed { Insides.shared.wake(); Meaning.shared.wake() }
            #if IFIND_TESTS
            if !ready, let script = E2E.script {
                ready = true
                Task { @MainActor in await E2E(web: web, window: window, script: script).run() }
            }
            #endif
        default:
            break
        }
    }

    /// Preview may not read the folder of Messages, and must not change what is in it. So it gets a copy, beside the store: macOS lets it read the file there that iFind
    /// opens with it. The copies go when iFind ends, and at its next start when it could not. One that somebody changed stays (Seal.clear).
    static let copies = Insides.path.deletingLastPathComponent().appendingPathComponent("copies")
    func applicationWillTerminate(_ notification: Notification) { if Insides.allowed { Seal.clear(AppDelegate.copies.path) } }

    /// What you take out of iFind, by Copy or in a drag. Messages hands out the picture itself under its own type, so any app can take it; a folder in Finder wants a file. That one lies where
    /// other apps may look, unlike everything that iFind keeps, because you give it away. It is still there when iFind ends, and macOS clears that place after three days.
    func handOut(_ id: Int64) -> (file: URL, item: NSPasteboardItem)? {
        var fresh = Array((FileManager.default.temporaryDirectory.path + "/iFind-XXXXXXXX").utf8CString) // a new folder each time, only for you, so nothing that lies there already gets in the way
        guard let path = ChatDB.attachmentPath(id), mkdtemp(&fresh) != nil else { return nil }
        let own = URL(fileURLWithPath: path), file = URL(fileURLWithPath: String(cString: fresh)).appendingPathComponent(own.lastPathComponent)
        guard (try? FileManager.default.copyItem(at: own, to: file)) != nil else { return nil }
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        if let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image) || type.conforms(to: .pdf), let data = try? Data(contentsOf: file) { item.setData(data, forType: .init(type.identifier)) }
        return (file, item)
    }

    @objc func pickFromMenu(_ item: NSMenuItem) { web.evaluateJavaScript("window.__picked(\(item.tag))") }

    func copied(_ url: URL) -> URL? {
        let folder = AppDelegate.copies.appendingPathComponent(url.deletingLastPathComponent().lastPathComponent)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: copy.path) { return copy }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return nil }
        Seal.mark(copy.path)
        return copy
    }

    /// The panel shows this page and never another one. A link goes to the browser through the message "open".
    static let page = URL(string: "ifind://app/mac/index.html")!
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        decisionHandler(url?.scheme == AppDelegate.page.scheme && url?.host() == AppDelegate.page.host() && url?.path() == AppDelegate.page.path() ? .allow : .cancel)
    }
}

Seal.check()
#if !IFIND_TESTS
if !CommandLine.arguments.contains("--prepare"), Home.moveIn() || !Home.alone() { exit(0) } // it was opened in the disk image and goes on in Applications, or iFind runs already
#endif
if CommandLine.arguments.contains("--prepare") { Meaning.prepare(); exit(0) } // a second iFind for this alone, see Meaning.preparing
if Insides.allowed {
    Seal.clear(AppDelegate.copies.path)
}

#if IFIND_TESTS
if !CommandLine.arguments.contains("--prepare") { _ = (ChatDB.messagesPath, ChatDB.addressBookRoot) } // no made-up chats, no start. The helper that prepares the model reads none
if let i = CommandLine.arguments.firstIndex(of: "--move"), i + 2 < CommandLine.arguments.count { // --move FROM TO: as iFind puts itself into Applications, for doors.sh
    exit(Home.move(URL(fileURLWithPath: CommandLine.arguments[i + 1]), to: URL(fileURLWithPath: CommandLine.arguments[i + 2]), mine: { _ in true }, quit: {}) ? 0 : 1)
}
if CommandLine.arguments.contains("--stats") {
    do {
        let (data, s) = try ChatDB.export()
        let f = ISO8601DateFormatter()
        print("messages \(s.rows), kept \(s.kept) text \(s.withText) decoded-from-body \(s.fromAttributedBody) chats \(s.chats) chats-with-names \(s.named)")
        print("first \(s.first.map(f.string) ?? "-") last \(s.last.map(f.string) ?? "-") read-seconds \(String(format: "%.2f", s.seconds)) json-bytes \(data.count)")
        let started = Date()
        let faces = try People.faces()
        let slots = (faces["chats"] as? [String: [Any]] ?? [:]).values
        print("photos \((faces["images"] as? [String] ?? []).count) chats-with-photos \(slots.filter { $0.contains { $0 is Int } }.count) photo-seconds \(String(format: "%.2f", Date().timeIntervalSince(started))) photo-bytes \(json(faces).count)")
        // --index SECONDS: read links, files and photos now, without rest.
        if let i = CommandLine.arguments.firstIndex(of: "--index"), i + 1 < CommandLine.arguments.count {
            let began = Date()
            Insides.shared.readAll(until: began.addingTimeInterval(Double(CommandLine.arguments[i + 1]) ?? 60))
            let read = Date()
            Meaning.shared.readAll(until: read.addingTimeInterval(Double(CommandLine.arguments[i + 1]) ?? 60))
            print("\(Meaning.shared.counts()), in \(String(format: "%.1f", Date().timeIntervalSince(read))) seconds")
            print("read-seconds \(String(format: "%.1f", Date().timeIntervalSince(began)))")
        }
        print("starts at login: \(SMAppService.mainApp.status == .enabled), beside Messages: \(UserDefaults.standard.object(forKey: "attach") as? Bool ?? true)")
        print("insides \(Insides.shared.counts())")
        print("home \(ChatDB.home.path)")
        print("group \(Seal.folder.path)")
        print("model \(Meaning.place.map { "\($0.path) \((try? FileManager.default.attributesOfItem(atPath: $0.path + "/weights/weight.bin")[.systemFileNumber]) ?? "?")" } ?? "in the app")")
        print("prepared \(Meaning.prepared().map { "\($0.key.lastPathComponent) \($0.value ? "ane" : "cpu")" }.sorted().joined(separator: ", "))")
        print(Insides.cloudCounts())
        if let i = CommandLine.arguments.firstIndex(of: "--out"), i + 1 < CommandLine.arguments.count {
            try data.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        }
    } catch {
        print("error: \(error)")
        exit(1)
    }
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(E2E.script == nil ? .accessory : .prohibited) // menu bar only, no Dock icon. A test run never comes to the front.
app.run()

extension AppDelegate: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    /// AppKit kept the end of the press for itself. The page gets it now, far from every card, so that it is no click.
    func draggingSession(_ session: NSDraggingSession, endedAt place: NSPoint, operation: NSDragOperation) {
        if let up = mouse(.leftMouseUp, at: NSPoint(x: -100, y: -100)) { web.mouseUp(with: up) }
    }
    func mouse(_ type: NSEvent.EventType, at place: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        if E2E.script == nil { claimHotKey() } // the other app may have quit
        menu.item(withTitle: "Search Texts")?.keyEquivalent = hotKey == nil ? "" : " "
        menu.item(withTitle: AppDelegate.hotKeyTaken)?.isHidden = hotKey != nil
        // With the option key: how often the row at the top was the one that was opened. Two numbers, and no word of a search (`first` in mac.js).
        let first = ((try? JSONSerialization.jsonObject(with: Data(day.utf8))) as? [String: Any])?["first"] as? [Int] ?? []
        menu.item(withTag: 2)?.title = first.count == 2 ? "The first row was the right one: \(first[0]) of \(first[1])" : ""
        menu.item(withTag: 2)?.isHidden = first.count != 2 || !NSEvent.modifierFlags.contains(.option)
        let left = Insides.allowed ? Insides.shared.left + Meaning.shared.left : 0, reading = menu.item(withTag: 1)
        let room = try? Insides.path.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, full = room.map { $0 < 5_000_000 } ?? false
        reading?.title = full ? "The disk is full. New photos and links wait for room" : "\(AppDelegate.reading): \(left.formatted()) to go"
        reading?.isHidden = left == 0 && !full
        menu.item(withTitle: "Show Beside Messages")?.state = attach ? .on : .off
        menu.item(withTitle: "Open at Login")?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.item(withTitle: "Update Automatically")?.state = Updates.on ? .on : .off
        menu.item(withTitle: "Update Automatically")?.isHidden = !Updates.offered
        menu.item(withTag: 3)?.title = "Update to \(Updates.ready) Now"
        menu.item(withTag: 3)?.isHidden = Updates.ready.isEmpty
    }
}
