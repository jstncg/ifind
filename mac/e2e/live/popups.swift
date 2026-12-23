// What Messages opens in front of its chat window must not move iFind: a dialog, an alert, a popover, the settings, a photo larger than the chat, a second chat.
// Usage: popups IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

var popup = 0, chatMoved = false // while the chat window itself still moves, iFind is one step behind it
center.addObserver(forName: .init("co.ryulabs.ifind.test.standin.says"), object: nil, queue: .main) { if let s = $0.object as? String, s.hasPrefix("popup ") { popup = Int(s.dropFirst(6)) ?? 0 } }
/// The stand-in's chat window is the one that is not the pop-up. Numbers from the window server.
func order(_ number: Int) -> Int? { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]])?.firstIndex { $0[kCGWindowNumber as String] as? Int == number } }
func chat() -> CGRect? { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]])?.first { $0[kCGWindowNumber as String] as? Int == chatNumber }.flatMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! NSDictionary) } }
var chatNumber = 0
/// Watches iFind for a while: how many points it ever left its place beside the chat window.
func strays(_ seconds: Double, _ act: () -> Void) -> Double {
    let from = chat(); act()
    defer { if let a = from, let b = chat(), abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) > 0 { chatMoved = true } else { chatMoved = false } }
    var worst = 0.0; let end = CACurrentMediaTime() + seconds
    while CACurrentMediaTime() < end { if let c = chat(), let f = find()?.frame { let p = place(c).0; worst = max(worst, abs(f.minX - p.minX), abs(f.minY - p.minY), abs(f.width - p.width), abs(f.height - p.height)) } else { worst = 999 }; pause(0.002) }
    return worst
}
/// Seconds of processor time that iFind has used so far.
func worked() -> Double {
    var info = proc_taskinfo(), base = mach_timebase_info(); mach_timebase_info(&base)
    guard proc_pidinfo(findPID, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 else { return 0 }
    return Double(info.pti_total_user + info.pti_total_system) * Double(base.numer) / Double(base.denom) / 1e9
}
listen()
bring(standin); tell("standin", "size 800 600", 0.3); tell("standin", "move 640 240", 0.8); expect("iFind beside Messages", "beside")
chatNumber = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]])?.first { $0[kCGWindowOwnerPID as String] as? pid_t == pid(standin) }?[kCGWindowNumber as String] as? Int ?? 0
for kind in ["sheet", "alert", "popover", "settings", "photo", "chat"] {
    let opened = strays(1.2) { tell("standin", "popup \(kind)", 0) }
    check("\(kind) opens: iFind does not move by a point", opened <= 0.5, "\(opened) points")
    if let p = order(popup), let f = find()?.order { check("\(kind): it lies over iFind, not under it", p < f, "popup \(p), iFind \(f)") } else { check("\(kind): it lies over iFind, not under it", false, "no window \(popup)") }
    tell("standin", "glide 60 -40 0.5", 0.9); check("\(kind): the chat window moves, and iFind goes along", strays(0.2) {} <= 1, "\(String(describing: find()?.frame))")
    bring(other, 0.6); let back = strays(0.8) { bring(standin, 0) }; check("\(kind): back from another app, iFind is in its place", back <= 1, "\(back) points")
    if let p = order(popup), let f = find()?.order { check("\(kind): and still under it", p < f, "popup \(p), iFind \(f)") }
    let closed = strays(1.0) { tell("standin", "popup close", 0) }
    // As a sheet or an alert closes, macOS itself glides the chat window back, at up to 11 points a screen refresh. iFind is one refresh behind it.
    check("\(kind) closes: nothing jumps", closed <= (chatMoved ? 16 : 0.5), "\(closed) points"); check("\(kind) closed: iFind is in its place", strays(0.2) {} <= 1, "\(String(describing: find()?.frame))"); tell("standin", "glide -60 40 0.3", 0.6)
}
// Two at once, the settings over a dialog. iFind must not work all the time to find its place.
tell("standin", "popup sheet", 0.8); let dialog = popup; tell("standin", "popup settings", 0.8)
do { let a = order(popup), b = order(dialog), f = find()?.order; check("the settings over a dialog: both lie over iFind", a != nil && b != nil && f != nil && a! < b! && b! < f!, "settings \(a ?? -1), dialog \(b ?? -1), iFind \(f ?? -1)") }
bring(other, 0.6); bring(standin, 0.8)
do { let a = order(popup), b = order(dialog), f = find()?.order; check("and after another app", a != nil && b != nil && f != nil && a! < f! && b! < f!, "settings \(a ?? -1), dialog \(b ?? -1), iFind \(f ?? -1)") }
do { let from = worked(); pause(2); let used = worked() - from; check("and iFind rests", used < 0.2, "\(used) seconds of work in 2 seconds") }
tell("standin", "popup close", 1)
tell("standin", "popup settings", 0.5); tell("standin", "minimize", 1.4); check("the chat window goes to the Dock with the settings open: iFind goes too", find() == nil, "\(String(describing: find()?.frame))")
tell("standin", "restore", 1.4); check("and is back beside the chat window", strays(0.3) {} <= 1, "\(String(describing: find()?.frame))"); tell("standin", "popup close", 0.3)
finish("popups")
