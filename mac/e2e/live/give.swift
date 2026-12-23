// What somebody takes out of iFind with the real mouse: the menu of a right click, "Copy", and a photo that is dragged into another app.
// It needs a screen that nobody uses, and the right to move the pointer: Privacy & Security, Accessibility, for the app that starts this test.
// Usage: give IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

if !CGPreflightPostEventAccess() { print("SKIP  this test has no right to move the pointer: nothing is checked"); exit(3) }
func mouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton = .left) { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap) }
func move(_ p: CGPoint, _ type: CGEventType = .mouseMoved, _ seconds: Double = 0.3) {
    let from = CGEvent(source: nil)?.location ?? p, steps = max(1, Int(seconds * 60))
    for i in 1...steps { let t = Double(i) / Double(steps); mouse(type, CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t)); pause(1.0 / 60) }
    pause(0.15)
}
/// The middle of something in the list. It may need a moment to come. Without it the test ends: a click at 0,0 would open the menu of macOS, and all that follows proves nothing.
func middle(_ selector: String) -> CGPoint {
    let end = Date().addingTimeInterval(5); while ask("!!document.querySelector('\(selector)')") != "1", Date() < end { pause(0.2) }
    let v = ask("(r => (r.left + r.width / 2) + ' ' + (r.top + r.height / 2))(document.querySelector('\(selector)').getBoundingClientRect())").split(separator: " ").compactMap { Double($0) }, f = find()?.frame ?? .zero
    guard v.count == 2, f.width > 0 else { check("\(selector) is on the screen", false, heard); finish("give") }
    return CGPoint(x: f.minX + v[0], y: f.minY + v[1])
}
/// The open menu of iFind on the screen.
func menu() -> CGRect? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.first { $0[kCGWindowOwnerPID as String] as? pid_t == findPID && $0[kCGWindowLayer as String] as? Int == 101 }.flatMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! NSDictionary) }
}
func press(_ p: CGPoint) { move(p); mouse(.rightMouseDown, p, .right); pause(0.15); mouse(.rightMouseUp, p, .right); pause(0.6) }
func shot(_ name: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", out + "/\(name).png"]; try? p.run(); p.waitUntilExit() }
/// Chooses a line of the open menu with the arrows and Return, 1 is the first one, and a thin line does not count. Not with a click: on macOS 27.3 the window of a menu is much larger than what one sees of it.
func hit(_ code: CGKeyCode) { for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap); pause(0.05) } }
func choose(_ line: Int) { guard menu() != nil else { return }; for _ in 1...line { hit(125) }; hit(36); pause(0.8) }

/// What lies on the clipboard of the tests, as iFind itself says it.
func clip() -> [String: Any] { heard = ""; tell("ifind", "clip", 0); let end = Date().addingTimeInterval(2); while heard.isEmpty, Date() < end { pause(0.02) }; return (try? JSONSerialization.jsonObject(with: Data(heard.utf8))) as? [String: Any] ?? [:] }

/// A window of another app that takes a file.
final class Taker: NSView {
    static var got: [URL] = [], types: [String] = []
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        Taker.got = s.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []; Taker.types = s.draggingPasteboard.types?.map(\.rawValue) ?? []
        return true
    }
}
NSApplication.shared.setActivationPolicy(.accessory); NSApp.finishLaunching()
let taker = NSPanel(contentRect: NSRect(x: 60, y: 80, width: 220, height: 160), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false), view = Taker()
taker.title = "Takes files"; taker.level = .floating; view.registerForDraggedTypes([.fileURL]); taker.contentView = view; taker.orderFrontRegardless()

let board = NSPasteboard(name: .init("co.ryulabs.ifind.test")), general = NSPasteboard.general.changeCount
listen()
bring(standin); tell("standin", "size 800 600", 0.3); tell("standin", "move 640 240", 0.8); expect("iFind beside Messages", "beside")

// --- a text
_ = ask("window.__test.type('see you soon')"); pause(0.8); board.clearContents(); links = []
press(middle(".hit[data-i=\"1\"] .bubble"))
check("a right click on a text opens a menu of the app", menu() != nil); shot("menu-text")
check("with the words of Messages", ask("window.__test.menu()") == "Show in Conversation,-,Copy", heard)
choose(2)
check("the menu is closed", menu() == nil)
let copied = clip()["text"] as? String; check("Copy: the text is there", copied?.isEmpty == false && copied == ask("window.__test.rows()[1].text"), "\(copied ?? "nothing") / \(heard)")
check("and nothing was opened", links.isEmpty, "\(links)")
check("the keyboard stayed in Messages", typing() == pid(standin), "\(typing())")
press(middle(".hit[data-i=\"2\"] .bubble")); links = []
move(CGPoint(x: 700, y: 500)); mouse(.leftMouseDown, CGPoint(x: 700, y: 500)); mouse(.leftMouseUp, CGPoint(x: 700, y: 500)); pause(0.5)
check("a click beside the menu closes it, and nothing happens", menu() == nil && links.isEmpty, "\(links)")
press(middle(".hit[data-i=\"0\"] .bubble")); choose(1)
check("Show in Conversation opens that text in Messages", links.count == 1, "\(links)")
links = []; let chosen = ask("[...document.querySelectorAll('.sel')].map(e => e.dataset.i).join()")
press(middle(".hit[data-i=\"2\"] .bubble")); check("the text is marked while its menu is open", ask("[...document.querySelectorAll('.sel')].map(e => e.dataset.i).join()") == "2", heard)
hit(53); pause(0.6)
check("Escape closes the menu, and the open text is the chosen one again", menu() == nil && links.isEmpty && ask("[...document.querySelectorAll('.sel')].map(e => e.dataset.i).join()") == chosen, "\(heard), before \(chosen)")

// --- a photo: Copy, and a drag
_ = ask("window.__test.tabs('photos')"); pause(1.5); board.clearContents()
let photo = "[data-i=\"0\"] img", name = ask("window.__test.rows()[0].file")
press(middle(photo)); shot("menu-photo")
check("a right click on a photo has its own words", ask("window.__test.menu()") == "Show in Conversation,-,Open,Copy,Show in Finder", heard)
choose(3)
let taken = clip(), file = (taken["file"] as? String).flatMap(URL.init(string:))
check("Copy: the file itself is there", file?.lastPathComponent.hasSuffix((name as NSString).lastPathComponent) == true && (file.flatMap { try? Data(contentsOf: $0) }?.count ?? 0) > 1000, "\(file?.path ?? "none"), \(name)")
check("and the picture, for an app that takes no files", taken["picture"] as? Bool == true, "\(taken["types"] ?? "nothing")")
links = []
let from = middle(photo), to = CGPoint(x: taker.frame.midX, y: top - taker.frame.midY)
move(from); mouse(.leftMouseDown, from); pause(0.1); move(CGPoint(x: from.x + 12, y: from.y + 6), .leftMouseDragged, 0.2); move(to, .leftMouseDragged, 0.8); shot("drag"); mouse(.leftMouseUp, to); pause(1)
check("a photo dragged into another app arrives as the file itself", Taker.got.first?.lastPathComponent.hasSuffix((name as NSString).lastPathComponent) == true, "\(Taker.got.map(\.path)) \(Taker.types)")
check("and is as large as the one that was sent", Taker.got.first.flatMap { try? Data(contentsOf: $0) } == file.flatMap { try? Data(contentsOf: $0) } && !Taker.got.isEmpty)
check("the drag opened nothing", links.isEmpty, "\(links)")
move(middle("[data-i=\"1\"] img")); check("after the drag the next photo answers the pointer", ask("[...document.querySelectorAll('.over')].map(e => e.dataset.i ?? '').join()").contains("1"), heard)
check("the clipboard of this Mac was left alone", NSPasteboard.general.changeCount == general)
kill(findPID, SIGTERM); pause(1.5)
check("iFind ended: what was copied and what was dragged are still there", kill(findPID, 0) != 0 && [file, Taker.got.first].allSatisfy { ($0.flatMap { try? Data(contentsOf: $0) }?.count ?? 0) > 1000 })
check("and somebody can change them", [file, Taker.got.first].allSatisfy { $0.map { FileManager.default.isWritableFile(atPath: $0.path) } ?? false })
finish("give")
