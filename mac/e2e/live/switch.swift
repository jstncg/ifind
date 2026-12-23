// How iFind's panel follows a switch between two apps, sampled from the window server about once per millisecond.
// Usage: switch IFIND_PID STANDIN.app OTHER.app ROUNDS OUT.json
import AppKit

let findPID = pid_t(CommandLine.arguments[1])!
let standin = URL(fileURLWithPath: CommandLine.arguments[2]), other = URL(fileURLWithPath: CommandLine.arguments[3])
let rounds = Int(CommandLine.arguments[4])!

func pid(_ app: URL) -> pid_t { NSRunningApplication.runningApplications(withBundleIdentifier: Bundle(url: app)!.bundleIdentifier!).first?.processIdentifier ?? 0 }
let byKey = CommandLine.arguments.contains("--tab")
/// Brings an app forward: as ⌘Tab does it (the window server raises its windows first), or as the Dock does it (the app raises them itself).
func bring(_ app: URL) {
    typealias Front = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> Int32
    typealias PSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    let sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    if byKey, let front = dlsym(sl, "_SLPSSetFrontProcessWithOptions"), let psn = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID") {
        var serial: (UInt32, UInt32) = (0, 0)
        _ = unsafeBitCast(psn, to: PSN.self)(pid(app), &serial)
        _ = unsafeBitCast(front, to: Front.self)(&serial, 0, 0x300) // all windows, by the user
        return
    }
    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
}
func pause(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

struct Sample { var t = 0.0, standin = -1, other = -1, find = -1, frame = CGRect.zero, alpha = 0.0 }
func sample(_ s: pid_t, _ o: pid_t) -> Sample {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var out = Sample(t: CACurrentMediaTime() * 1000)
    for (i, w) in list.enumerated() {
        let p = w[kCGWindowOwnerPID as String] as? pid_t ?? 0
        guard [s, o, findPID].contains(p), let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.height > 200 else { continue }
        if p == s, out.standin < 0 { out.standin = i }
        if p == o, out.other < 0 { out.other = i }
        if p == findPID, out.find < 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 { out.find = i; out.frame = r; out.alpha = w[kCGWindowAlpha as String] as? Double ?? 0 }
    }
    return out
}

/// Samples for a while in the background; returns what it saw.
func watch(_ seconds: Double, _ action: () -> Void) -> [Sample] {
    let s = pid(standin), o = pid(other)
    nonisolated(unsafe) var all: [Sample] = []
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end { all.append(sample(s, o)); usleep(200) }
        done.signal()
    }
    action()
    pause(seconds)
    done.wait()
    return all
}

bring(standin); pause(1.2); bring(other); pause(0.6) // iFind opened on its own when it started: this first switch docks it
var forward: [[String: Any]] = [], back: [[String: Any]] = []
for _ in 0..<rounds {
    let there = watch(0.9) { bring(standin) }
    if let first = there.first(where: { $0.standin >= 0 && ($0.other < 0 || $0.standin < $0.other) }) {
        let shown = there.first { $0.find >= 0 && ($0.other < 0 || $0.find < $0.other) } // may be before Messages: then the time is negative
        let after = there.filter { $0.t >= (shown?.t ?? .infinity) }
        var frames: [CGRect] = [], when: [Double] = []
        for s in after where s.find >= 0 && frames.last != s.frame { frames.append(s.frame); when.append(s.t - shown!.t) }
        forward.append(["ms": shown.map { $0.t - first.t } ?? 9999, "frames": zip(frames, when).map { String(format: "%.0f ms: %.0f,%.0f %.0fx%.0f", $1, $0.minX, $0.minY, $0.width, $0.height) }, "jumps": max(0, frames.count - 1), "fade": Set(after.map(\.alpha)).count > 1,
                        "gone": after.contains { $0.find < 0 }, "samples": there.count, "t0": first.t])
    }
    pause(0.3)
    let away = watch(0.9) { bring(other) }
    if let first = away.first(where: { $0.other >= 0 && ($0.standin < 0 || $0.other < $0.standin) }) {
        // iFind on top of the other app after the switch: what the eye sees as a flash.
        let over = away.filter { $0.t >= first.t && $0.find >= 0 && $0.find < $0.other }
        back.append(["ms": over.isEmpty ? 0 : over.last!.t - first.t, "stays": away.last!.find >= 0])
    }
    pause(0.3)
}
func stats(_ rows: [[String: Any]]) -> String {
    let v = rows.compactMap { $0["ms"] as? Double }.sorted()
    guard !v.isEmpty else { return "none" }
    return String(format: "%.1f to %.1f ms, median %.1f (%d switches)", v[0], v.last!, v[v.count / 2], v.count)
}
print("into Messages: iFind is there, counted from Messages itself (minus = before it): \(stats(forward)); never came \(forward.filter { ($0["ms"] as! Double) == 9999 }.count); late jumps \(forward.reduce(0) { $0 + ($1["jumps"] as! Int) }); fades \(forward.filter { $0["fade"] as! Bool }.count); blinked away \(forward.filter { $0["gone"] as! Bool }.count)")
print("away: iFind lies over the other app for \(stats(back)); stays beside Messages \(back.filter { $0["stays"] as! Bool }.count) of \(back.count)")
try! JSONSerialization.data(withJSONObject: ["forward": forward, "back": back], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[5]))
