// macOS ends the program of the page of iFind: it needs the memory, or the page broke. Or it ends the one that draws for the page, because that hung. iFind must come back by itself, each time, also behind another window.
// Usage: crash IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

let responsible = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"), to: (@convention(c) (pid_t) -> pid_t).self)
/// The programs of WebKit that work for iFind: "WebContent", its page, and "GPU", which draws for it.
func programs(_ name: String) -> [pid_t] {
    let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-f", "com.apple.WebKit." + name]; p.standardOutput = o; try? p.run(); p.waitUntilExit()
    return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }.filter { responsible($0) == findPID }
}
/// Waits until the page has all its texts again. Says how long that took, or nil after 20 seconds.
func back() -> Double? {
    let start = Date()
    while Date().timeIntervalSince(start) < 20 { if (Double(ask("window.__loadMs || 0")) ?? 0) > 0, ask("document.querySelectorAll('.friend').length > 0") == "1" { return Date().timeIntervalSince(start) }; pause(0.25) }
    return nil
}
listen(); bring(standin); expect("iFind beside Messages", "beside")
check("the page is there", back() != nil, heard)
func end(_ name: String, _ wait: Double = 0.3) {
    var all = programs("WebContent"); let until = Date().addingTimeInterval(8); while all.isEmpty, Date() < until { pause(0.2); all = programs("WebContent") } // the new one may just be starting
    all.forEach { kill($0, SIGKILL) }; pause(wait)
    if wait > 1 { bring(standin) }
    let took = back()
    check("the page is ended \(name): it comes back by itself", !all.isEmpty && took != nil, "ended \(all), \(heard)")
    if let took { print(String(format: "      after %.1f seconds", took)) }
}
// WebKit ends the program that draws when it hangs for 15 seconds. The page lives on and says that all is well, so only the picture of the window tells (film).
// This one comes first: after each end within two minutes iFind waits longer with the next page, 0, 2, 10 and 30 seconds, and this one alone needs up to 21.
_ = ask("window.__before = 1"); let drawer = programs("GPU"), began = Date(); drawer.forEach { kill($0, SIGSTOP) }; tell("ifind", "type soon")
while Date().timeIntervalSince(began) < 45, ask("typeof window.__before") != "undefined" { pause(0.5) }
check("the program that draws hangs: a new page comes by itself", drawer.count == 1 && ask("typeof window.__before") == "undefined" && back() != nil, "stopped \(drawer), \(heard)")
print(String(format: "      after %.1f seconds", Date().timeIntervalSince(began)))
let seen = film(0.3) {}; check("and the window shows it", [" 52", " 62"].contains { seen.last?.hasSuffix($0) == true }, "\(seen)")
end("by macOS")
bring(other); end("once more, behind another window, and is there when Messages comes forward", 4)
tell("ifind", "type soon", 0.8); check("and a search works", ask("document.querySelectorAll('.hit').length > 0") == "1", heard); tell("ifind", "key esc", 0.3)
finish("crash")
