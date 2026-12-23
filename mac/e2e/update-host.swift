// Stands in for iFind in update.sh: no window, no texts. The real Updates.swift and Seal.swift are in it, and it stands in the place of iFind in the app that people get. It does what stands in the file "orders" beside the app, line by
// line, and writes what it sees into "log".
import AppKit
enum ChatDB { static let env: [String: String] = [:], home = FileManager.default.homeDirectoryForCurrentUser }
enum E2E { static let script: String? = "" } // no window, also when its signature is broken
let beside = Bundle.main.bundleURL.deletingLastPathComponent(), build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
func log(_ line: String) { let f = open(beside.path + "/log", O_WRONLY | O_CREAT | O_APPEND, 0o644); _ = (line + "\n").withCString { write(f, $0, strlen($0)) }; close(f) }

@main final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated(unsafe) static var nobody = false, welcome = false, typed = false, left = Double.infinity // left: somebody was here until then
    static func quiet(since: TimeInterval) -> Bool { nobody || left < since }
    static func main() {
        if CommandLine.arguments.dropFirst().first == "end" { exit(NSRunningApplication(processIdentifier: Int32(CommandLine.arguments[2]) ?? 0)?.terminate() == true ? 0 : 1) } // another program quits that one
        Seal.check(); let app = NSApplication.shared, me = AppDelegate(); app.delegate = me; app.setActivationPolicy(.prohibited); app.run()
    }
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply { // as in main.swift
        if AppDelegate.welcome, Seal.quitToReopen { log("opens again"); Seal.openAgain() }
        return .terminateNow
    }
    func applicationDidFinishLaunching(_: Notification) {
        let data = Seal.folder.appendingPathComponent("kept"), was = try? String(contentsOf: data, encoding: .utf8)
        try? FileManager.default.createDirectory(at: Seal.folder, withIntermediateDirectories: true); try? Data("by \(build)".utf8).write(to: data)
        log("start \(build), came back \(Updates.cameBack()), kept \(was ?? "nothing"), updates \(Updates.offered) \(Updates.on)")
        var done = 0, ready = ""
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            if Updates.ready != ready { ready = Updates.ready; log("ready \(ready)") }
            let orders = ((try? String(contentsOf: beside.appendingPathComponent("orders"), encoding: .utf8)) ?? "").split(separator: "\n")
            for order in orders.dropFirst(done) {
                done += 1
                switch order { case "start": Updates.start { !AppDelegate.typed }; case "typed": AppDelegate.typed = true; case "left": AppDelegate.left = ProcessInfo.processInfo.systemUptime;
                case "sleep 7", "sleep 2", "hours 9": // as when the Mac sleeps for so long. hours: it did not sleep
                    let slept = order.hasPrefix("sleep"), tell = { (name: Notification.Name) in if slept { NSWorkspace.shared.notificationCenter.post(name: name, object: nil) } }
                    tell(NSWorkspace.willSleepNotification); Updates.slept += Double(order.suffix(1))! * 60 * Updates.minute; tell(NSWorkspace.didWakeNotification)
                 case "look": Updates.look(); case "now": Updates.now(); case "nobody": AppDelegate.nobody = true; case "welcome": AppDelegate.welcome = true; case "off": Updates.on = false; case "on": Updates.on = true; case "forget": Updates.forget(); case "quit": log("quit"); NSApp.terminate(nil); case "clean": try? FileManager.default.removeItem(at: Seal.folder); log("clean"); exit(0); default: break }
            }
        }
    }
}
