// Moves the real pointer over iFind and clicks, while the keyboard stays in the stand-in for Messages: what lies under the pointer has to answer.
// It needs a screen that nobody uses, and the right to move the pointer: Privacy & Security, Accessibility, for the app that starts this test.
// Usage: pointer IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

if !CGPreflightPostEventAccess() { print("SKIP  this test has no right to move the pointer: nothing is checked"); exit(3) }
func mouse(_ type: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap) }
/// As a hand does: 120 small steps in a second.
func move(_ p: CGPoint, _ seconds: Double = 0.2) {
    let from = CGEvent(source: nil)?.location ?? p, steps = max(1, Int(seconds * 120))
    for i in 1...steps { let t = Double(i) / Double(steps), q = CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t); mouse(.mouseMoved, q); pause(1.0 / 120) }
    pause(0.15)
}
/// The middle of a thing in the page, on the screen.
func middle(_ selector: String) -> CGPoint {
    let v = ask("(r => (r.left + r.width / 2) + ' ' + (r.top + r.height / 2))(document.querySelector('\(selector)').getBoundingClientRect())").split(separator: " ").compactMap { Double($0) }, f = find()?.frame ?? .zero
    return v.count == 2 ? CGPoint(x: f.minX + v[0], y: f.minY + v[1]) : .zero
}
let over = "[...document.querySelectorAll('.over')].map(e => e.dataset.i ?? e.className.split(' ')[0]).join()"
func answers(_ name: String, _ want: String) { let got = ask("(\(over)) || 'nothing'"); check(name, got == want, "\(got), wanted \(want)") }

listen()
bring(standin); tell("standin", "size 800 600", 0.3); tell("standin", "move 640 240", 0.8); expect("iFind beside Messages", "beside")
let away = messages().map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero
_ = ask("window.__test.type('see you soon')"); pause(0.8); move(away)
answers("the pointer is over Messages: nothing in iFind answers", "nothing")
for i in 0...2 { move(middle(".hit[data-i=\"\(i)\"] .bubble")); answers("the pointer is on text \(i + 1), the keyboard in Messages: that one answers", "\(i)") }
check("iFind did not take the keyboard for it", state()["key"] as? Bool == false, heard)
_ = ask("(() => { const real = window.__point; window.__told = 0; window.__point = (...a) => { window.__told++; real(...a); }; })()")
let began = CACurrentMediaTime(); move(middle(".hit[data-i=\"0\"]"), 1); let told = Int(ask("window.__told")) ?? -1, took = CACurrentMediaTime() - began
check("the page hears it once per frame at most", told > 5 && Double(told) <= took * 61, "\(told) times in \(took) s")
move(away); answers("the pointer leaves: nothing answers", "nothing")

// --- a press and a click
move(middle(".hit[data-i=\"1\"] .bubble")); links = []; standinKey = false
let first = middle(".hit[data-i=\"1\"] .bubble"); mouse(.leftMouseDown, first); pause(0.15)
check("the mouse goes down: that text is chosen at once, and not open yet", ask("[...document.querySelectorAll('.sel')].map(e => e.dataset.i).join()") == "1" && links.isEmpty, "\(heard) \(links)")
mouse(.leftMouseUp, first); pause(0.8)
check("the mouse goes up: it opens", links.count == 1, "\(links)")
check("and the keyboard is in Messages", standinKey && state()["key"] as? Bool == false, "\(standinKey) \(heard)")
move(middle(".hit[data-i=\"2\"] .bubble")); answers("after the click the next text still answers", "2")
let third = middle(".hit[data-i=\"2\"] .bubble"); links = []
mouse(.leftMouseDown, third)
for i in 1...10 { mouse(.leftMouseDragged, CGPoint(x: third.x + (away.x - third.x) * Double(i) / 10, y: third.y)); pause(0.02) }
mouse(.leftMouseUp, CGPoint(x: away.x, y: third.y)); pause(0.5)
check("pressed, and let go somewhere else: nothing opens, and the open text is the chosen one", ask("[...document.querySelectorAll('.sel')].map(e => e.dataset.i).join()") == "1" && links.isEmpty, "\(heard) \(links)")

// --- the x of a recent search
_ = ask("(window.__test.setRecent(['one', 'two', 'three']), window.__test.type(''))"); pause(0.4); move(away)
move(middle(".row[data-i=\"1\"]")); answers("a recent search answers", "1")
check("and shows its x", ask("getComputedStyle(document.querySelector('.row[data-i=\"1\"] .drop')).opacity") != "0", heard)
move(middle(".row[data-i=\"1\"] .drop")); answers("the x answers, and its row", "drop,1")

// --- another window over iFind
bring(other); let lid = windows().first { $0.pid == pid(other) }, here = middle(".row[data-i=\"0\"]")
check("the other app covers iFind", lid.map { $0.frame.contains(here) } ?? false, "\(String(describing: lid?.frame)) \(here)")
move(CGPoint(x: here.x, y: here.y + 60)); move(here); answers("another window lies over iFind: nothing answers", "nothing")
bring(standin); move(away); move(middle(".row[data-i=\"0\"]")); answers("iFind is in front again, and answers", "0")
finish("pointer")
