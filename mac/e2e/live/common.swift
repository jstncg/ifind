// What the live tests share: it tells the stand-ins and iFind what to do, and reads from the window server what the screen shows.
import AppKit

let findPID = pid_t(CommandLine.arguments[1])!, out = CommandLine.arguments[4]
let standin = URL(fileURLWithPath: CommandLine.arguments[2]), other = URL(fileURLWithPath: CommandLine.arguments[3])
let center = DistributedNotificationCenter.default()
func pause(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
func pid(_ app: URL) -> pid_t { NSRunningApplication.runningApplications(withBundleIdentifier: Bundle(url: app)!.bundleIdentifier!).first?.processIdentifier ?? 0 }
func bring(_ app: URL, _ wait: Double = 0.8) { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()); pause(wait) }
func tell(_ who: String, _ what: String, _ wait: Double = 0.5) { center.postNotificationName(.init("co.ryulabs.ifind.test." + who), object: what, userInfo: nil, deliverImmediately: true); pause(wait) }

var heard = "", links: [String] = [], twice: [String] = [], standinKey = false
func listen() {
    center.addObserver(forName: .init("co.ryulabs.ifind.test.ifind.says"), object: nil, queue: .main) { let s = $0.object as? String ?? ""; if s.hasPrefix("opened ") { links.append(s) } else if s.hasPrefix("again ") { twice.append(s) } else { heard = s } }
    center.addObserver(forName: .init("co.ryulabs.ifind.test.standin.says"), object: nil, queue: .main) { standinKey = ($0.object as? String) == "key" }
}
func ask(_ js: String) -> String { heard = ""; tell("ifind", "js " + js, 0); let end = Date().addingTimeInterval(2); while heard.isEmpty, Date() < end { pause(0.02) }; return heard }
func state() -> [String: Any] { heard = ""; tell("ifind", "state", 0); let end = Date().addingTimeInterval(2); while heard.isEmpty, Date() < end { pause(0.02) }; return (try? JSONSerialization.jsonObject(with: Data(heard.utf8))) as? [String: Any] ?? [:] }

/// The app that gets what one types now. The first question to the window server makes the connection, and has no answer to this one.
func typing() -> pid_t { _ = windows(); return unsafeBitCast(dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLPSGetTypingFocusProcess"), to: (@convention(c) () -> pid_t).self)() }

struct Win { let pid: pid_t, frame: CGRect, order: Int, alpha: Double, layer: Int }
func windows() -> [Win] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.enumerated().compactMap { i, w in
        guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.height > 200, r.width > 200, r.maxX > -5000 else { return nil } // the windows of the page checks lie at -20000
        return Win(pid: w[kCGWindowOwnerPID as String] as? pid_t ?? 0, frame: r, order: i, alpha: w[kCGWindowAlpha as String] as? Double ?? 1, layer: w[kCGWindowLayer as String] as? Int ?? 0)
    }
}
func find() -> Win? { windows().first { $0.pid == findPID && $0.alpha > 0.01 } }
func messages() -> Win? { let p = pid(standin); return windows().first { $0.pid == p } }

let top = NSScreen.screens[0].frame.maxY
func flip(_ r: NSRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
/// Where iFind belongs beside a window: as wide as you want it, 6 away, left first, then right, else thinner on the roomier side; else over its right edge.
var wide: CGFloat = 320
func widthNow() -> CGFloat { find()?.frame.width ?? 0 }
func place(_ m: CGRect) -> (CGRect, Bool) {
    let screen = NSScreen.screens.max { a, b in let x = flip(a.frame).intersection(m), y = flip(b.frame).intersection(m); return x.width * x.height < y.width * y.height }!
    let s = flip(screen.visibleFrame)
    let left = m.minX - 6 - s.minX, right = s.maxX - m.maxX - 6, w = min(wide, max(left, right))
    if w >= 250 { return (CGRect(x: left >= wide || right < wide && left >= right ? m.minX - 6 - w : m.maxX + 6, y: m.minY, width: w, height: m.height), true) }
    let h = max(360, m.height - 62)
    return (CGRect(x: m.maxX - wide - 10, y: m.maxY - 10 - h, width: wide, height: h), false)
}
func close(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1 }

var results: [[String: Any]] = [], failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failed += 1 }
    results.append(["name": name, "ok": ok, "detail": detail])
    print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  [\(detail)]")")
}
/// beside: in its place, in the same layer, right above the stand-in's window. over: on its right edge. hidden: not on the screen.
func expect(_ name: String, _ want: String) {
    var said = ""
    for _ in 0..<12 {
        let f = find(), m = messages()
        said = "find \(f.map { "\($0.frame) order \($0.order) layer \($0.layer)" } ?? "none"), standin \(m.map { "\($0.frame) order \($0.order)" } ?? "none")"
        switch want {
        case "hidden": if f == nil { return check(name, true) }
        case "beside": if let f, let m, place(m.frame).1, close(f.frame, place(m.frame).0), f.layer == 0, f.order < m.order, !windows().contains(where: { $0.order > f.order && $0.order < m.order && $0.layer == 0 }) { return check(name, true) }
        default: if let f, let m, !place(m.frame).1, close(f.frame, place(m.frame).0), f.order < m.order { return check(name, true) }
        }
        if let f, let m { said += ", between " + windows().filter { $0.order > f.order && $0.order < m.order }.map { "\(NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier ?? "\($0.pid)") \($0.frame) layer \($0.layer)" }.joined(separator: "; ") }
        pause(0.1)
    }
    check(name, false, said)
}

/// The middle of an element of the page as "X Y" for a click, in points from the top left of iFind.
func spot(_ element: String) -> String { ask("(r => Math.round(r.left + r.width / 2) + ' ' + Math.round(r.top + r.height / 2))(document.querySelector('\(element)').getBoundingClientRect())") }
/// Films iFind while something happens. Says for every picture how wide iFind is and where its search field begins, in points from the top: "340 62".
func film(_ seconds: Double, _ action: () -> Void) -> [String] {
    let folder = out + "/film", scale = Int(NSScreen.screens[0].backingScaleFactor)
    try? FileManager.default.removeItem(atPath: folder); try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    heard = ""; tell("ifind", "film \(seconds) \(folder)", 0); action()
    let end = Date().addingTimeInterval(seconds + 20); while !heard.hasPrefix("filmed"), Date() < end { pause(0.05) }
    return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().compactMap { name in
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(folder)/\(name)") as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil),
              let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        let p = c.data!.assumingMemoryBound(to: UInt8.self), line = (0..<min(i.height, 100 * scale)).map { Int(p[$0 * i.width + i.width * 5 / 8]) } // right of the words in the field
        guard line.max() ?? 0 > 8 else { return nil } // clear: the screen shows nothing yet
        let edge = (46 * scale..<line.count - 1).first { abs(line[$0 + 1] - line[$0 - 1]) >= 3 }.map { $0 / scale } ?? 0 // below the switch between Search and Ask
        return "\(i.width / scale) \([52, 62].first { abs($0 - edge) <= 1 } ?? edge)" // the thin line around the field starts half a point above it
    }
}

func finish(_ name: String) -> Never {
    print("\(results.count - failed) of \(results.count) passed")
    try! JSONSerialization.data(withJSONObject: ["passed": results.count - failed, "failed": failed, "results": results], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: out + "/report-\(name).json"))
    exit(failed == 0 ? 0 : 1)
}
