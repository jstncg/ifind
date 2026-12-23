import AppKit

/// The docked panel belongs to the front Messages window. It sits beside that window in the same layer, right above it, for
/// as long as that window is on the screen: another app covers both and uncovers both, and a switch has nothing to show.
/// With no room beside it, Messages moves over when it opens (makeRoom). Without a yes to that, iFind is thinner, and with no room at all
/// ⌥Space opens the panel over the right edge of the chat.
extension AppDelegate {
    static let messagesID = ChatDB.env["IFIND_MESSAGES_APP"] ?? "com.apple.MobileSMS" // tests dock to a stand-in

    var attach: Bool {
        get { UserDefaults.standard.object(forKey: "attach") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "attach") }
    }

    var messagesInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == AppDelegate.messagesID }

    func startDocking() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(appChanged(_:)), name: name, object: nil)
        }
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == AppDelegate.messagesID { self?.lookSoon() }
        }
        WindowServer.start { [weak self] event, id in self?.windowServerSaw(event, id) }
        // While Messages is open: look four times a second until the window server has sent an event, and where it never does. After that only while
        // Messages is in front with no iFind beside it: a new window has no id to watch yet. Without events, also follow a press
        // or drag in Messages from its first frame.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] _ in
            if !WindowServer.working { self?.startFollow() }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.letGo() }
        looking = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let open = !NSRunningApplication.runningApplications(withBundleIdentifier: AppDelegate.messagesID).isEmpty
            if WindowServer.working || !open {
                if open, !docked, !dismissed, messagesInFront { dock(auto: true) } else { timer.fireDate = Date().addingTimeInterval(60) } // the window server tells what happens, and `lookSoon` starts it again
                return
            }
            let before = window.frame
            if !dismissed { dock(auto: true) }
            if docked, window.frame != before { startFollow() }
        }
        away = !messagesInFront
        dock(auto: true)
    }

    /// Messages is in front, or iFind has just left it: from now on it looks four times a second again, as long as it has to.
    func lookSoon() { if let looking, looking.fireDate > Date().addingTimeInterval(0.25) { looking.fireDate = Date().addingTimeInterval(0.25) } }

    @objc func toggleAttach() {
        attach.toggle()
        if attach { dock(auto: true) } else if docked { putAway() }
    }

    // MARK: What happens to Messages

    /// Messages moved, or one of its windows changed its place in the stack: a click on a covered window, for example.
    func windowServerSaw(_ event: WindowServer.Event, _ id: CGWindowID) {
        guard drag == nil else { return } // you drag an edge of iFind: now Messages follows
        switch event {
        case .moved, .resized:
            if id == messagesWinID { MessagesWindow.drop() }
            if docked, id == messagesWinID { keepUp() } else if !dismissed { dock(auto: true) }
        case .reordered, .shown:
            if event == .shown, id == messagesWinID, gone, attach, !dismissed, let m = messagesFrame(), let screen = AppDelegate.screen(for: m) {
                notice(id, on: screen)
                _ = makeRoom(m, on: screen) // half a second before it lands out of the Dock: so it lands beside iFind
            }
            if away, messagesOnTop() { cameForward("window server") } else if !dismissed { dock(auto: true) }
            if event == .shown { lookAgain() }
        case .created:
            if messagesInFront, !docked, !dismissed { dock(auto: true); lookAgain() }
        case .hidden, .closed:
            if id == messagesWinID, WindowServer.isGone(id), !WindowServer.fullScreen { gone = true } // as it leaves full screen it is hidden too
            if docked { dock(auto: true) }
        }
    }

    /// A window that opens or leaves the Dock takes a moment and does not say when it is done, so look a few times more.
    func lookAgain() {
        looks += 1
        let mine = looks
        for wait in [0.03, 0.08, 0.15, 0.35, 0.7, 1.5, 3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, self.looks == mine, !self.dismissed else { return }
                self.dock(auto: true)
            }
        }
    }

    @objc func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        guard app.bundleIdentifier == AppDelegate.messagesID else {
            if app != .current { away = true }
            if docked, !beside, !Access.onTheWay { putAway() } // over the chat it would cover the other app
            return showActive()
        }
        if unused, Access.settled, !docked, !settling { hide() } // to its place beside Messages. The first time it goes there slowly (firstTime)
        if !settling { unused = false }
        if MessagesWindow.access != .yes { MessagesWindow.check() } // you may have said yes in System Settings
        lookSoon()
        if away { cameForward("workspace") } else if !dismissed { dock(auto: true) }
        away = false
        showActive()
        lookAgain()
        if CACurrentMediaTime() < keepKeyUntil { window.makeKey() }
    }

    @objc func appChanged(_ note: Notification) {
        guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == AppDelegate.messagesID else { return }
        if docked { dock(auto: true) } else if note.name == NSWorkspace.didUnhideApplicationNotification { lookAgain() }
    }

    func cameForward(_ trigger: String) {
        away = false
        dismissed = false
        if !window.inLiveResize { drag = nil } // were the end of a drag ever missed, iFind follows again from here
        if opened != nil || gone || !came { opened = CACurrentMediaTime() }
        came = true
        let started = CACurrentMediaTime(), wasBeside = docked && window.isVisible
        // macOS says that an app is coming forward a few ms before its windows do. The window server draws reorders once
        // per screen refresh, so going to the front now lands in the same refresh as Messages. Its event comes one later.
        dock(auto: true, first: trigger == "workspace")
        if docked { SwitchLog.shown(trigger, after: CACurrentMediaTime() - started, stayed: wasBeside) }
    }

    /// Someone clicked the panel while another app covered Messages: bring Messages forward too, and keep the keyboard here.
    func panelClicked() {
        guard docked, beside, away, !messagesInFront else { return }
        keepKeyUntil = CACurrentMediaTime() + 1.5 // Messages takes the keyboard as it comes forward
        bringMessages()
    }

    /// A panel takes the keyboard without its app coming forward, and AppKit has no public way to hand it back while the
    /// panel stays on the screen. After a click on a chat, typing belongs to Messages.
    func giveKeyboardBack() {
        keepKeyUntil = 0
        guard window.isKeyWindow else { return }
        window.resignKey()
        let release = Selector(("_releaseKeyFocus"))
        if NSApp.responds(to: release) { NSApp.perform(release) }
    }

    func bringMessages() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppDelegate.messagesID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The browser has answered, and the reader wants to go on here: Messages comes to the front with iFind at its side, also when it was closed, and the field of iFind has the keyboard. No click, and no
    /// second window over the browser. When iFind does not stand beside Messages, or macOS does not open it, iFind comes alone.
    func comeBack() {
        guard attach, let messages = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppDelegate.messagesID) else { return show() }
        opens += 1
        dismissed = false
        NSWorkspace.shared.openApplication(at: messages, configuration: NSWorkspace.OpenConfiguration()) { _, _ in DispatchQueue.main.async { self.settle(until: CACurrentMediaTime() + 3) } }
    }
    /// Messages needs a moment for its window, most of all when it was closed.
    private func settle(until end: Double) {
        if messagesInFront, !docked { dock(auto: true) }
        if docked && window.isVisible && messagesInFront { return takeKeyboard() }
        if CACurrentMediaTime() > end { // Messages has no window, or did not come: iFind stands alone then. But whoever went on to type somewhere else keeps the keyboard
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) > 2 ? takeKeyboard() : ()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.settle(until: end) }
    }

    // MARK: Where the panel goes

    /// The Messages windows on screen, front to back, from the window server. This needs no permission.
    func messagesWindows() -> [(id: CGWindowID, frame: NSRect, under: Bool)] { // under: right below our own window
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: AppDelegate.messagesID).first, !app.isHidden else { return [] }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var above = 0 // the window just in front of this one
        return list.compactMap { w in
            defer { if w[kCGWindowLayer as String] as? Int == 0 { above = w[kCGWindowNumber as String] as? Int ?? 0 } }
            guard w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier, w[kCGWindowLayer as String] as? Int == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 300, r.height > 300 else { return nil }
            // On its way to the Dock a window keeps its size but leaves every screen.
            return NSScreen.screens.contains { $0.frame.intersects(AppDelegate.flipped(r)) } ? (id, AppDelegate.flipped(WindowServer.frame(id) ?? r), above == window.windowNumber) : nil
        }
    }

    /// The window to stand beside: the main chat window, and never what opens in front of it, a dialog, a popover, a photo or the settings.
    /// iFind stays with the window it knows as long as that is on the screen. Only when it is gone, it looks for another chat window, the largest.
    func chatWindow(_ windows: [(id: CGWindowID, frame: NSRect, under: Bool)]) -> (id: CGWindowID, frame: NSRect, under: Bool)? {
        if let known = windows.first(where: { $0.id == mainWinID }) ?? windows.first(where: { $0.id == messagesWinID }) { return known }
        guard !windows.isEmpty else { return nil }
        let own = WindowServer.chatWindows(windows.map(\.id))
        if !own.isEmpty { tellsChatWindows = true }
        let found = windows.filter { own.contains($0.id) || !tellsChatWindows }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let found, own.contains(found.id), mainWinID == 0 || CGWindowListCopyWindowInfo(.optionIncludingWindow, mainWinID).map({ ($0 as NSArray).count == 0 }) ?? true { mainWinID = found.id }
        return found
    }

    /// No other app's window lies over Messages.
    func messagesOnTop() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let first = list.first {
            $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowNumber as String] as? Int != window.windowNumber && $0[kCGWindowAlpha as String] as? Double ?? 1 > 0
        }
        guard let pid = first?[kCGWindowOwnerPID as String] as? pid_t else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == AppDelegate.messagesID
    }

    /// The window server counts y down from the top of the main screen; Cocoa counts up from its bottom. The same turn goes both ways.
    static func flipped(_ r: CGRect) -> NSRect {
        NSRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height)
    }

    /// The screen that shows most of a window.
    static func screen(for m: NSRect) -> NSScreen? {
        func shown(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(m); return i.isNull ? 0 : i.width * i.height }
        return NSScreen.screens.max { shown($0) < shown($1) }
    }

    /// Beside Messages on the left, else on the right, else thinner on the side with more room, else inside its right edge below the toolbar.
    static func dockFrame(messages m: NSRect, screen: NSRect, width: CGFloat) -> (frame: NSRect, outside: Bool) {
        let left = m.minX - gap - screen.minX, right = screen.maxX - m.maxX - gap
        let onLeft = stay?.messages == m ? stay!.left : left >= width || right < width && left >= right, wide = min(width, onLeft ? left : right)
        if wide >= thinnest { return (NSRect(x: onLeft ? m.minX - gap - wide : m.maxX + gap, y: m.minY, width: wide, height: m.height), true) }
        return (NSRect(x: m.maxX - width - 10, y: m.minY + 10, width: width, height: max(360, m.height - 62)), false)
    }

    static func checkDockMath() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let left = dockFrame(messages: NSRect(x: 400, y: 100, width: 700, height: 700), screen: screen, width: 340)
        precondition(left.outside && left.frame.maxX == 394 && left.frame.height == 700, "dock left when both sides have room")
        let right = dockFrame(messages: NSRect(x: 100, y: 100, width: 900, height: 700), screen: screen, width: 340)
        precondition(right.outside && right.frame.minX == 1006, "dock right when the left has no room")
        let thin = dockFrame(messages: NSRect(x: 280, y: 100, width: 1000, height: 700), screen: screen, width: 340)
        precondition(thin.outside && thin.frame.minX == 0 && thin.frame.width == 274, "dock thinner when no side has all the room")
        let inside = dockFrame(messages: screen, screen: screen, width: 340)
        precondition(!inside.outside && inside.frame.maxX == 1502 && screen.contains(inside.frame), "dock inside")
        let settings = NSRect(x: 420, y: 200, width: 740, height: 663), size = NSSize(width: 380, height: 560)
        precondition(beside(settings, size: size, screen: screen) == NSPoint(x: 28, y: 303) && beside(settings.offsetBy(dx: -100, dy: -200), size: size, screen: screen) == NSPoint(x: 1072, y: 103), "left of System Settings, or right of it")
        precondition(beside(NSRect(x: 380, y: 200, width: 760, height: 663), size: size, screen: screen) == nil, "no room beside it: iFind stays")
        // Room for an iFind of 320, on a screen of 1280 points with the Dock at its left.
        let small = NSRect(x: 70, y: 0, width: 1210, height: 775)
        func room(_ x: CGFloat, _ w: CGFloat, _ width: CGFloat = 320) -> [CGFloat]? { roomy(messages: NSRect(x: x, y: 50, width: w, height: 600), screen: small, width: width).map { [$0.minX, $0.width] } }
        precondition(room(396, 880) == nil && room(80, 850) == nil, "there is room on the left, or on the right")
        precondition(room(300, 800)! == [396, 800] && room(150, 850)! == [104, 850], "over by what is missing, to the nearer side")
        precondition(room(70, 1210)! == [396, 884], "narrower when the screen is too small for both")
        precondition(room(70, 1210, 500)! == [576, 704] && room(70, 660, 700) == nil, "as narrow as its chat list allows, and not for nothing")
    }

    /// auto: Messages came forward or its window changed. With no room beside it, iFind then stays away and ⌥Space opens it over the chat.
    /// first: do not wait for the Messages window, go to the front of the layer now.
    func dock(auto: Bool, first: Bool = false) {
        guard drag == nil else { return }
        let windows = messagesWindows()
        if auto, window.isVisible, !docked { return } // in use on its own
        guard attach, Access.settled, let m = chatWindow(windows), let screen = AppDelegate.screen(for: m.frame) else { if docked { putAway() }; return }
        let known = WindowServer.watched.contains(m.id)
        WindowServer.watch(windows.map(\.id))
        notice(m.id, on: screen, known: known)
        if makeRoom(m.frame, on: screen), auto, !window.isVisible { return } // the two arrive together
        let (frame, outside) = AppDelegate.dockFrame(messages: m.frame, screen: screen.visibleFrame, width: AppDelegate.width)
        let full = m.frame.width >= screen.frame.width && m.frame.height >= screen.visibleFrame.height // Messages in full screen
        // Over the chat only by hand (⌥Space), or when Messages grew while iFind was beside it. Never by itself in full screen.
        if auto, !outside, !(docked && window.isVisible) || full && beside { if docked { putAway() }; return }
        docked = true
        (mayCome, stands) = (false, false)
        setLayer(beside: outside)
        move(to: frame)
        if beside {
            if !window.isOnActiveSpace { window.orderOut(nil) } // Messages went to another Space: come along
            // A dialog or a popover makes one group with its window: above the window is above both. So iFind goes right below the last of them.
            if let popup = windows.prefix(while: { $0.id != m.id }).last {
                if first || !m.under || !window.isVisible { WindowServer.order(window, above: m.id); window.order(.below, relativeTo: Int(popup.id)) }
            } else if first || !(m.under && window.isVisible) { WindowServer.order(window, above: first ? 0 : m.id) }
        } else if !window.isVisible {
            window.orderFront(nil) // shown, but Messages keeps the keyboard
        }
        showActive() // last: the place in the stack must not wait for a new look
    }

    /// Beside Messages the panel is an ordinary window of its Space. On its own, or over the chat, it floats like Spotlight.
    func setLayer(beside: Bool) {
        if self.beside != beside { self.beside = beside; markBeside() }
        let level: NSWindow.Level = beside && !Access.onTheWay ? .normal : .floating
        guard window.level != level else { return }
        window.level = level
        window.collectionBehavior = beside ? [.managed, .ignoresCycle, .fullScreenAuxiliary] : [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func move(to frame: NSRect) {
        guard frame != window.frame else { return }
        SwitchLog.moved()
        if frame.size == window.frame.size, frame.size == shownSize || window.isVisible {
            return WindowServer.move(window, to: frame.origin) // the web view does not lay out or paint again
        }
        window.setFrame(frame, display: true)
        // A hidden window that gets a new size and is shown at once appears at its old size for one screen refresh.
        // So it comes in clear, and turns solid when the new size is on the screen, and the page in it with the field in its new place.
        if !window.isVisible, frame.size != shownSize, reveal == nil {
            window.alphaValue = 0
            painted = false
            web.painted { [weak self] in self?.painted = true }
            reveal = window.displayLink(target: self, selector: #selector(revealTick))
            reveal?.add(to: .main, forMode: .common)
            revealTicks = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.turnSolid() } // never stay clear
        }
    }

    @objc func revealTick() {
        revealTicks += 1
        if revealTicks > 1, painted || revealTicks > 6 { turnSolid() } // nobody waits longer than a tenth of a second for it
    }

    func turnSolid() {
        guard reveal != nil else { return }
        window.alphaValue = 1
        reveal?.invalidate(); reveal = nil
    }

    /// Where the Messages window is right now.
    func messagesFrame() -> NSRect? {
        if let r = WindowServer.frame(messagesWinID) { return AppDelegate.flipped(r) }
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, messagesWinID) as? [[String: Any]])?.first,
              let b = info[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
        return AppDelegate.flipped(r)
    }

    /// One step of a drag or resize of Messages.
    func keepUp() {
        guard drag == nil else { return }
        guard let m = messagesFrame(), let screen = AppDelegate.screen(for: m), screen.frame.intersects(m) else { return dock(auto: true) }
        let (frame, outside) = AppDelegate.dockFrame(messages: m, screen: screen.visibleFrame, width: AppDelegate.width)
        if outside == beside, AppDelegate.number(screen) == display { move(to: frame) } else { dock(auto: true) }
    }

    func putAway() {
        if window.isVisible { shownSize = window.frame.size }
        window.orderOut(nil)
        docked = false
        lookSoon()
        follow?.invalidate(); follow = nil
    }

    // MARK: Room for iFind

    static func number(_ screen: NSScreen) -> UInt32 { screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0 }

    /// Messages opened, came back from the Dock, or came to another screen: the moment for makeRoom.
    /// known: it was on the screen all the time, and is next because you closed the one before. Then it stays where it is.
    func notice(_ id: CGWindowID, on screen: NSScreen, known: Bool = false) {
        let fresh = id != messagesWinID || gone, number = AppDelegate.number(screen)
        if fresh { room = .untouched; AppDelegate.list = AppDelegate.listWidth() }
        if fresh && (gone || !known) || number != display && room != .refused, CACurrentMediaTime() - (opened ?? 0) > 3 { // else you brought Messages forward, and here is its window
            opened = CACurrentMediaTime() - (came ? 0 : 1) // as iFind starts you may be typing there
        }
        (messagesWinID, gone, display) = (id, false, number)
    }

    /// iFind keeps its width, and Messages makes room for it: only at that moment, only in front, not while you hold the mouse, and not when you did something since.
    /// True: Messages is on its way, and iFind goes with it.
    func makeRoom(_ m: NSRect, on screen: NSScreen) -> Bool {
        if m == moving { return true }
        guard let since = opened, messagesInFront, NSEvent.pressedMouseButtons & 1 == 0, !LiveTest.holds else { return false }
        opened = nil
        guard !WindowServer.fullScreen, AppDelegate.quiet(since: since), let to = AppDelegate.roomy(messages: m, screen: screen.visibleFrame, width: AppDelegate.width) else { return false }
        switch MessagesWindow.access {
        case .yes:
            (moving, room) = (m, .made)
            MessagesWindow.set(messagesWinID, AppDelegate.flipped(to))
            MessagesWindow.whenDone { // its answer comes a moment before the window moves, and then iFind goes along. This is for when it does not move.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.moving = nil
                    if self?.dismissed == false { self?.dock(auto: true) }
                }
            }
            return true
        case .unknown:
            // You have just opened Messages, and iFind is squeezed in or missing: now the question of macOS explains itself. Once a day at most, not as iFind starts, and
            // not before iFind may read your texts: a new user gets one question after the other.
            let ask = came && Access.open && !Access.asking && Date().timeIntervalSince(AppDelegate.askedForRoom ?? .distantPast) > 24 * 3600
            let answered = { [weak self] in
                guard let self, MessagesWindow.access == .yes else { return }
                opened = ask ? CACurrentMediaTime() : since
                if !dismissed { dock(auto: true) }
            }
            if ask { AppDelegate.askedForRoom = Date(); MessagesWindow.ask(answered) } else { MessagesWindow.check(answered) }
        case .asking, .no: break
        }
        return false
    }

    /// You let go of the mouse: Messages may be on another screen now, or back where iFind has no room. There it stays until it opens again.
    func letGo() {
        guard drag == nil, !dismissed else { return }
        if opened != nil { dock(auto: true) } else if room == .made, let m = messagesFrame(), let screen = AppDelegate.screen(for: m),
            AppDelegate.roomy(messages: m, screen: screen.visibleFrame, width: AppDelegate.width) != nil { room = .refused }
    }

    /// Where Messages leaves room for iFind: over by what is missing, on the side with more room. Narrower only when the screen is too small for both, and never so
    /// narrow that its chat list folds up: then iFind gets thinner. Nil when there is room, or when moving does not help.
    static func roomy(messages m: NSRect, screen: NSRect, width: CGFloat) -> NSRect? {
        let left = m.minX - screen.minX, right = screen.maxX - m.maxX, need = width + gap
        var to = m
        to.size.width = min(m.width, max(unfolded, screen.width - need))
        to.origin.x = left >= right ? min(screen.minX + need, screen.maxX - to.width) : max(screen.maxX - need - to.width, screen.minX)
        return max(left, right) >= need || screen.width - to.width - gap < thinnest || to == m ? nil : to
    }

    // MARK: Without window server events

    func startFollow() {
        stillFrames = 0
        guard follow == nil, docked, messagesWinID != 0 else { return }
        follow = window.displayLink(target: self, selector: #selector(followTick))
        follow?.add(to: .main, forMode: .common)
    }

    @objc func followTick() {
        let before = window.frame
        keepUp()
        stillFrames = window.frame == before ? stillFrames + 1 : 0
        if stillFrames > 30 { follow?.invalidate(); follow = nil }
    }

    /// With another app in front, Messages gets a flat sidebar and is less bright. So does iFind beside it.
    func showActive(_ given: Bool? = nil) {
        let on = given ?? !(docked && away)
        guard (glass.state == .active) != on else { return }
        glass.state = on ? .active : .inactive
        SidebarGlass.refresh(glass27)
        markActive()
    }

    func markActive() { web.evaluateJavaScript("document.documentElement.classList.toggle('inactive', \(glass.state != .active))") }
}

#if IFIND_TESTS
/// ~/Library/Logs/iFind/switch.log: one line each time Messages comes forward with iFind beside it. Times only, no names and no texts.
enum SwitchLog {
    static let file = ChatDB.env["IFIND_SWITCH_LOG"].map { URL(fileURLWithPath: $0) }
        ?? ChatDB.home.appendingPathComponent("Library/Logs/iFind/switch.log")
    private static var line = "", moves = 0, open = false

    static func shown(_ trigger: String, after seconds: Double, stayed: Bool) {
        // What the hand did: the ⌘ key came up, or the mouse went down.
        let input = [CGEventType.flagsChanged, .leftMouseDown, .keyDown].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
        line = "\(ISO8601DateFormatter().string(from: Date())) from \(trigger), placed in \(ms(seconds)), \(ms(input)) after the last key or click, "
            + (stayed ? "was already beside it" : "was hidden")
        moves = 0
        open = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { finish() }
    }

    static func moved() { moves += 1 }

    private static func ms(_ s: Double) -> String { String(format: "%.1f ms", s * 1000) }

    private static func finish() {
        guard open else { return }
        open = false
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = Data("\(line), moved \(moves) times in the next second\n".utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            // shortcut: starts over at 1 MB, about 6,000 switches; rotate if someone needs the older ones
            if let end = try? handle.seekToEnd(), end > 1_000_000 { try? handle.truncate(atOffset: 0) }
            try? handle.write(contentsOf: text)
        } else { try? text.write(to: file) }
    }
}
#else
/// The released app writes no log. Another program could put a link in its place that leads to chat.db, and iFind would empty that.
enum SwitchLog { static func shown(_: String, after _: Double, stayed _: Bool) {}; static func moved() {} }
#endif
