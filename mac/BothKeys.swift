import AppKit

/// ⌥⌘ pressed together and let go, with nothing else: that starts a search. A shortcut such as ⌥⌘V does not, because a key went down in between.
/// macOS tells every app about modifier keys, also one with no permission. It does not tell which other key was pressed, only when.
final class BothKeys {
    private var monitors: [Any] = [], armed = false, spoiled = false, since = 0.0
    private static let both: NSEvent.ModifierFlags = [.option, .command]

    func start(_ then: @escaping () -> Void) {
        let see = { [weak self] (e: NSEvent) in if let self, changed(e.modifierFlags, at: e.timestamp) { then() } }
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: see), // over Messages
                    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { see($0); return $0 }].compactMap { $0 } // in iFind
    }

    /// True when both were just let go, within a second and with no other key, click or scroll.
    func changed(_ flags: NSEvent.ModifierFlags, at time: TimeInterval, pressed: TimeInterval = BothKeys.pressed) -> Bool {
        let down = flags.intersection([.option, .command, .shift, .control, .function])
        if down.isEmpty { // all up: did it count?
            defer { armed = false; spoiled = false }
            return armed && !spoiled && pressed < since && time - since < 1
        }
        if !down.isSubset(of: BothKeys.both) { spoiled = true }
        if down == BothKeys.both, !armed { armed = true; since = time }
        return false
    }

    /// When a key, a mouse button or the wheel was last used, on the clock of the events. So it holds also when iFind is busy and hears of them late.
    static var pressed: TimeInterval {
        ProcessInfo.processInfo.systemUptime - ([CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0)
    }

    static func check() {
        let k = BothKeys(), o = NSEvent.ModifierFlags.option, c = NSEvent.ModifierFlags.command
        func run(_ steps: [(NSEvent.ModifierFlags, Double, Double)]) -> Bool { steps.map { k.changed($0.0, at: $0.1, pressed: $0.2) }.contains(true) }
        precondition(run([(o, 10, 5), ([o, c], 10.05, 5), (c, 10.2, 5), ([], 10.22, 5)]), "both and let go")
        precondition(run([(c, 11, 5), ([o, c], 11.05, 5), ([], 11.2, 5)]), "in the other order, let go at once")
        precondition(!run([(o, 12, 5), ([o, c], 12.05, 12.1), ([], 12.3, 12.1)]), "⌥⌘V")
        precondition(!run([(o, 13, 5), ([], 13.2, 5), (c, 13.3, 5), ([], 13.4, 5)]), "one after the other")
        precondition(!run([([o, c], 14, 5), ([o, c, .shift], 14.1, 5), ([o, c], 14.2, 5), ([], 14.3, 5)]), "with shift")
        precondition(!run([([o, c], 15, 5), ([], 16.5, 5)]), "held for long")
    }
}
