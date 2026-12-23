import AppKit
import Carbon

#if IFIND_TESTS
/// Real mouse and key events for iFind's own window, sent by the live test (mac/e2e/live). Only with IFIND_MESSAGES_APP set, so
/// only beside a stand-in and never beside Messages.
enum LiveTest {
    static let on = ChatDB.env["IFIND_MESSAGES_APP"] != nil
    private static let name = "co.ryulabs.ifind.test.ifind"

    static func start(_ app: AppDelegate) {
        guard on else { return }
        useStandin()
        DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { n in
            let parts = (n.object as? String ?? "").split(separator: " ", maxSplits: 1).map(String.init), rest = parts.count > 1 ? parts[1] : ""
            switch parts.first {
            case "hotkey": app.toggle()
            case "type": for c in rest { key(app.window, String(c), 0) }
            case "key":
                let known: [String: (String, UInt16)] = ["esc": ("\u{1b}", 53), "enter": ("\r", 36), "tab": ("\t", 48), "delete": ("\u{7f}", 51), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126)]
                if let k = known[rest] { key(app.window, k.0, k.1) }
            case "click":
                let v = rest.split(separator: " ").compactMap { Double($0) }
                if v.count == 2 { mouse(app.window, NSPoint(x: v[0], y: app.window.frame.height - v[1])) }
            case "doubleclick": // X Y
                let v = rest.split(separator: " ").compactMap { Double($0) }
                double(app.window, NSPoint(x: v[0], y: app.window.frame.height - v[1]))
            case "typing": busy = CACurrentMediaTime() + (Double(rest) ?? 0) // SECONDS: somebody types, in Messages or anywhere
            case "hold": holds = true // somebody holds the mouse button down
            case "let": holds = false; app.letGo()
            case "drag": // X Y DX DY SECONDS, points from the top left: a real mouse drag, through AppKit's own resizing
                let v = rest.split(separator: " ").compactMap { Double($0) }
                pull(app.window, from: NSPoint(x: v[0], y: app.window.frame.height - v[1]), by: NSSize(width: v[2], height: -v[3]), seconds: v[4])
            case "automation": automation = rest
            case "menu": // what one reads in the menu of the icon, without the gray lines
                let menu = app.statusItem.menu!; app.menuNeedsUpdate(menu)
                say(menu.items.filter { !$0.isHidden && ($0.isSeparatorItem || $0.action != nil) }.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: " "))
            case "shot": if let image = E2E.picture(of: app.window) { E2E.save(image, rest) }; say("shot")
            case "film": // SECONDS FOLDER: what the screen shows of iFind, 60 times a second
                let v = rest.split(separator: " ", maxSplits: 1), end = CACurrentMediaTime() + (Double(v[0]) ?? 1)
                DispatchQueue.global(qos: .userInteractive).async {
                    var frames: [CGImage] = []
                    while CACurrentMediaTime() < end { if let image = E2E.picture(of: app.window) { frames.append(image) }; Thread.sleep(forTimeInterval: 1.0 / 60) }
                    for (i, f) in frames.enumerated() { E2E.save(f, "\(v[1])/\(String(format: "%03d", i)).png") }
                    say("filmed \(frames.count)")
                }
            case "panel": // where the open panel of macOS stands
                guard let p = Access.panel else { return say("no panel") }
                say(String(decoding: json(["at": p.directoryURL?.path ?? "", "button": p.prompt ?? "", "above": p.level.rawValue > app.window.level.rawValue, "active": NSApp.isActive, "visible": p.isVisible,
                                           "frame": [p.frame.minX, p.frame.minY, p.frame.width, p.frame.height]]), as: UTF8.self))
            case "cancel": Access.panel?.cancel(nil) // you close it. AppKit lets no program press its other button
            case "forget": MessagesWindow.forget(); answered = false; AppDelegate.askedForRoom = nil
            case "tomorrow": AppDelegate.askedForRoom = Date(timeIntervalSinceNow: -25 * 3600)
            case "clip": // what somebody copied. iFind says it itself: newer versions of macOS ask on the screen before another program may look there
                let b = E2E.pasteboard, types = b.types ?? [], picture = types.first { $0.rawValue.hasPrefix("public.") && ![.fileURL, .string].contains($0) }.flatMap { b.data(forType: $0) }
                say(String(decoding: json(["text": b.string(forType: .string) ?? "", "file": b.string(forType: .fileURL) ?? "", "types": types.map(\.rawValue), "picture": picture.flatMap(NSImage.init(data:)) != nil]), as: UTF8.self))
            case "js": app.web.evaluateJavaScript(rest) { value, _ in say("\(value ?? "nil")") }
            case "state":
                let w = app.window!
                say(String(decoding: json(["visible": w.isVisible && w.alphaValue > 0, "key": w.isKeyWindow, "docked": app.docked, "id": w.windowNumber, "wants": AppDelegate.width, "dragging": app.drag != nil, "asked": asked,
                                           "frame": [w.frame.minX, w.frame.minY, w.frame.width, w.frame.height]]), as: UTF8.self))
            default: break
            }
        }
    }

    private static var busy = 0.0
    private(set) static var holds = false
    static var quiet: Double { on ? max(0, CACurrentMediaTime() - busy) : .infinity }

    /// What somebody would answer when macOS asks whether iFind may control Messages: yes, no, slow (yes, after a second), or later (closes the question).
    private static var automation = "yes", answered = false, asked = 0 // asked: how often the question was on the screen

    /// The stand-in cannot be asked for, so it gets the very same event by another way, and sends it to itself.
    static func useStandin() {
        guard on else { return }
        MessagesWindow.standinAnswer = { ask in
            if ask, !answered { asked += 1; answered = automation != "later" }
            if automation == "slow" { Thread.sleep(forTimeInterval: 1) }
            return !answered ? OSStatus(errAEEventWouldRequireUserConsent) : automation == "no" ? OSStatus(errAEEventNotPermitted) : noErr
        }
        MessagesWindow.standin = { id, r in
            let done = DispatchSemaphore(value: 0), center = DistributedNotificationCenter.default()
            let watch = center.addObserver(forName: .init("co.ryulabs.ifind.test.standin.says"), object: "bounded", queue: OperationQueue()) { _ in done.signal() }
            center.postNotificationName(.init("co.ryulabs.ifind.test.standin"), object: "bounds \(id) \(r.minX) \(r.minY) \(r.maxX) \(r.maxY)", userInfo: nil, deliverImmediately: true)
            _ = done.wait(timeout: .now() + 3)
            center.removeObserver(watch)
            return noErr
        }
    }

    /// The mouse goes down, moves 120 times a second and goes up. The events go into the app's own queue, where AppKit's tracking takes them.
    private static func pull(_ w: NSWindow, from: NSPoint, by: NSSize, seconds: Double) {
        let start = w.convertPoint(toScreen: from), began = CACurrentMediaTime(), number = w.windowNumber
        func post(_ type: NSEvent.EventType, _ p: NSPoint) {
            // In window points of now: the window changes under the mouse.
            DispatchQueue.main.async { if let e = NSEvent.mouseEvent(with: type, location: w.convertPoint(fromScreen: p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) } }
        }
        post(.leftMouseDown, start)
        var still = 0
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        timer.schedule(deadline: .now() + 0.05, repeating: 1.0 / 120)
        timer.setEventHandler {
            let part = min(1, (CACurrentMediaTime() - began - 0.05) / seconds), p = NSPoint(x: start.x + by.width * part, y: start.y + by.height * part)
            post(.leftMouseDragged, p)
            // The last place for a fifth of a second more: each counts from where the window was a moment before, and on a busy Mac that is long ago.
            if part >= 1 { still += 1; if still > 24 { post(.leftMouseUp, p); timer.cancel() } }
        }
        timer.resume()
        dragging = timer
    }
    private static var dragging: DispatchSourceTimer?

    static func opened(_ link: String, again: Bool = false) { say("\(again ? "again" : "opened") \(link)") }

    private static func say(_ s: String) {
        DistributedNotificationCenter.default().postNotificationName(.init(name + ".says"), object: s, userInfo: nil, deliverImmediately: true)
    }

    private static func key(_ w: NSWindow, _ text: String, _ code: UInt16) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: code > 100 ? [.function, .numericPad] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: w.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) { w.sendEvent(e) }
        }
    }

    /// As a person clicks: nobody gives iFind the keyboard first.
    /// On an edge: the events go into the app's own queue, where AppKit's resizing takes them.
    private static func double(_ w: NSWindow, _ at: NSPoint) {
        for (i, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.06) {
                if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: i / 2 + 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
            }
        }
    }

    private static func mouse(_ w: NSWindow, _ at: NSPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) }
        }
    }
}
#else
/// The released app hears no other program.
enum LiveTest { static let on = false, holds = false, quiet = Double.infinity; static func start(_: AppDelegate) {}; static func opened(_: String, again: Bool = false) {} }
#endif
