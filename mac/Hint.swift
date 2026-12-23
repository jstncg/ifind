import AppKit

/// The notes of the first minute. Each comes when it is needed, stands right at the window of macOS where it happens, moves along with it, and goes only when the step is done: nobody can click it away.
/// At the list of Full Disk Access a thin frame marks where iFind belongs, and its icon glides there once. Some versions of macOS put an app into that list by themselves and others do not (26.0, 27.2.1), but each takes one that is dropped on it.
final class Hint: NSObject, NSDraggingSource {
    static let shared = Hint()
    /// again: the drop missed the list. confirm: macOS took iFind and asks two things. password, quit: which of them, when that can be seen for sure. turnOn: iFind is in the list, and still may not read.
    /// back: another page of System Settings was opened, and there is no list.
    enum Step: String { case drag, again, turnOn, back, confirm, password, quit, folder, names, menu
        var dragged: Bool { [.drag, .again, .turnOn].contains(self) } // the icon on the note can be dragged
        var open: Bool { dragged || self == .back } // macOS has not asked anything yet
    }
    /// macOS took iFind into the list once, and it still may not read: next time the note asks for the switch.
    static var taken: Bool { get { UserDefaults.standard.bool(forKey: "inTheList") } set { UserDefaults.standard.set(newValue, forKey: "inTheList") } }
    /// From the app itself. macOS looks up `applicationIconImage` among all apps, and while System Settings starts for the first time, that took 4.6 seconds (macOS 26.0): so long the note did not come.
    static let icon = Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage!
    /// Whoever let it read before finds it in the list.
    static var first: Step { taken || Access.settled ? .turnOn : .drag }

    /// The sign, the one thing to do, and what takes the doubt away.
    static func words(_ step: Step) -> (sign: String, does: String, calms: String) {
        switch step {
        case .drag: ("arrow.up", "Drag iFind into the list", "Already there? Turn on its switch.")
        case .again: ("arrow.up", "Drop iFind on the list", "Or click + below the list and pick iFind.")
        case .turnOn: ("arrow.up", "Turn on the switch next to iFind", "Not in the list? Drag it there.")
        case .back: ("arrow.uturn.backward", "Back to Full Disk Access", "Click here to go on.")
        case .confirm: ("checkmark", "Confirm, then click Quit & Reopen", "iFind comes back by itself.")
        case .password: ("touchid", "Touch ID or your password", "macOS asks you, not iFind.")
        case .quit: ("arrow.up", "Click Quit & Reopen", "iFind comes back by itself.")
        case .folder: ("arrow.up", "Click \(Access.button)", "It is the right folder already.")
        case .names: ("arrow.up", "Click Allow", "Then you see names, not numbers.")
        case .menu: ("", "iFind lives here", "Its settings are in this menu.")
        }
    }

    private(set) var step: Step?
    private var note: Note?, mark: Mark?, at: (() -> NSRect?)?, clock: CADisplayLink?, last = NSRect.zero, moved = 0.0, side = Side.below, since: Date?, missing = 0.0, ticks = 0, answered = false, elsewhere = false, watch: Any?, asked: Date?, question: NSRect?
    private var found: () -> Void = {}, lost: () -> Void = {}, isGone: () -> Bool = { true }, looked = (at: 0.0, place: NSRect?.none), old: Set<CGWindowID> = []

    /// Shows a step at the window that `at` tells, at each refresh of the screen. found: it is there for the first time. lost: it was there, and isGone says that it will not come back.
    func show(_ step: Step, at: @escaping () -> NSRect?, found: @escaping () -> Void = {}, lost: @escaping () -> Void = {}, isGone: @escaping () -> Bool = { true }) {
        guard E2E.script == nil else { return }
        end()
        (self.step, self.at, self.found, self.lost, self.isGone) = (step, at, found, lost, isGone)
        clock = NSScreen.main?.displayLink(target: self, selector: #selector(follow))
        clock?.add(to: .main, forMode: .common) // also while something is dragged
        // On another page of System Settings, or in a list that was scrolled, the frame would lie at a wrong place: then only the note stays.
        if step.dragged { watch = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .scrollWheel]) { [weak self] event in
            let p = NSEvent.mouseLocation
            guard let self, self.step?.dragged == true, let w = self.at?(), w.contains(p) else { return }
            if event.type == .leftMouseDown, Hint.leaves(p, in: w) { change(to: .back) } else if p.x > w.minX + Hint.sidebar * w.width, event.type == .scrollWheel || !Hint.list(in: w).contains(p) { elsewhere = true }
        } }
    }
    /// A click here opens another page: a row of the side list, or the arrow back above the page.
    static func leaves(_ click: NSPoint, in w: NSRect) -> Bool {
        let side = w.minX + Hint.sidebar * w.width, down = w.maxY - click.y
        return click.x < side ? down > 90 : down < 52 && click.x < side + 64
    }
    /// A click on the note: the page with the list again.
    fileprivate func goBack() {
        Access.openSettings()
        change(to: Hint.first)
        (elsewhere, since) = (false, Date())
    }

    func end() {
        clock?.invalidate(); clock = nil
        if let watch { NSEvent.removeMonitor(watch) }
        note?.leave(); mark?.leave()
        (step, at, note, mark, since, missing, elsewhere, watch, asked, question, last, side) = (nil, nil, nil, nil, nil, 0, false, nil, nil, nil, .zero, .below)
        answered = false
    }

    private func change(to next: Step) {
        guard let step, step != next else { return }
        self.step = next
        note?.leave(); note = nil
        if next != .again { mark?.leave(); mark = nil; elsewhere = true }
    }

    @objc private func follow() {
        if step == .names { if CACurrentMediaTime() - looked.at > 0.25 { looked = (CACurrentMediaTime(), at?()) } }
        guard let window = step == .names ? looked.place : at?(), let step else {
            let now = CACurrentMediaTime()
            if missing == 0 { missing = now }
            if now - missing > 0.1 { note?.leave(); mark?.leave(); (note, mark) = (nil, nil) }
            if now - missing > 1.2, since != nil, isGone() { let gone = lost; end(); gone() } // on another desktop it is still there, and the note waits
            return
        }
        missing = 0
        if since == nil { (since, old) = (Date(), Set(Hint.questions(over: window).map(\.id))); found() }
        // Another app lies over System Settings: a note there would say nothing. The question for the password belongs to a program that is no app with a menu.
        if ![.folder, .names, .menu].contains(step), let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy == .regular, front.bundleIdentifier != "com.apple.systempreferences" {
            note?.leave(); mark?.leave(); (note, mark) = (nil, nil)
            return
        }
        ticks += 1
        if step.open ? ticks % 15 == 0 : [.confirm, .password, .quit].contains(step) && ticks % 6 == 0 { ask(in: window) }
        guard let now = self.step, let screen = AppDelegate.screen(for: window) else { return }
        let target = now == .quit || now == .confirm ? question ?? window : window
        let (place, side) = Hint.place(now, size: { Note.size(now, $0) }, at: target, screen: screen.visibleFrame, before: self.side)
        if side != self.side { note?.orderOut(nil); note = nil } // its arrow points another way there
        self.side = side
        let fresh = note == nil, note = note ?? Note(now, side, drags: self)
        note.go(to: place, at: target.midX)
        if fresh { self.note = note; note.arrive() }
        if now == .drag, note.waits, Date().timeIntervalSince(since ?? Date()) > 20 { return change(to: .again) } // you do not drag: then the other way, with +
        // The frame comes a moment later, when System Settings shows its list. While you move that window it is away, because it would come after it.
        guard now == .drag || now == .again else { return }
        if window != last { (last, moved) = (window, CACurrentMediaTime()); mark?.orderOut(nil) }
        let list = Hint.list(in: window)
        guard !elsewhere, let page = Access.pageSince, Hint.knows(window), screen.frame.contains(list), !place.intersects(list) else { mark?.leave(); mark = nil; return }
        guard CACurrentMediaTime() - moved > 0.25, Date().timeIntervalSince(max(page, since ?? page)) > 0.9 else { return }
        if let mark { mark.go(list: list, from: note.icon); if !mark.isVisible { mark.arrive() } } else { mark = Mark(); mark?.go(list: list, from: note.icon); mark?.arrive() }
    }

    // MARK: Where

    /// The page Full Disk Access is 740 points wide, and its list begins 134 below the upper edge, with rows of 40 (macOS 27.2.1). On macOS 26.0 it is 723 wide, and the list begins at 121. In another width nobody knows where the list is.
    static func knows(_ w: NSRect) -> Bool { (718...752).contains(w.width) && w.height > 420 }
    /// So much of its width has the side list.
    static let sidebar = 0.313
    /// The first three rows: they are always in view, and always a part of the list.
    static func list(in w: NSRect) -> NSRect { NSRect(x: w.minX + 0.341 * w.width, y: w.maxY - (w.width < 730 ? 241 : 254), width: 0.634 * w.width, height: 120) }

    /// Where a note stands at its window. inside: at the lower edge of the window, when there is no room around it. The first rows of the list stay free then too.
    enum Side: CaseIterable { case below, right, left, above, inside }

    /// Below the window when there is room: under the list, or with the arrow under the button at the lower right. Else beside it, above it, or as the last way inside. Always 12 points from the window, 8 from the edge of the screen,
    /// and never cut off. before: it stays at the side where it is as long as that has room, so it does not jump to and fro. At the menu bar it is below the icon.
    static func place(_ step: Step, size: @escaping (Side) -> NSSize, at w: NSRect, screen: NSRect, before: Side = .below) -> (NSRect, Side) {
        let free = screen.insetBy(dx: 8, dy: 8), drag = w.width > 600 && (step.open || step == .confirm || step == .password), seen = w.intersection(screen)
        let height = drag ? list(in: w).midY : w.minY + 40 // beside the first rows, or beside the button
        func at(_ side: Side) -> NSRect {
            let s = size(side), under = step == .menu ? w.midX - s.width / 2 : drag ? w.minX + 0.658 * w.width - s.width / 2 : w.maxX - min(88, w.width * 0.27) - s.width + Note.edge + Note.disc / 2
            let corner = switch side {
            case .below: NSPoint(x: under, y: w.minY - s.height - (step == .menu ? 4 : 12))
            case .above: NSPoint(x: under, y: w.maxY + 12)
            case .right: NSPoint(x: w.maxX + 12, y: height - s.height / 2)
            case .left: NSPoint(x: drag ? max(free.minX, w.minX - 12 - s.width) : w.minX - 12 - s.width, y: height - s.height / 2)
            case .inside: NSPoint(x: under, y: max(w.minY, free.minY) + 14)
            }
            let down = side == .below || side == .above || side == .inside // there it may move along the window, and not across it
            return NSRect(x: (down ? max(free.minX, min(corner.x, free.maxX - s.width)) : corner.x).rounded(), y: (down && side != .inside ? corner.y : max(free.minY, min(corner.y, free.maxY - s.height))).rounded(), width: s.width, height: s.height)
        }
        if step == .menu { return (at(.below), .below) }
        let kept = drag ? NSRect(x: w.minX + sidebar * w.width, y: w.minY, width: (1 - sidebar) * w.width, height: w.height).intersection(screen) : seen // on a small screen it may lie over the side list of System Settings
        let fits = { (side: Side) in side == .inside || free.contains(at(side)) && !at(side).intersects(side == .left ? kept : seen) }
        let side = before != .inside && fits(before) ? before : Side.allCases.first(where: fits) ?? .inside
        return (at(side), side)
    }

    /// The small windows that lie over this one: a question of macOS, but never the window of an app with a menu. mine: it belongs to System Settings itself.
    static func questions(over w: NSRect) -> [(id: CGWindowID, frame: NSRect, mine: Bool)] {
        let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier ?? 0
        var all: [(id: CGWindowID, frame: NSRect, mine: Bool)] = []
        for one in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let pid = one[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(), let id = one[kCGWindowNumber as String] as? CGWindowID, one[kCGWindowAlpha as String] as? Double ?? 1 > 0, let b = one[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b).map(AppDelegate.flipped), r.width > 200, r.height > 100 else { continue }
            if abs(r.width - w.width) < 2, abs(r.minX - w.minX) < 2 { return all } // from here on all lies behind it
            guard r.width < 560, w.insetBy(dx: 60, dy: 60).contains(NSPoint(x: r.midX, y: max(w.minY + 61, min(r.midY, w.maxY - 61)))) else { continue }
            let app = NSRunningApplication(processIdentifier: pid) // loginwindow asks whether you want to restart, and shows "Force Quit": nothing about iFind
            if pid == settings || app?.activationPolicy != .regular && app?.bundleIdentifier != "com.apple.loginwindow" { all.append((id, r, pid == settings)) }
        }
        return all
    }

    /// A question by another program is the one for the password. The next one is the one to quit. A question of System Settings itself can be both, so there the words name both.
    private func ask(in window: NSRect) {
        let open = Hint.questions(over: window).first { !old.contains($0.id) } // what lay there before the note asks nothing about iFind
        question = open?.frame
        // You dragged it, clicked + or turned on the switch: whatever you did, macOS asks for the password now.
        if let open, !open.mine, step?.open == true || step == .confirm { change(to: .password) } else if let open, open.mine, step?.open == true { change(to: .confirm) }
        if step == .password, open == nil { answered = true }
        if answered, open != nil { change(to: .quit) }
        if step == .confirm, open == nil, asked == nil, let since, Date().timeIntervalSince(since) > 8 { change(to: .turnOn) }
        // The last question is gone, and iFind still runs: you clicked "Later", or gave no password. A new start knows which.
        if open != nil { asked = Date() } else if let asked, Date().timeIntervalSince(asked) > 4 { let gone = lost; end(); gone() }
    }

    // MARK: The drag

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .link, .generic] }
    func draggingSession(_ session: NSDraggingSession, willBeginAt place: NSPoint) { note?.lift(true); mark?.light(true) }
    func draggingSession(_ session: NSDraggingSession, endedAt place: NSPoint, operation: NSDragOperation) {
        note?.lift(false); mark?.light(false)
        let hit = !operation.isEmpty && at?()?.contains(place) == true // the desktop takes an app too
        if hit { (Hint.taken, asked) = (true, nil); since = Date() }
        change(to: hit ? .confirm : .again)
    }

    #if IFIND_TESTS
    /// A note off the screen, for a picture of it.
    static func still(_ step: String) -> NSWindow? { Step(rawValue: step).map { let note = Note($0, .below, drags: shared); note.go(to: note.frame, at: note.frame.minX + 72); return note } }

    /// A made-up screen: dark blue what macOS keeps for itself, light blue the rest.
    @MainActor private static func draw(_ n: Int, _ all: NSRect, _ free: NSRect, to folder: String, _ then: @escaping (_ box: (NSRect, CGFloat, CGFloat) -> Void) -> Void) {
        let picture = NSImage(size: all.size, flipped: false) { _ in
            NSGraphicsContext.current?.cgContext.translateBy(x: -all.minX, y: -all.minY)
            NSColor(red: 0.13, green: 0.2, blue: 0.38, alpha: 1).setFill(); all.fill(); NSColor(red: 0.16, green: 0.25, blue: 0.46, alpha: 1).setFill(); free.fill()
            then { r, gray, round in NSColor(white: gray, alpha: 1).setFill(); NSBezierPath(roundedRect: r, xRadius: round, yRadius: round).fill() }
            return true
        }
        if let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/place-\(String(format: "%02d", n)).png")) }
    }

    /// Every place of a note, drawn with the real notes on made-up screens: [name, step, screen, what macOS leaves free of it, window, question]. Says for each if it is whole, 12 points away and beside the list.
    @MainActor static func places(_ cases: [[String: Any]], to folder: String) -> [String] {
        func rect(_ v: Any?) -> NSRect? { (v as? [Double]).map { NSRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) } }
        return cases.enumerated().map { n, c in
            let all = rect(c["screen"])!, free = rect(c["free"]) ?? all, w = rect(c["window"])!
            if c["step"] as? String == "messages" { // where iFind goes beside Messages
                let (to, beside) = AppDelegate.dockFrame(messages: w, screen: free, width: 320), whole = free.contains(to), apart = beside ? !to.intersects(w) && to.height == w.height : w.intersects(to)
                draw(n, all, free, to: folder) { box in box(w, 0.12, 20); box(NSRect(x: w.minX, y: w.minY, width: min(230, w.width * 0.4), height: w.height), 0.17, 20); box(to, 0.32, 20) }
                return "\(whole && apart ? "ok " : "BAD") \(c["name"] ?? ""): iFind \(Int(to.width)) wide, \(beside ? "beside it" : "over its right edge")"
            }
            let step = Step(rawValue: c["step"] as? String ?? "") ?? .drag, q = rect(c["question"]), target = step == .quit ? q ?? w : w
            let (place, side) = place(step, size: { Note.size(step, $0) }, at: target, screen: free), rows = list(in: w), drags = step == .drag || step == .again, framed = drags && knows(w) && all.contains(rows) && !place.intersects(rows)
            draw(n, all, free, to: folder) { box in
                if step == .menu { box(w, 0.9, 4) } else {
                    box(w, 0.12, 20)
                    if step != .folder, step != .names { box(NSRect(x: w.minX, y: w.minY, width: sidebar * w.width, height: w.height), 0.17, 20); for i in 0..<Int((w.height - 160) / 40) { box(NSRect(x: rows.minX, y: rows.maxY - 40 * CGFloat(i + 1) + 1, width: rows.width, height: 38), 0.21, 6) } }
                }
                if let q { box(q, 0.3, 18) }
                if step == .quit || step == .folder || step == .names { NSColor.systemBlue.setFill(); NSBezierPath(roundedRect: NSRect(x: target.maxX - min(88, target.width * 0.27) - 54, y: target.minY + 16, width: 108, height: 28), xRadius: 14, yRadius: 14).fill() }
                if framed { NSColor.systemBlue.setStroke(); let p = NSBezierPath(roundedRect: rows, xRadius: 11, yRadius: 11); p.lineWidth = 4; p.stroke() }
                let note = Note(step, side, drags: shared); note.go(to: place, at: target.midX)
                note.setFrameOrigin(NSPoint(x: -20000, y: -20000)); note.orderFrontRegardless(); note.displayIfNeeded()
                if let view = note.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); rep.draw(in: place) }
                note.orderOut(nil)
            }
            let whole = free.contains(place), apart = side == .inside || side == .left && drags || !place.intersects(target.intersection(free)), clear = !drags || !place.intersects(rows)
            return "\(whole && apart && clear ? "ok " : "BAD") \(c["name"] ?? ""): \(side)\(whole ? "" : ", cut off")\(apart ? "" : ", over its window")\(clear ? "" : ", over the first rows")\(drags ? framed ? ", with the frame" : ", no frame" : "")"
        } + [NSRect(x: 386, y: 190, width: 740, height: 663)].map { w in
            func click(_ x: Double, _ down: Double) -> Bool { leaves(NSPoint(x: w.minX + x, y: w.maxY - down), in: w) }
            return (click(80, 180) && click(255, 26) && !click(80, 64) && !click(500, 26) && !click(400, 190) && !click(260, 600) ? "ok " : "BAD") + " a click on another page or on the arrow back changes the note, and no click in the field, the title or the list"
        }
    }
    #endif
}

/// A window that takes no keyboard and stands over all others. The password goes where macOS asks for it.
private class Slip: NSPanel {
    static let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    init(_ size: NSSize, level: NSWindow.Level) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        (isOpaque, backgroundColor, self.level, isReleasedWhenClosed, hidesOnDeactivate, animationBehavior) = (false, .clear, level, false, false, .none)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSApp.effectiveAppearance
    }
    override var canBecomeKey: Bool { false }
    func arrive() { alphaValue = 0; orderFrontRegardless(); NSAnimationContext.runAnimationGroup { $0.duration = 0.25; animator().alphaValue = 1 } }
    func leave() { NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; animator().alphaValue = 0 }) { [self] in orderOut(nil) } }
    func color(_ c: NSColor) -> CGColor { var out = c.cgColor; (appearance ?? NSApp.effectiveAppearance).performAsCurrentDrawingAppearance { out = c.cgColor }; return out }
}

/// The note itself: two short lines, as quiet as a window of macOS.
private final class Note: Slip {
    static let edge: CGFloat = 18, disc: CGFloat = 34
    private let step: Hint.Step, side: Hint.Side, sign = NSView(), tile = NSView(), paper = CAShapeLayer()
    private weak var drags: Hint?
    private var says = ""
    /// Where the icon stands that you take, on the screen.
    var icon: NSRect { tile.superview == nil ? .zero : convertToScreen(tile.frame) }

    /// The arrow points at the window: up from below it, to the left from its right. Under a button it stands at the right end of the note.
    private static func parts(_ step: Hint.Step, _ side: Hint.Side) -> (title: NSTextField, small: NSTextField, sign: String, atRight: Bool, dragged: Bool, high: CGFloat, wide: CGFloat, disc: CGFloat) {
        func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField { let l = NSTextField(labelWithString: text); (l.font, l.textColor) = (font, color); l.sizeToFit(); return l }
        let words = Hint.words(step), dragged = step.dragged, menu = step == .menu, disc: CGFloat = menu ? 42 : Note.disc
        let title = label(words.does, .systemFont(ofSize: 14, weight: .semibold), .labelColor), small = label(words.calms, .systemFont(ofSize: 12), .labelColor.withAlphaComponent(0.66))
        let arrow = switch side { case .below, .inside: "arrow.up"; case .above: "arrow.down"; case .right: "arrow.left"; case .left: "arrow.right" }, sign = words.sign == "arrow.up" ? arrow : words.sign
        let text = max(title.frame.width, small.frame.width).rounded(.up)
        return (title, small, sign, side == .left ? !dragged : side != .right && [.quit, .folder, .names].contains(step), dragged, dragged ? 84 : 68, Note.edge + disc + 13 + text + (dragged ? 24 + 64 + 12 : Note.edge + 2), disc)
    }
    static func size(_ step: Hint.Step, _ side: Hint.Side) -> NSSize { let p = sizes[step.rawValue] ?? { let p = parts(step, side); return NSSize(width: p.wide, height: p.high + (step == .menu ? 8 : 0)) }(); sizes[step.rawValue] = p; return p }
    private static var sizes: [String: NSSize] = [:]

    init(_ step: Hint.Step, _ side: Hint.Side, drags: Hint) {
        (self.step, self.side, self.drags) = (step, side, drags)
        let words = Hint.words(step), menu = step == .menu, (title, small, name, right, dragged, high, wide, disc) = Note.parts(step, side)
        super.init(NSSize(width: wide, height: high + (menu ? 8 : 0)), level: menu ? .popUpMenu : .floating)
        hasShadow = true
        let back = Surface(frame: NSRect(origin: .zero, size: frame.size))
        back.pressed = { [weak self] in self?.press($0) }
        contentView = back
        says = "\(words.does). \(words.calms)"
        setAccessibilityLabel(says)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        paper.fillColor = dark ? CGColor(gray: 0.175, alpha: 1) : CGColor(gray: 1, alpha: 1)
        (paper.strokeColor, paper.lineWidth) = (dark ? CGColor(gray: 1, alpha: 0.16) : CGColor(gray: 0, alpha: 0.10), 1)
        paper.path = Note.shape(NSRect(x: 0.5, y: 0.5, width: wide - 1, height: high - 1), point: nil)
        back.layer?.addSublayer(paper)

        sign.frame = NSRect(x: right ? wide - Note.edge - disc : Note.edge, y: (high - disc) / 2, width: disc, height: disc)
        sign.wantsLayer = true
        let picture = NSImageView(frame: sign.bounds)
        if menu { (picture.image, picture.imageScaling) = (Hint.icon, .scaleProportionallyUpOrDown) } else {
            let calm = step == .password // here is nothing to point at
            sign.layer?.cornerRadius = disc / 2
            sign.layer?.backgroundColor = color(calm ? .quaternaryLabelColor : Look.accent)
            picture.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: calm ? 19 : 15, weight: calm ? .regular : .bold))
            picture.contentTintColor = calm ? .labelColor : .white
        }
        sign.addSubview(picture)
        let x = right ? Note.edge + 2 : Note.edge + disc + 13, all = title.frame.height + 1 + small.frame.height
        small.setFrameOrigin(NSPoint(x: x, y: ((high - all) / 2).rounded())); title.setFrameOrigin(NSPoint(x: x, y: small.frame.maxY + 1))
        [sign, title, small].forEach(back.addSubview)
        guard dragged else { return }
        tile.frame = NSRect(x: wide - 64 - 12, y: 10, width: 64, height: 64)
        tile.wantsLayer = true
        let app = NSImageView(frame: tile.bounds)
        (app.image, app.imageScaling) = (Hint.icon, .scaleProportionallyUpOrDown)
        tile.addSubview(app); back.addSubview(tile)
    }

    /// A round card, at the menu bar with a small point under the icon.
    private static func shape(_ r: NSRect, point: CGFloat?) -> CGPath {
        let path = CGMutablePath()
        path.addRoundedRect(in: r, cornerWidth: 18, cornerHeight: 18)
        guard let x = point.map({ max(30, min($0, r.maxX - 30)) }) else { return path }
        let tip = CGMutablePath(), y = r.maxY - 0.5
        tip.move(to: CGPoint(x: x - 10, y: y)); tip.addCurve(to: CGPoint(x: x, y: y + 7.5), control1: CGPoint(x: x - 5, y: y), control2: CGPoint(x: x - 3, y: y + 7.5))
        tip.addCurve(to: CGPoint(x: x + 10, y: y), control1: CGPoint(x: x + 3, y: y + 7.5), control2: CGPoint(x: x + 5, y: y)); tip.closeSubpath()
        return path.union(tip)
    }

    private var pointed: CGFloat?
    func go(to place: NSRect, at x: CGFloat) {
        if frame.origin != place.origin { setFrameOrigin(place.origin) }
        guard step == .menu, pointed != x - place.minX else { return }
        pointed = x - place.minX
        paper.path = Note.shape(NSRect(x: 0.5, y: 0.5, width: frame.width - 1, height: frame.height - 9), point: pointed)
        invalidateShadow()
    }

    /// The arrow goes a little to where it points, again and again.
    override func arrive() {
        super.arrive()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: says, .priority: NSAccessibilityPriorityLevel.high.rawValue]) // the keyboard is in System Settings
        guard !Slip.still else { return }
        // It grows a little, around its middle, and at the menu bar from its point. A card that moves in would be cut off at the edge of its window.
        let grow = CASpringAnimation(keyPath: "transform"), c = step == .menu ? CGPoint(x: pointed ?? frame.width / 2, y: frame.height) : CGPoint(x: frame.width / 2, y: frame.height / 2)
        grow.fromValue = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), 0.94, 0.94, 1), -c.x, -c.y, 0)
        (grow.damping, grow.stiffness, grow.duration) = (24, 260, 0.45)
        contentView?.layer?.add(grow, forKey: "grow")
        guard Hint.words(step).sign == "arrow.up" else { return }
        let nod = CAKeyframeAnimation(keyPath: side == .left || side == .right ? "transform.translation.x" : "transform.translation.y"), far = side == .right || side == .above ? -4 : 4
        (nod.values, nod.keyTimes, nod.duration, nod.repeatCount) = ([0, far, 0, 0], [0, 0.16, 0.34, 1], 1.7, .infinity)
        nod.timingFunctions = [.init(name: .easeOut), .init(name: .easeInEaseOut), .init(name: .linear)]
        sign.layer?.add(nod, forKey: "nod")
    }

    /// The icon is in your hand: its place on the note is empty meanwhile.
    func lift(_ up: Bool) { tile.alphaValue = up ? 0.2 : 1; waits = !up }
    private(set) var waits = true

    private func press(_ event: NSEvent) {
        if step == .menu { return Hint.shared.end() }
        if step == .back { return Hint.shared.goBack() }
        guard tile.superview != nil, let drags, let back = contentView, let icon = Hint.icon.copy() as? NSImage else { return }
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL), p = back.convert(event.locationInWindow, from: nil)
        icon.size = NSSize(width: 64, height: 64)
        item.setDraggingFrame(NSRect(x: p.x - 32, y: p.y - 32, width: 64, height: 64), contents: icon)
        back.beginDraggingSession(with: [item], event: event, source: drags).animatesToStartingPositionsOnCancelOrFail = true
    }

    /// The whole note can be dragged, not only the icon on it, and also while another app has the keyboard.
    private final class Surface: NSView {
        var pressed: (NSEvent) -> Void = { _ in }
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
        override func mouseDown(with event: NSEvent) { pressed(event) }
    }
}

/// The frame over the first rows of the list, with the way of the icon to it. The pointer and the drop go through it to System Settings.
private final class Mark: Slip {
    private let edge = CAShapeLayer(), way = CAShapeLayer(), icon = CALayer(), label = CATextLayer(), pill = CALayer()
    private var places = (NSRect.zero, NSRect.zero), again: Timer?, lit = false

    init() {
        super.init(NSSize(width: 10, height: 10), level: .floating)
        (ignoresMouseEvents, hasShadow) = (true, false)
        let back = NSView(frame: .zero); back.wantsLayer = true; contentView = back
        let blue = color(Look.accent), scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        for line in [edge, way] { (line.fillColor, line.strokeColor, line.lineCap) = (nil, blue, .round) }
        (edge.lineWidth, edge.lineDashPattern, way.lineWidth, way.lineDashPattern) = (2, [6, 5], 2.5, [0.1, 7])
        (pill.backgroundColor, pill.cornerRadius) = (blue, 11)
        (label.string, label.fontSize, label.font, label.alignmentMode, label.foregroundColor, label.contentsScale) = ("Drop iFind here", 11.5, NSFont.systemFont(ofSize: 11.5, weight: .semibold), .center, .white, scale)
        (icon.contents, icon.opacity) = (Hint.icon, 0)
        [edge, way, pill, icon].forEach { back.layer?.addSublayer($0) }
        pill.addSublayer(label)
    }

    /// Along with the window of System Settings, and with the note below it.
    func go(list: NSRect, from start: NSRect) {
        guard places != (list, start) else { return }
        let first = places.0 == .zero
        places = (list, start)
        let all = list.union(start).insetBy(dx: -40, dy: -30)
        setFrame(all, display: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let frame = list.offsetBy(dx: -all.minX, dy: -all.minY), from = start.offsetBy(dx: -all.minX, dy: -all.minY)
        edge.path = CGPath(roundedRect: frame.insetBy(dx: 1, dy: 1), cornerWidth: 11, cornerHeight: 11, transform: nil)
        way.path = path(from, frame)
        pill.frame = NSRect(x: frame.midX - 55, y: frame.maxY - 11, width: 110, height: 22); label.frame = NSRect(x: 0, y: -4, width: 110, height: 22)
        icon.bounds = NSRect(x: 0, y: 0, width: 56, height: 56)
        CATransaction.commit()
        if first { glide(after: 0.5); again = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in self?.glide(after: 0) } } // once, and once more when nothing happens
    }

    /// From the edge of the icon to the nearest edge of the frame, in a light curve.
    private func path(_ from: NSRect, _ to: NSRect) -> CGPath {
        let path = CGMutablePath(), beside = from.minX > to.maxX || from.maxX < to.minX, leftward = from.midX > to.midX
        let a = beside ? CGPoint(x: leftward ? from.minX - 4 : from.maxX + 4, y: from.midY) : CGPoint(x: from.midX, y: from.midY < to.midY ? from.maxY + 4 : from.minY - 4)
        let b = beside ? CGPoint(x: leftward ? to.maxX + 9 : to.minX - 9, y: max(to.minY + 24, min(to.maxY - 24, from.midY))) : CGPoint(x: min(to.maxX - 60, max(to.minX + 60, from.midX - 70)), y: from.midY < to.midY ? to.minY - 9 : to.maxY + 20)
        path.move(to: a)
        path.addQuadCurve(to: b, control: beside ? CGPoint(x: (a.x + b.x) / 2, y: max(a.y, b.y) + 16) : CGPoint(x: a.x + 14, y: b.y - (b.y - a.y) * 0.25))
        return path
    }

    /// The motion that you will make: the icon goes from the note into the frame.
    private func glide(after wait: Double) {
        guard !lit, !Slip.still, let path = way.path?.mutableCopy() else { return }
        let end = path.currentPoint, to = NSPoint(x: places.0.midX - frame.minX, y: places.0.midY - frame.minY), far = max(1, hypot(to.x - end.x, to.y - end.y))
        path.addLine(to: CGPoint(x: end.x + (to.x - end.x) * 50 / far, y: end.y + (to.y - end.y) * 50 / far)) // and 50 points into it
        let go = CAKeyframeAnimation(keyPath: "position"), seen = CAKeyframeAnimation(keyPath: "opacity"), both = CAAnimationGroup()
        (go.path, go.calculationMode, go.timingFunctions) = (path, .cubicPaced, [.init(controlPoints: 0.45, 0.05, 0.25, 1)])
        (seen.values, seen.keyTimes) = ([0, 0.95, 0.95, 0], [0, 0.12, 0.78, 1])
        (both.animations, both.duration, both.beginTime, both.fillMode) = ([go, seen], 1.5, icon.convertTime(CACurrentMediaTime(), from: nil) + wait, .backwards)
        icon.add(both, forKey: "glide")
    }

    /// You drag: the frame lights up, and nothing else moves.
    func light(_ on: Bool) {
        lit = on
        if on { icon.removeAnimation(forKey: "glide") }
        (edge.lineWidth, edge.lineDashPattern, way.opacity) = (on ? 4 : 2, on ? nil : [6, 5], on ? 0 : 1)
        (edge.shadowColor, edge.shadowRadius, edge.shadowOpacity, edge.shadowOffset) = (edge.strokeColor, 9, on ? 0.9 : 0, .zero)
    }
    override func leave() { again?.invalidate(); super.leave() }
}
