// Uses iFind beside the stand-in on every path and checks what the window server shows after each step.
// Usage: use IFIND_PID STANDIN.app OTHER.app OUT_DIR
import AppKit

listen()
check("iFind started in the background: the keyboard stays where it was", [pid(other), pid(standin)].contains(typing()), "it is with \(NSRunningApplication(processIdentifier: typing())?.localizedName ?? "nobody")")
// --- where the panel goes
bring(standin); expect("Messages in front: iFind is beside it on the left", "beside")
tell("standin", "move 60 300"); expect("no room on the left: iFind is on the right", "beside")
tell("standin", "size 900 700"); expect("Messages gets taller: iFind too", "beside")
tell("standin", "size \(Int(NSScreen.screens[0].visibleFrame.width) - 70) 700"); expect("no room on either side: iFind goes over the right edge of the chat", "over")
tell("standin", "size 800 600"); expect("room again: iFind goes back beside it", "beside")
tell("standin", "minimize", 1.2); expect("Messages minimized: iFind goes too", "hidden")
tell("standin", "restore", 1.2); expect("Messages restored: iFind comes back", "beside")
tell("standin", "hide", 0.8); expect("Messages hidden: iFind goes too", "hidden")
bring(standin); expect("Messages shown again: iFind comes back", "beside")
tell("standin", "close"); expect("Messages window closed: iFind goes too", "hidden")
bring(standin); expect("Messages window opened again: iFind comes back", "beside")
tell("standin", "close"); tell("standin", "reopen", 0.8); expect("a new window with Messages in front all the time: iFind comes back", "beside")

// --- a drag: the largest distance from its place that the screen ever showed
func drag(_ name: String, _ x: Double, _ y: Double) {
    var worst = 0.0, seen = 0, late = 0, side = -1, changed = 0.0 // side: on a small display iFind goes from the left of Messages over its chat to the right, and has 60 ms for each change
    tell("standin", "glide \(x) \(y) 1.2", 0)
    let end = CACurrentMediaTime() + 1.3
    while CACurrentMediaTime() < end {
        let all = windows(), p = pid(standin)
        if let f = all.first(where: { $0.pid == findPID }), let m = all.first(where: { $0.pid == p }) {
            let (w, beside) = place(m.frame), off = max(abs(f.frame.minX - w.minX), abs(f.frame.minY - w.minY)), now = CACurrentMediaTime(), there = !beside ? 0 : w.minX < m.frame.minX ? 1 : 2
            if there != side { if side >= 0 { changed = now }; side = there }
            guard now - changed > 0.06 else { pause(0.001); continue }
            seen += 1; if off > 1 { late += 1 }; worst = max(worst, off)
        }
        pause(0.001)
    }
    pause(0.3)
    let per = max(abs(x), abs(y)) / 1.2 / 60 // how far the window moves in one screen refresh
    check("\(name): iFind is never more than two screen refreshes behind", worst <= per * 2 + 2, String(format: "worst %.0f points, one refresh is %.0f, behind in %d of %d samples", worst, per, late, seen))
    print(String(format: "      worst %.0f points (one refresh moves %.0f), in place in %.0f%% of %d samples", worst, per, 100 - Double(late) / Double(max(seen, 1)) * 100, seen))
    expect("\(name): and ends in its place", "beside")
}
tell("standin", "move 400 200"); drag("drag to the right", 480, 60); drag("drag back and down", -440, -120)

// --- other apps
bring(other)
let o = windows().first { $0.pid == pid(other) }, f1 = find()
check("another app in front covers iFind like Messages", o != nil && f1 != nil && o!.order < f1!.order, "\(String(describing: f1?.order)) \(String(describing: o?.order))")
expect("behind it, iFind stays beside Messages", "beside")
check("the list knows that Messages is not in front", ask("document.documentElement.classList.contains('inactive')") == "1", heard)
tell("other", "minimize", 1.2); expect("the other app goes away: iFind and Messages are there", "beside")
tell("other", "restore", 1.2); bring(standin); expect("back to Messages", "beside")
check("the list knows that Messages is in front", ask("document.documentElement.classList.contains('inactive')") == "0", heard)
check("Messages has the keyboard after the switch", standinKey)

// --- search beside Messages
tell("ifind", "hotkey", 0.6)
check("⌥Space puts the cursor in the search field", state()["key"] as? Bool == true && ask("document.activeElement.id") == "q", heard)
tell("ifind", "type soon", 0.8)
check("typing searches", ask("document.querySelectorAll('.hit').length > 0 && document.querySelector('#q').value === 'soon'") == "1", heard)
expect("still beside Messages while typing", "beside")
tell("ifind", "key down", 0.3)
check("the first arrow down picks the first result", ask("document.querySelector('.hit.sel').dataset.i") == "0", heard + " of " + ask("window.__test.results().length"))
tell("ifind", "key up", 0.3); tell("ifind", "key esc", 0.4)
check("esc clears the search and keeps the panel", ask("document.querySelector('#q').value === '' && document.querySelectorAll('.friend').length > 0") == "1" && find() != nil, heard)
standinKey = false
tell("ifind", "key esc", 0.5); expect("esc again leaves the panel where it is", "beside")
check("and Messages has the keyboard", standinKey && state()["key"] as? Bool == false, "standin key \(standinKey), \(heard)")
tell("ifind", "hotkey", 0.6); tell("ifind", "hotkey", 0.6); expect("⌥Space while the keyboard is in iFind closes it", "hidden")
check("and Messages has the keyboard", standinKey)
tell("standin", "move 420 210"); expect("closed by hand: it stays away while Messages is in front", "hidden")
bring(other); bring(standin); expect("it is back when Messages comes forward again", "beside")
standinKey = false
tell("ifind", "hotkey", 0.6); tell("ifind", "type see you soon", 0.8); links = []; standinKey = false
tell("ifind", "click \(spot(".hit"))", 1.0)
check("a click on a hit shows that very text in Messages", links.last?.contains("sms://open?message-guid=") == true, "\(links) \(heard)")
check("after the click Messages has the keyboard", standinKey && state()["key"] as? Bool == false, "standin key \(standinKey), \(heard)")
// So the next click comes while the keyboard is in Messages. It must count all the same.
tell("ifind", "click \(spot("[data-tab=links]"))", 0.6); check("then one click on a filter opens it", ask("window.__test.tab()") == "links", heard)
_ = ask("window.__test.type('see you soon')"); pause(0.6)
links = []; twice = []
for (i, which) in ["first", "second", "third"].enumerated() { let before = links; tell("ifind", "click \(spot(".hit[data-i=\"\(i)\"]"))", 0.8); check("one click opens the \(which) hit, right after the one before", links.count == before.count + 1 && !before.contains(links.last!), "\(links)") }
pause(1.6) // the second look at the same text, for the few times that Messages stops beside it: only for the last one, and only once
check("Messages gets the last of them once more", twice.count == 1 && links.last.map { twice[0].hasSuffix($0.dropFirst(7)) } == true, "\(twice) \(links)")
expect("and iFind is still beside it", "beside")

// --- on its own
bring(other)
// Every frame the screen shows while the panel leaves its narrow place behind the other app and opens in the middle.
var sizes = Set<String>(), flash = false
tell("ifind", "hotkey", 0)
for _ in 0..<250 {
    let all = windows()
    if let f = all.first(where: { $0.pid == findPID && $0.alpha > 0.01 }), let o = all.first(where: { $0.pid == pid(other) }) {
        sizes.insert("\(Int(f.frame.width))"); if f.frame.width < 360, f.order < o.order { flash = true }
    }
    pause(0.002)
}
check("⌥Space does not flash the narrow panel over the other app first", !flash, "\(sizes)")
let alone = find()
check("⌥Space in another app opens iFind in the middle, above it", alone.map { $0.frame.width >= 380 && $0.layer > 0 } ?? false, "\(String(describing: alone))")
tell("ifind", "type cabin", 0.6)
check("typing works there too", ask("document.querySelector('#q').value") == "cabin", heard)
tell("ifind", "key esc", 0.3); tell("ifind", "key esc", 0.7)
expect("closed: iFind goes back beside Messages, behind the other app", "beside")
let back = windows().first { $0.pid == pid(other) }
check("and does not cover the other app", back != nil && find() != nil && back!.order < find()!.order)
tell("ifind", "click 170 600", 1.2)
expect("a click in iFind behind another app brings Messages and iFind forward", "beside")
check("and the keyboard is in iFind", state()["key"] as? Bool == true && (windows().first { $0.layer == 0 })?.pid == findPID, heard)

// --- the search field: beside Messages on the line of its field, on its own a little higher, under the switch, and nobody sees it move from one place to the other
bring(standin); bring(other)
let opens = film(1) { tell("ifind", "hotkey", 0) }, closes = film(1) { tell("ifind", "key esc", 0) }
let beside = "\(Int(wide)) 62", single = "380 52"
check("the field stands 62 below the top beside Messages and 52 below it alone, from the first picture on", Set(opens + closes) == [beside, single] && opens.last == single && closes.last == beside, "\(opens) \(closes)") // iFind can be there before the first picture

// --- another display, full screen
if NSScreen.screens.count > 1 {
    bring(standin); tell("standin", "screen 1", 0.8); expect("Messages on the second display: iFind goes with it", "beside")
    drag("drag on the second display", -500, 200)
    tell("standin", "screen 0", 0.8); expect("and back", "beside")
}
bring(standin); tell("standin", "fullscreen", 2.5)
check("Messages in full screen: iFind stays out of the way", find() == nil, "\(String(describing: find()))")
tell("ifind", "hotkey", 0.8)
check("⌥Space opens it over the chat there", find() != nil && state()["key"] as? Bool == true, heard)
tell("ifind", "key esc", 0.6); tell("standin", "fullscreen", 2.5); bring(other); bring(standin); expect("out of full screen: beside Messages again", "beside")

// --- the menu of the icon
heard = ""; tell("ifind", "menu", 0.3); check("the menu: search, the switches, About and Quit", heard.replacingOccurrences(of: " Update Automatically", with: "") == "Search Texts - Show Beside Messages Open at Login - About iFind - Quit iFind", heard)

// --- the app itself
tell("standin", "quit", 1.2); expect("Messages quits: iFind goes too", "hidden")
bring(standin, 1.6); expect("Messages starts again: iFind is beside it", "beside")

finish("use")
