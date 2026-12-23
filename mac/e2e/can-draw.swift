// Can this Mac draw? For GitHub's virtual Macs: on some of them no page can read back the colors of a picture, and each window stays empty, whatever app it is. There the checks that look
// at drawn colors say nothing about iFind. So this asks first, with a page and a window of its own, and nothing of iFind in them. Its last line is what build.yml reads.
// Usage: swiftc -O mac/e2e/can-draw.swift -o can-draw && ./can-draw     about 5 seconds, no window on the screen
import AppKit
import WebKit

let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 340, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
let web = WKWebView(frame: window.frame); window.contentView = web; window.orderBack(nil)
let stripes = "<style>body{margin:0}i{display:block;height:9px}</style><script>for(let n=0;n<60;n++)document.write(`<i style=\"background:hsl(${n*6} 80% 50%)\"></i>`)</script>"
/// Twelve small photos, each drawn into a canvas and read back, as mac/e2e/people.json does it.
let photos = """
const began = performance.now(), wrong = [], s = Object.assign(document.createElement("canvas"), { width: 96, height: 96 }), g = s.getContext("2d", { willReadFrequently: true });
g.fillStyle = "rgb(200,80,90)"; g.fillRect(0, 0, 96, 96); const url = s.toDataURL("image/jpeg");
await Promise.all([...Array(12)].map(() => new Promise((go) => { const im = new Image(); im.onerror = () => { wrong.push("no picture"); go(); }; im.onload = () => {
  try { const c = Object.assign(document.createElement("canvas"), { width: im.width, height: im.height }), g = c.getContext("2d", how); g.drawImage(im, 0, 0);
    const [r, b] = g.getImageData(4, 4, 1, 1).data; if (Math.abs(r - 200) > 9 || Math.abs(b - 80) > 9) wrong.push(`${r},${b}`); } catch (e) { wrong.push(String(e)); } go(); }; im.src = url; })));
return `${Math.round(performance.now() - began)} ms${wrong.length ? `, ${wrong.length} of 12 wrong: ${wrong[0]}` : ""}`;
"""

/// In a web view of its own, so that one that hangs holds up nobody.
@MainActor func canvas(_ how: [String: Any]) async -> String {
    let one = WKWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 300)); one.loadHTMLString("<p>.", baseURL: nil); try? await Task.sleep(for: .seconds(1))
    let start = Date(); var said: String?
    one.callAsyncJavaScript(photos, arguments: ["how": how], in: nil, in: .page) { r in switch r { case .success(let x): said = x as? String ?? "wrong: nothing"; case .failure(let e): said = "wrong: \(e.localizedDescription)" } }
    while said == nil, Date().timeIntervalSince(start) < 15 { try? await Task.sleep(for: .milliseconds(20)) }
    return said ?? "wrong: no answer in 15 seconds"
}

/// How many colors macOS itself has of our window. The page has 60.
@MainActor func colors() -> Int {
    typealias Make = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let image = unsafeBitCast(f, to: Make.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue(), let data = image.dataProvider?.data as Data? else { return 0 }
    var seen = Set<UInt32>()
    for y in stride(from: 0, to: image.height, by: 3) { let i = y * image.bytesPerRow + 40; seen.insert(data[i..<i + 4].reduce(0) { $0 << 8 | UInt32($1) }) }
    return seen.count
}

Task { @MainActor in
    web.loadHTMLString(stripes, baseURL: nil)
    let usual = await canvas([:]), memory = await canvas(["willReadFrequently": true]), window = colors()
    print("a canvas, read back: \(usual)\nthe same, kept in memory: \(memory)\ncolors in the window: \(window), the page has 60")
    print("this Mac can draw: \(usual.contains("wrong") || window < 40 ? "no" : "yes")"); exit(0)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("this Mac can draw: no"); exit(0) }
app.run()
