// A window that stands in for Messages (or for another app that covers it) in the live tests, so they need no permission,
// show no real chat and mark no text as read. Commands arrive as distributed notifications named after the bundle id:
// move X Y | size W H | bounds ID LEFT TOP RIGHT BOTTOM (the very event that iFind sends to Messages, sent to itself) | glide DX DY SECONDS | minimize | restore | hide | unhide | fullscreen | close | reopen [X Y W H] | late SECONDS (the next time it comes forward, its window comes later) | busy SECONDS (the next "bounds" finds it at work) | screen N | quit
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let id = Bundle.main.bundleIdentifier!
let arg = CommandLine.arguments.dropFirst().compactMap(Double.init)

final class Window: NSWindow {
    // Says when the keyboard comes and goes: the tests check that typing goes where it should.
    override func becomeKey() { super.becomeKey(); say("key") }
    override func resignKey() { super.resignKey(); say("nokey") }
}
func say(_ s: String) { DistributedNotificationCenter.default().postNotificationName(.init(id + ".says"), object: s, userInfo: nil, deliverImmediately: true) }

func make() -> Window {
    let w = Window(contentRect: NSRect(x: arg.count > 1 ? arg[0] : 600, y: arg.count > 1 ? arg[1] : 200, width: arg.count > 3 ? arg[2] : 800, height: arg.count > 3 ? arg[3] : 600),
                   styleMask: [.titled, .resizable, .miniaturizable, .closable], backing: .buffered, defer: false)
    w.title = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? id
    w.isReleasedWhenClosed = false
    w.collectionBehavior = .fullScreenPrimary
    return w
}
var window = make()

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { window.makeKeyAndOrderFront(nil) }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        if !v { DispatchQueue.main.asyncAfter(deadline: .now() + late) { window.makeKeyAndOrderFront(nil) }; late = 0 }
        return true
    }
}
let delegate = Delegate()
app.delegate = delegate

var late = 0.0, busy = 0.0, glide: Timer?, extra: NSWindow?, below: [NSWindow] = [] // below: opened before `extra` and still open
let popover = NSPopover()
DistributedNotificationCenter.default().addObserver(forName: .init(id), object: nil, queue: .main) { n in
    let a = (n.object as? String ?? "").split(separator: " ").map(String.init)
    let v = a.dropFirst().compactMap(Double.init)
    switch a.first {
    case "move": window.setFrameOrigin(NSPoint(x: v[0], y: v[1]))
    case "size": window.setFrame(NSRect(x: window.frame.minX, y: window.frame.minY, width: v[0], height: v[1]), display: true)
    case "glide": // a drag: a new place 120 times a second
        let from = window.frame.origin, start = CACurrentMediaTime()
        glide = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { t in
            let p = min(1, (CACurrentMediaTime() - start) / v[2])
            window.setFrameOrigin(NSPoint(x: (from.x + v[0] * p).rounded(), y: (from.y + v[1] * p).rounded()))
            if p >= 1 { t.invalidate() }
        }
    case "busy": busy = v[0]
    case "bounds":
        Thread.sleep(forTimeInterval: busy); busy = 0
        do {
            _ = try MessagesWindow.event(to: .init(processIdentifier: getpid()), CGWindowID(v[0]), CGRect(x: v[1], y: v[2], width: v[3] - v[1], height: v[4] - v[2])).sendEvent(options: .waitForReply, timeout: 1)
            say("bounded")
        } catch { say("bounds failed: \(error)") }
    // What Messages opens in front of its chat window: popup sheet|alert|popover|settings|photo, and popup close
    case "popup":
        let size = NSRect(x: window.frame.midX - 190, y: window.frame.midY - 177, width: a[1] == "photo" ? 900 : 380, height: a[1] == "photo" ? 700 : 354)
        func small(_ s: NSWindow.StyleMask) -> NSWindow { let w = NSWindow(contentRect: size, styleMask: s, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; return w }
        if a[1] != "close", let e = extra { below.append(e) }
        switch a[1] {
        case "sheet": extra = small([.titled]); window.beginSheet(extra!) { _ in }
        case "alert": let alert = NSAlert(); alert.messageText = "Delete from all your devices?"; alert.informativeText = String(repeating: "This is a test. ", count: 40); alert.accessoryView = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 120)); extra = alert.window; alert.beginSheetModal(for: window) { _ in }
        case "popover": let c = NSViewController(); c.view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 340)); popover.contentViewController = c; popover.show(relativeTo: NSRect(x: 4, y: 200, width: 10, height: 10), of: window.contentView!, preferredEdge: .minX); extra = c.view.window
        case "settings": extra = small([.titled, .closable]); extra!.makeKeyAndOrderFront(nil)
        case "photo": let p = NSPanel(contentRect: size, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false); p.isReleasedWhenClosed = false; extra = p; p.makeKeyAndOrderFront(nil)
        case "chat": extra = small([.titled, .closable, .miniaturizable, .resizable]); extra!.makeKeyAndOrderFront(nil)
        default: for e in [extra].compactMap({ $0 }) + below { if e.isSheet { window.endSheet(e) }; e.orderOut(nil) }; popover.close(); extra = nil; below = []
        }
        say("popup \(extra?.windowNumber ?? 0)")
    case "minimize": window.miniaturize(nil)
    case "restore": window.deminiaturize(nil)
    case "hide": app.hide(nil)
    case "unhide": app.unhide(nil)
    case "fullscreen": window.toggleFullScreen(nil)
    case "close": window.close()
    case "reopen": window = make(); if v.count == 4 { window.setFrame(NSRect(x: v[0], y: v[1], width: v[2], height: v[3]), display: false) }; window.makeKeyAndOrderFront(nil) // another window, as Messages makes one
    case "late": late = v[0]
    case "screen": let s = NSScreen.screens[min(Int(v[0]), NSScreen.screens.count - 1)].visibleFrame; window.setFrameOrigin(NSPoint(x: s.maxX - window.frame.width - 60, y: s.minY + 80))
    case "quit": app.terminate(nil)
    default: break
    }
}
app.run()
