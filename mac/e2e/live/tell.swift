// Tells iFind or a stand-in one thing from the command line, and prints the answer when there is one.
// Usage: tell ifind "type dentist" | tell ifind "key down" | tell ifind "click 170 130" | tell ifind "drag 1 300 -80 0 0.7" | tell ifind "shot /tmp/a.png" | tell ifind state | tell ifind "js document.title"
//        tell standin "move 640 240" (its commands stand at the top of standin.swift)
import AppKit

let who = CommandLine.arguments[1], what = CommandLine.arguments[2], center = DistributedNotificationCenter.default()
var answer: String?
center.addObserver(forName: .init("co.ryulabs.ifind.test.\(who).says"), object: nil, queue: .main) { let s = $0.object as? String ?? ""; if !["key", "nokey"].contains(s) { answer = s } }
center.postNotificationName(.init("co.ryulabs.ifind.test." + who), object: what, userInfo: nil, deliverImmediately: true)
let asks = ["state", "js", "shot", "film", "bounds", "panel"].contains(what.split(separator: " ").first.map(String.init) ?? ""), end = Date().addingTimeInterval(asks ? 30 : 0.15)
while answer == nil || !asks, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
if let answer { print(answer) }
