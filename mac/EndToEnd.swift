import AppKit
import WebKit

#if IFIND_TESTS
/// Scripted end-to-end run: `iFind --e2e steps.json --out DIR` drives the real page and writes PNG stills + report.json.
@MainActor
struct E2E {
    static let args = CommandLine.arguments
    /// So many times longer may a wait take, on a slow Mac such as the virtual one of GitHub. It ends as soon as what it waits for is there, so a fast one does not notice.
    static let patience = Double(ChatDB.env["IFIND_PATIENCE"] ?? "") ?? 1
    static let script: String? = args.firstIndex(of: "--e2e").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    static let pasteboard = script == nil && !LiveTest.on ? NSPasteboard.general : NSPasteboard(name: .init("co.ryulabs.ifind.test" + (LiveTest.on ? "" : ".\(getpid())"))) // a test leaves the clipboard alone, and that of a test beside it
    /// The place of a program in the line for the processor: 4 is the last one, and a page in use has 47.
    static func pace(of program: pid_t) -> Int {
        var threads = [UInt64](repeating: 0, count: 256), about = proc_threadinfo()
        let bytes = proc_pidinfo(program, PROC_PIDLISTTHREADS, 0, &threads, Int32(threads.count * 8))
        return threads.prefix(max(0, Int(bytes) / 8)).map { proc_pidinfo(program, PROC_PIDTHREADINFO, $0, &about, Int32(MemoryLayout<proc_threadinfo>.size)) > 0 ? Int(about.pth_curpri) : 0 }.max() ?? 0
    }
    static let out: String = args.firstIndex(of: "--out").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "e2e-out"

    let web: WKWebView
    let window: NSWindow
    let script: String

    /// The window as the screen shows it, with its sidebar material. An app may always capture its own window.
    static func picture(of window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let call = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(call, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue()
    }

    static func save(_ image: CGImage, _ path: String) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }

    func eval(_ js: String) async -> Any? {
        try? await web.evaluateJavaScript("(() => { return (\(js)); })()")
    }

    func run() async {
        var results: [[String: Any]] = []
        var failed = 0
        try? FileManager.default.createDirectory(atPath: E2E.out, withIntermediateDirectories: true)
        guard let data = FileManager.default.contents(atPath: script),
              let steps = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            print("e2e: cannot read \(script)")
            exit(2)
        }
        for step in steps {
            if let text = step["type"] as? String { _ = await eval("window.__test.type(\(String(reflecting: text)))") }
            if let key = step["key"] as? String { _ = await eval("window.__test.key(\(String(reflecting: key)))") }
            if let js = step["js"] as? String { _ = await eval(js) }
            if let sql = step["sql"] as? String {
                guard ChatDB.env["IFIND_CHAT_DB"] != nil else { print("e2e: sql step needs a fixture"); exit(2) }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
                let why = Pipe(); p.standardError = why
                // iFind may be reading at this moment, and on a very busy Mac that takes more than five seconds. Some versions of sqlite3 (3.52, 3.53) go on after a write that failed, so only the first text was missing, and nobody heard of it.
                p.arguments = ["-cmd", ".timeout 60000", ChatDB.messagesPath, sql]
                let code = await withCheckedContinuation { (end: CheckedContinuation<Int32, Never>) in // the main thread goes on meanwhile: who reads the texts may need it before the file is free
                    p.terminationHandler = { end.resume(returning: $0.terminationStatus) }
                    do { try p.run() } catch { end.resume(returning: -1) }
                }
                guard code == 0 else { print("FAIL  a step could not write its texts: \(String(decoding: why.fileHandleForReading.availableData, as: UTF8.self).prefix(300)) in \(sql.suffix(300))"); exit(2) }
            }
            if let hand = step["hand"] as? String { Ask.shared.hand(hand) } // in the password field of Ask: "paste", "return" or "escape"
            if step["browse"] != nil { let limit = Date().addingTimeInterval(10 * E2E.patience); while Outside.last == nil, Date() < limit { try? await Task.sleep(nanoseconds: 100_000_000) } } // the program that signs in still starts
            if let more = step["browse"] as? String, let page = Outside.last { // the browser of the reader, who says yes there. more: what the made-up OpenAI plays
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                p.arguments = ["-sL", "-o", E2E.out + "/browser.html", page.absoluteString + more]
                try? p.run()
            }
            if let name = step["menu"] as? String, let app = NSApp.delegate as? AppDelegate { // picks this one in the menu of the icon, and tells the page what stands there then
                let menu = app.makeMenu()
                app.menuNeedsUpdate(menu)
                if let i = menu.items.firstIndex(where: { $0.title == name && !$0.isHidden }) { menu.performActionForItem(at: i); app.menuNeedsUpdate(menu) }
                let empty = await app.isEmpty // may iFind go for a moment now?
                _ = await eval("(window.__empty = \(empty), window.__menu = \(String(decoding: json(menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map { ($0.state == .on ? "✓ " : "") + $0.title }), as: UTF8.self)))")
            }
            if step["readAll"] != nil { await Task.detached { Insides.shared.readAll(until: Date().addingTimeInterval(300)); Meaning.shared.readAll(until: Date().addingTimeInterval(300)) }.value; _ = await eval("window.__wake()") }
            if let away = step["away"] as? Bool { (NSApp.delegate as? AppDelegate)?.showActive(!away) }
            if let beside = step["beside"] as? Bool, let app = NSApp.delegate as? AppDelegate { app.beside = beside; app.markBeside() }
            // What the tracking area tells: the pointer is at [x, y], from the top left, or it left: []
            if let p = step["point"] as? [Double], let pointer = web.trackingAreas.compactMap({ $0.owner as? Pointer }).first {
                let e = NSEvent.mouseEvent(with: .mouseMoved, location: p.count == 2 ? NSPoint(x: p[0], y: window.frame.height - p[1]) : .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                if p.count == 2 { pointer.moved(e) } else { pointer.exited(e) }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if let look = step["appearance"] as? String { NSApp.appearance = NSAppearance(named: NSAppearance.Name(rawValue: look)) }
            if step["width"] != nil || step["height"] != nil {
                let old = window.frame.size
                window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: step["width"] as? Double ?? old.width, height: step["height"] as? Double ?? old.height)), display: true)
            }
            if let seconds = step["sleep"] as? Double { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
            if let cond = step["wait"] as? String {
                let limit = Date().addingTimeInterval((step["timeout"] as? Double ?? 8) * E2E.patience)
                while Date() < limit, (await eval(cond) as? Bool) != true { try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            if let expr = step["expect"] as? String {
                let ok = (await eval(expr) as? Bool) == true
                let detail = await eval(step["detail"] as? String ?? "window.__test.summary()")
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? expr, "ok": ok, "detail": detail ?? NSNull()])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? expr)")
            }
            if step["allow"] != nil { // the test database appears, as the real one does when iFind gets access
                let link = URL(fileURLWithPath: ChatDB.messagesPath).deletingLastPathComponent()
                try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: link.deletingLastPathComponent())
            }
            if let seconds = step["hang"] as? Double, let drawer = (NSApp.delegate as? AppDelegate)?.drawer, drawer > 0 { // the program that draws for the page stands still for so long
                kill(drawer, SIGSTOP)
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { kill(drawer, SIGCONT) }
            }
            if let least = step["drawn"] as? Int { // how many colors the window itself has, off the screen: it can be empty, although its page says that all is well
                let look = { (E2E.picture(of: window)?.dataProvider?.data as Data?)?.withUnsafeBytes { Set($0.bindMemory(to: UInt32.self)).count } ?? 0 }, limit = Date().addingTimeInterval(2 * E2E.patience)
                var colors = look()
                while colors < least, Date() < limit { try? await Task.sleep(nanoseconds: 100_000_000); colors = look() } // the page is ready a moment before the window shows it
                let ok = colors >= least
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? "drawn", "ok": ok, "detail": colors])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? "drawn")")
            }
            if let least = step["pace"] as? Int {
                let pace = (web.value(forKey: "_webProcessIdentifier") as? pid_t).map(E2E.pace) ?? 0, ok = pace >= least
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? "pace", "ok": ok, "detail": pace])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? "pace")")
            }
            if let want = step["pasteboard"] as? String {
                let ok = E2E.pasteboard.string(forType: .string)?.contains(want) == true
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? want, "ok": ok, "detail": ""])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? want)")
            }
            if let want = step["taken"] as? String { // a file that was copied: the picture itself lies there under its type, and its file where other apps may look
                let board = E2E.pasteboard, file = board.string(forType: .fileURL).flatMap(URL.init(string:)), data = board.data(forType: .init(want))
                let ok = data != nil && file.flatMap { try? Data(contentsOf: $0) } == data && file?.path.contains("Group Containers") == false
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? want, "ok": ok, "detail": "\(board.types?.map(\.rawValue) ?? []) \(file?.path ?? "no file")"])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? want)")
            }
            if let want = step["questions"] as? Int { // how often macOS would have asked about Contacts
                let ok = Access.questions == want
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? "questions", "ok": ok, "detail": Access.questions])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? "questions")")
            }
            if let want = step["came"] as? Bool, let app = NSApp.delegate as? AppDelegate { // started at login: does it ask for its window now? A test shows none
                let ok = app.stands == want
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? "came", "ok": ok, "detail": ""])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? "came")")
            }
            if let want = step["opened"] as? String { // the file that Preview would get, an address, or "" for nothing
                let got = Outside.last, ok = want.isEmpty || want.contains(":") ? got?.absoluteString ?? "" == want : got?.lastPathComponent.hasSuffix(want) == true && got.map { FileManager.default.isReadableFile(atPath: $0.path) } == true
                if !ok { failed += 1 }
                results.append(["name": step["name"] ?? want, "ok": ok, "detail": got?.absoluteString ?? "nothing"])
                print("\(ok ? "PASS" : "FAIL")  \(step["name"] ?? want)")
            }
            // The real window with its sidebar material, on screen for a moment.
            if let name = step["window"] as? String {
                let screen = NSScreen.screens[min(step["screen"] as? Int ?? 0, NSScreen.screens.count - 1)].frame
                window.setFrame(NSRect(x: screen.minX + 80, y: screen.minY + 120, width: step["w"] as? Double ?? window.frame.width, height: step["h"] as? Double ?? window.frame.height), display: true)
                window.orderFrontRegardless()
                try? await Task.sleep(nanoseconds: 900_000_000)
                E2E.picture(of: window).map { E2E.save($0, E2E.out + "/\(name).png") }
                window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            }
            if let name = step["note"] as? String, let note = Hint.still(name) { // a note of the first start, off the screen
                note.setFrameOrigin(NSPoint(x: -20000, y: -20000)); note.orderFrontRegardless()
                try? await Task.sleep(nanoseconds: 300_000_000)
                E2E.picture(of: note).map { E2E.save($0, E2E.out + "/note-\(name).png") }
                note.orderOut(nil)
            }
            if step["home"] != nil {
                for line in Home.check(in: E2E.out) {
                    let ok = line.hasPrefix("ok")
                    if !ok { failed += 1 }
                    results.append(["name": line, "ok": ok, "detail": ""])
                    print("\(ok ? "PASS" : "FAIL")  \(line.dropFirst(4))")
                }
            }
            if let file = step["places"] as? String, let data = FileManager.default.contents(atPath: file), let cases = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for line in Hint.places(cases, to: E2E.out) {
                    let ok = line.hasPrefix("ok")
                    if !ok { failed += 1 }
                    results.append(["name": line, "ok": ok, "detail": ""])
                    print("\(ok ? "PASS" : "FAIL")  \(line.dropFirst(4))")
                }
            }
            if let name = step["shot"] as? String {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let image = try? await web.takeSnapshot(configuration: nil),
                   let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: E2E.out).appendingPathComponent("\(name).png"))
                }
            }
        }
        let report: [String: Any] = ["passed": results.count - failed, "failed": failed, "results": results]
        try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: E2E.out).appendingPathComponent("report.json"))
        print("e2e: \(results.count - failed) passed, \(failed) failed")
        E2E.pasteboard.releaseGlobally()
        exit(failed == 0 ? 0 : 1)
    }
}
#else
/// The released app has no scripts: they read and write whatever they are told.
enum E2E { static let script: String? = nil, pasteboard = NSPasteboard.general }
#endif
