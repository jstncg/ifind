// iFind keeps its width, and the stand-in makes room for it: when its window opens, comes back or comes to another screen, and at no other time.
// Usage: room IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

var s = NSScreen.screens[0].visibleFrame // the screen of the test
let need = 326.0
func rect(_ r: CGRect?) -> String { r.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none" }
var asked: Int { state()["asked"] as? Int ?? -1 }
/// Opens a new window of Messages there (x from the left of the screen), and checks where it ends and that iFind stands beside it in its width.
/// Meanwhile it looks what the screen shows of iFind: it may come only once, at its place.
func opens(_ name: String, _ x: Double, _ w: Double, to: (x: Double, w: Double)? = nil, wide wanted: CGFloat = 320, watch: Double = 0.9, _ act: (() -> Void)? = nil) {
    wide = wanted
    var seen: [CGRect] = [], first = 0.0
    for _ in 0..<4 {
        strangers = []; seen = []
        if act == nil {
            tell("standin", "close", 0.5)
            if !strangers.isEmpty { print("      once more: \(strangers.joined(separator: ", ")) came forward"); bring(standin); continue } // the closed window comes back with it
            tell("standin", "reopen \(s.minX + x) \(s.minY + 60) \(w) 600", 0)
        } else { act!() }
        let began = CACurrentMediaTime()
        while CACurrentMediaTime() < began + watch { if let f = find()?.frame, seen.last != f { seen.append(f); if seen.count == 1 { first = CACurrentMediaTime() - began } }; pause(0.002) }
        if strangers.isEmpty || act != nil { break }
        print("      once more: \(strangers.joined(separator: ", ")) came forward"); bring(standin)
    }
    let m = messages()?.frame ?? .zero, want = to ?? (x, w)
    check("\(name): Messages \(to == nil ? "stays" : "makes room")", abs(m.minX - s.minX - want.x) <= 1 && abs(m.width - want.w) <= 1 && abs(m.height - 600) <= 1, "\(rect(m)), not \(want)")
    expect("\(name): iFind is beside it", "beside")
    check("\(name): iFind comes once, at its place", seen.count == 1, seen.map(rect).joined(separator: ", then ")); print(String(format: "      after %.0f ms", first * 1000))
}
/// You move it yourself.
func moves(_ x: Double, _ w: Double) { tell("standin", "size \(w) 600", 0.2); tell("standin", "move \(s.minX + x) \(s.minY + 60)", 0.5) }
func stays(_ name: String, _ x: Double, _ w: Double) {
    var m = CGRect.zero
    for _ in 0..<4 { m = messages()?.frame ?? .zero; if abs(m.minX - s.minX - x) <= 1 && abs(m.width - w) <= 1 { return check(name, true) }; pause(0.1) }
    check(name, false, rect(m))
}

var strangers: [String] = [] // apps that something else on this Mac brings forward meanwhile
NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
    if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, ![pid(standin), pid(other)].contains(app.processIdentifier) { strangers.append(app.bundleIdentifier ?? "?") }
}
let settings = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/co.ryulabs.ifind.test.standin.plist") // the width of its chat list
try? FileManager.default.removeItem(at: settings) // from a broken run
listen()
let W = s.width, middle = 300.0, big = W - middle - 210 // 300 points on the left and 210 on the right: too little for iFind, but enough for both
bring(standin, 1)
// --- there is room
opens("room on the left", W - 1000, 800); opens("room only on the right", 60, 800)
check("no question so far", asked == 0, "\(asked)")

// --- you say no, or nothing
tell("ifind", "automation no", 0.1)
opens("no room, and you say no", middle, big); check("you were asked once", asked == 1, "\(asked)"); check("iFind is thinner, as before", abs((find()?.frame.width ?? 0) - 294) <= 1, rect(find()?.frame))
opens("the next time", middle, big); check("you are not asked again", asked == 1, "\(asked)")
tell("ifind", "forget", 0.1); tell("ifind", "automation later", 0.1)
opens("you do not answer", middle, big); check("asked", asked == 2, "\(asked)")
opens("the same day", middle, big); check("you are asked once a day", asked == 2, "\(asked)")
tell("ifind", "tomorrow", 0.1); tell("ifind", "automation slow", 0.1); tell("standin", "close", 0.5); tell("standin", "reopen \(s.minX + middle) \(s.minY + 60) \(big) 600", 0.5)
stays("the next day the question is there again: nothing moves yet", middle, big); check("asked again", asked == 3, "\(asked)")
pause(1); stays("a second later you say yes: Messages makes room", need, big); expect("and iFind is beside it", "beside")
tell("ifind", "automation yes", 0.1)

// --- you said yes
opens("no room, more on the left", middle, big, to: (need, big)); opens("no room, more on the right", 210, big, to: (W - need - big, big))
opens("the screen is too small for both", 40, W - 60, to: (need, W - need)); opens("Messages fills the screen", 0, W, to: (need, W - need))
check("no more questions", asked == 3, "\(asked)")
tell("standin", "busy 1.5", 0.1); opens("Messages is still busy with its start", middle, big, to: (need, big), watch: 2.2)

// --- only once
opens("again", middle, big, to: (need, big))
moves(middle, big); stays("you move Messages back: it stays there", middle, big); expect("and iFind is thinner", "beside")
bring(other); bring(standin); stays("another app and back: it stays there", middle, big)
tell("other", "fullscreen", 0.1); bring(other, 1.6); bring(standin, 1.4); stays("a full screen and back: it stays there", middle, big); bring(other, 1.4); tell("other", "fullscreen", 1.6); bring(standin)
stays("and still there", middle, big)
opens("closed and opened again", middle, big, to: (need, big))
moves(middle, big); tell("standin", "minimize", 1.2); opens("out of the Dock", middle, big, to: (need, big)) { tell("standin", "restore", 0) }
moves(middle, big); tell("standin", "hide", 0.6); opens("hidden and shown", middle, big, to: (need, big)) { bring(standin, 0) }

// --- not while you do something
tell("standin", "close", 0.5); bring(other); tell("standin", "move \(s.minX + middle) \(s.minY + 60)", 0.1); tell("standin", "late 0.6", 0.1)
opens("Messages starts slowly, and you type already", middle, big) { bring(standin, 0.2); tell("ifind", "typing 0.2", 0.4) }
pause(2.5); stays("and it stays there when you stop", middle, big)
tell("ifind", "hold", 0.1); opens("you hold the mouse", middle, big); tell("ifind", "let", 0.4); stays("you let go: Messages makes room", need, big); expect("and iFind is beside it", "beside")

// --- the width is yours
opens("room again", W - 1000, 800); tell("ifind", "drag 1 300 -80 0 0.4", 1); let yours = widthNow(); wide = yours
check("you make iFind wider", yours > 370, "\(yours)"); expect("and it stands beside Messages", "beside")
opens("the next time it is as wide", middle, big, to: (Double(yours) + 6, big), wide: yours)
tell("ifind", "doubleclick 1 300", 0.8); wide = 320; expect("a double click on the edge: as wide as the chat list again", "beside")
try! PropertyListSerialization.data(fromPropertyList: ["SidebarPersistedWidth": 360.0], format: .binary, options: 0).write(to: settings)
pause(0.5); expect("you make the chat list wider: iFind stays as it is for now", "beside")
opens("and is as wide the next time", W - 1000, 800, wide: 360)
try? FileManager.default.removeItem(at: settings)

// --- another display: a small one with SECOND="1280 800"
if NSScreen.screens.count > 1 {
    opens("back to its first width", W - 1000, 800)
    s = NSScreen.screens[1].visibleFrame
    let fits = s.width - need, small = min(900, fits), x = (s.width - small) / 2 // the same on both sides, and too little for iFind
    tell("ifind", "hold", 0.1); moves(x, small); stays("you drag Messages to another display: it stays under your hand", x, small)
    tell("ifind", "let", 0.5); stays("you let go: Messages makes room", need, small); expect("and iFind is beside it", "beside")
    moves(x, small); tell("ifind", "let", 0.3); stays("you move it back: it stays there", x, small)
    s = NSScreen.screens[0].visibleFrame; moves(middle, big); stays("you moved it back, so it stays on the next display too", middle, big)
    s = NSScreen.screens[1].visibleFrame
    opens("it opens on the small display", 40, s.width - 80, to: (need, fits)); opens("it fills the small display", 0, s.width, to: (need, fits))
}
finish("room")
