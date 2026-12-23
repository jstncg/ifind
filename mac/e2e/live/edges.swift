// Drags the edges of iFind beside the stand-in, with real mouse events, and checks what both windows do.
// Usage: edges IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

/// Presses at a point of iFind's window (from its top left; negative: from the right or the bottom), moves by dx, dy and lets go.
/// Meanwhile it samples how far the two windows are from belonging together: 6 apart, same top and bottom.
func pull(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double, seconds: Double = 0.7) -> (worst: Double, inPlace: Double) {
    guard let f = find()?.frame else { return (999, 0) }
    tell("ifind", "drag \(x < 0 ? f.width + x : x) \(y < 0 ? f.height + y : y) \(dx) \(dy) \(seconds)", 0)
    var worst = 0.0, good = 0, seen = 0
    let end = CACurrentMediaTime() + seconds + 0.25, p = pid(standin)
    while CACurrentMediaTime() < end {
        let all = windows()
        if let f = all.first(where: { $0.pid == findPID })?.frame, let m = all.first(where: { $0.pid == p })?.frame {
            let gap = f.midX < m.midX ? m.minX - f.maxX : f.minX - m.maxX, off = max(abs(gap - 6), abs(f.minY - m.minY), abs(f.maxY - m.maxY))
            seen += 1; if off <= 1 { good += 1 }; worst = max(worst, off)
        }
        pause(0.001)
    }
    pause(0.5)
    return (worst, Double(good) / Double(max(seen, 1)))
}
func rect(_ r: CGRect?) -> String { r.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none" }
/// The change of both windows, left, top, right and bottom edge, in points.
func edges(_ name: String, _ x: Double, _ y: Double, _ dx: Double, _ dy: Double, find wantF: [Double], messages wantM: [Double]) {
    guard let f0 = find()?.frame, let m0 = messages()?.frame else { return check(name, false, "no window") }
    let (worst, good) = pull(x, y, dx, dy)
    guard let f = find()?.frame, let m = messages()?.frame else { return check(name, false, "a window is gone") }
    func moved(_ a: CGRect, _ b: CGRect) -> [Double] { [b.minX - a.minX, b.minY - a.minY, b.maxX - a.maxX, b.maxY - a.maxY] }
    let gotF = moved(f0, f), gotM = moved(m0, m), ok = zip(gotF + gotM, wantF + wantM).allSatisfy { abs($0 - $1) <= 2 }
    check(name, ok, "iFind \(rect(f0)) to \(rect(f)), Messages \(rect(m0)) to \(rect(m))")
    print(String(format: "      on the way: at most %.0f points apart, together in %.0f%% of the samples", worst, good * 100))
    wide = f.width
    expect("\(name): and they are together after it", "beside")
}

listen()
bring(standin); tell("standin", "size 800 600", 0.3); tell("standin", "move 640 240", 0.8); expect("iFind beside Messages", "beside")
edges("the outer edge: only iFind gets wider", 1, 300, -100, 0, find: [-100, 0, 0, 0], messages: [0, 0, 0, 0])
edges("the edge between the two, to the left: iFind thinner, Messages comes along in its size", -1, 300, -150, 0, find: [0, 0, -150, 0], messages: [-150, 0, -150, 0])
edges("and to the right: iFind wider, Messages goes along", -1, 300, 120, 0, find: [0, 0, 120, 0], messages: [120, 0, 120, 0])
edges("the bottom edge: both get taller", 150, -1, 0, 90, find: [0, 0, 0, 90], messages: [0, 0, 0, 90])
edges("the top edge: both get lower", 150, 1, 0, 70, find: [0, 70, 0, 0], messages: [0, 70, 0, 0])
edges("a corner: wider and taller", 8, -8, -40, 50, find: [-40, 0, 0, 50], messages: [0, 0, 0, 50])
edges("the top edge up: both get taller", 150, 1, 0, -60, find: [0, -60, 0, 0], messages: [0, -60, 0, 0])

// --- the limits
tell("standin", "size 800 600", 0.3); tell("standin", "move 640 240", 0.6)
_ = pull(-1, 300, -400, 0); wide = widthNow()
check("much too thin: iFind stops at 250", abs(wide - 250) <= 1, rect(find()?.frame)); expect("and is beside Messages", "beside")
_ = pull(1, 300, -600, 0); wide = widthNow()
check("much too wide: iFind stops at 500, or at the end of the screen", abs(wide - 500) <= 1 || find()!.frame.minX <= 1, rect(find()?.frame)); expect("and is beside Messages", "beside")
let edge = NSScreen.screens[0].visibleFrame.maxX
_ = pull(-1, 300, -300, 0); wide = widthNow()
tell("standin", "move \(edge - 860) 240", 0.6); let m1 = messages()!.frame
_ = pull(-1, 300, 200, 0); wide = widthNow(); let m2 = messages()!.frame
check("at the end of the screen Messages gets narrower", abs(m2.maxX - edge) <= 1 && m2.width < m1.width - 100 && m2.width >= 480, "\(rect(m1)) to \(rect(m2))"); expect("and iFind is beside it", "beside")
_ = pull(-1, 300, 900, 0); wide = widthNow(); let m3 = messages()!.frame
check("but not below 480, and it stays on the screen", m3.width >= 479 && m3.maxX <= edge + 1, rect(m3)); expect("and iFind is beside it", "beside")
_ = pull(150, -1, 0, -900); check("iFind and Messages stop at 360 high", abs((find()?.frame.height ?? 0) - 360) <= 1, rect(find()?.frame)); expect("both", "beside")

// --- after a drag it goes on as before
tell("standin", "size 800 600", 0.3); tell("standin", "move 700 240", 0.8); expect("Messages moves: iFind comes along in the width you gave it", "beside")
let kept = wide
_ = pull(-1, 300, 330 - kept, 0); wide = widthNow()
tell("standin", "size 1150 600", 0.3); tell("standin", "move 300 240", 0.8); expect("less room on both sides: iFind gets thinner there", "beside")
check("294 of its 330 points", abs((find()?.frame.width ?? 0) - 294) <= 1, rect(find()?.frame))
tell("standin", "size 800 600", 0.3); tell("standin", "move 640 240", 0.8); expect("room again: its own width again", "beside")
check("the width you gave it is still there", abs((find()?.frame.width ?? 0) - wide) <= 1, "\(rect(find()?.frame)), wants \(wide)")
tell("standin", "move 60 240", 0.8); expect("on the right of Messages", "beside")
edges("there the inner edge is the left one", 1, 300, 60, 0, find: [60, 0, 0, 0], messages: [60, 0, 60, 0])
edges("and the outer edge is the right one", -1, 300, 80, 0, find: [0, 0, 80, 0], messages: [0, 0, 0, 0])

// --- it stays on its side
tell("standin", "move 640 240", 0.8); _ = pull(1, 300, Double(widthNow()) - 340, 0); wide = widthNow()
tell("standin", "move 300 240", 0.8); expect("294 points on the left: iFind is on the right", "beside")
_ = pull(-1, 300, -60, 0); wide = widthNow()
check("made thinner there, it stays on the right, though it would fit on the left now", find()!.frame.minX > messages()!.frame.maxX && abs(wide - 280) <= 2, "\(rect(find()?.frame)) \(rect(messages()?.frame))")
tell("standin", "glide 4 0 0.2", 0.8); expect("until Messages moves", "beside")

// --- you answer the question of macOS
tell("standin", "move 640 240", 0.8); tell("ifind", "automation no", 0.1); tell("ifind", "forget", 0.1)
let before = (find()!.frame, messages()!.frame)
_ = pull(150, -1, 0, 80); _ = pull(150, -1, 0, 80)
check("no: the height stays that of Messages", close(find()!.frame, before.0) && close(messages()!.frame, before.1), "\(rect(find()?.frame)) \(rect(messages()?.frame))")
_ = pull(-1, 300, 60, 0); check("no: the inner edge stays", close(find()!.frame, before.0) && close(messages()!.frame, before.1), rect(find()?.frame))
_ = pull(1, 300, -60, 0); wide = widthNow()
check("no: the outer edge still works, and Messages stays", abs(wide - before.0.width - 60) <= 2 && close(messages()!.frame, before.1), "\(rect(before.0)) to \(rect(find()?.frame)), \(rect(messages()?.frame))"); expect("no: still beside it", "beside")
tell("ifind", "automation slow", 0.1); tell("ifind", "forget", 0.1)
_ = pull(150, -1, 0, 70); pause(1.2)
check("yes, a moment later: Messages takes the height you dragged", abs((messages()?.frame.height ?? 0) - before.1.height - 70) <= 2, rect(messages()?.frame)); expect("and iFind has it too", "beside")
finish("edges")
