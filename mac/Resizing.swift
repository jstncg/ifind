import AppKit

/// iFind and Messages are one thing in the hand. The width of iFind is its own: the outer edge changes only iFind, and the edge between
/// the two moves Messages over, which gets narrower only at the end of the screen. The top and the bottom belong to both.
/// Moving Messages needs your yes (MessagesWindow.swift). Without it only the outer edge moves, and the height is that of Messages.
extension AppDelegate {
    static let gap: CGFloat = 6
    /// After a drag iFind stays on its side, also when its new width would fit on the other one, until Messages moves.
    static var stay: (messages: NSRect, left: Bool)?
    static var drags = 0
    /// The thinnest still has a name for every filter, 240 has not. The widest is that of the chat list too: 70 letters in a line. The smallest for Messages is a
    /// little above its own, 420. Under 660, 320 for the chat list and 340 for the chat, the list folds up to photos: that only you do, not makeRoom.
    /// shortcut: a chat list that you made wider folds up earlier; add its width here if a screen under 1100 points ever needs that.
    static let thinnest: CGFloat = 250, widest: CGFloat = 500, lowest: CGFloat = 360, smallestMessages: CGFloat = 480, unfolded: CGFloat = 660

    /// How wide iFind is beside Messages: as you made it by dragging, else as wide as the chat list, so that the two columns are a pair.
    static var width: CGFloat { own ?? list }
    static var own: CGFloat? = { // tests do not change what is saved
        let saved = LiveTest.on || E2E.script != nil ? 0 : UserDefaults.standard.double(forKey: "width")
        return saved > 0 ? min(max(saved, thinnest), widest) : nil
    }() { didSet { if !LiveTest.on, E2E.script == nil { UserDefaults.standard.set(own.map { Double($0) }, forKey: "width") } } }
    static var list = listWidth()

    /// Messages keeps the width of its chat list in its settings. 320 is what it starts with, and folded up to photos the list says nothing about texts.
    static func listWidth() -> CGFloat {
        let saved = ChatDB.ofMessages("SidebarPersistedWidth", of: messagesID) as? Double ?? 0
        return saved >= thinnest && saved <= widest ? saved : 320
    }

    /// When macOS last asked you about room for iFind.
    static var askedForRoom: Date? = LiveTest.on ? nil : UserDefaults.standard.object(forKey: "askedForRoom") as? Date {
        didSet { if !LiveTest.on { UserDefaults.standard.set(askedForRoom, forKey: "askedForRoom") } }
    }

    /// One drag of an edge, from how it was at its start: dragging back brings everything back.
    struct Drag {
        let find: NSRect, messages: NSRect, screen: NSRect
        let left: Bool, inner: Bool // iFind is on the left of Messages; it is the edge between the two
        let number: Int
        var asked: NSRect
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        let press = NSApp.currentEvent, x = press?.window == window ? window.convertPoint(toScreen: press!.locationInWindow).x : NSEvent.mouseLocation.x
        guard docked, beside, let m = messagesFrame(), let screen = AppDelegate.screen(for: m) else { return }
        let f = window.frame, left = f.midX < m.midX, toLeft = abs(x - f.minX), toRight = abs(x - f.maxX)
        AppDelegate.drags += 1
        drag = Drag(find: f, messages: m, screen: screen.visibleFrame, left: left, inner: left ? toRight < toLeft : toLeft < toRight, number: AppDelegate.drags, asked: m)
        MessagesWindow.check()
    }

    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        guard let d = drag else { return size }
        let m = d.messages
        var size = size
        if !d.inner { size.width = min(size.width, max(AppDelegate.thinnest, d.left ? d.find.maxX - d.screen.minX : d.screen.maxX - d.find.minX)) } // not past the end of the screen
        if MessagesWindow.access == .no { return NSSize(width: d.inner ? d.find.width : size.width, height: d.find.height) }
        guard d.inner else { return size }
        // Messages gives way until it is at its smallest, at the end of the screen.
        let least = min(m.width, AppDelegate.smallestMessages) + AppDelegate.gap
        let room = d.left ? max(d.screen.maxX, m.maxX) - least - d.find.minX : d.find.maxX - least - min(d.screen.minX, m.minX)
        return NSSize(width: min(size.width, max(room, AppDelegate.thinnest)), height: size.height)
    }

    func windowDidResize(_ notification: Notification) {
        guard let d = drag, MessagesWindow.access != .no else { return }
        let f = window.frame
        var m = d.messages
        (m.origin.y, m.size.height) = (f.minY, f.height)
        let least = min(m.width, AppDelegate.smallestMessages)
        if d.inner, d.left {
            m.origin.x = f.maxX + AppDelegate.gap
            m.size.width = min(m.width, max(least, max(d.screen.maxX, d.messages.maxX) - m.minX))
        } else if d.inner {
            let end = f.minX - AppDelegate.gap
            m.size.width = min(m.width, max(least, end - min(d.screen.minX, d.messages.minX)))
            m.origin.x = end - m.width
        }
        guard m != d.asked else { return }
        drag?.asked = m
        MessagesWindow.set(messagesWinID, AppDelegate.flipped(m))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let d = drag else {
            if !docked { floatFrame = window.frame } else { AppDelegate.own = window.frame.width; dock(auto: true) }
            return
        }
        if abs(window.frame.width - d.find.width) >= 1 { AppDelegate.own = window.frame.width.rounded() }
        let end = { [weak self] in
            guard let self, drag?.number == d.number else { return } // Messages was slow, and you drag again already
            drag = nil
            AppDelegate.stay = messagesFrame().map { ($0, d.left) }
            dock(auto: true) // beside what Messages has made of it
            lookAgain()
        }
        // While macOS waits for your answer, iFind goes back to its place. After a yes, Messages takes what you dragged, and iFind follows.
        if MessagesWindow.access == .asking { end() } else { MessagesWindow.whenDone(end) }
    }

    /// A double click on the left or right edge: as wide as the chat list again.
    func isEdge(_ x: CGFloat) -> Bool { docked && beside && (x < 5 || x > window.frame.width - 5) }
    func forgetWidth() {
        AppDelegate.own = nil
        AppDelegate.stay = nil
        opened = CACurrentMediaTime()
        dock(auto: true)
    }
}
