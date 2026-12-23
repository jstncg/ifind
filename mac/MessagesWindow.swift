import AppKit
import Carbon

/// Gives a window of Messages a new place and size, the way a script does: "set bounds of window id 42 to {0, 25, 900, 800}".
/// macOS asks once whether iFind may do that (Privacy & Security, Automation). Accessibility is not needed.
/// Messages obeys in about 2 ms. While one step of a drag is on its way only the newest of the next ones waits, so nothing piles up.
enum MessagesWindow {
    enum Access { case unknown, asking, yes, no }
    private(set) static var access = Access.unknown
    static var app = "com.apple.MobileSMS"
    static var standin: ((CGWindowID, CGRect) -> OSStatus)? // the live test has no Messages, and nobody to answer the question
    static var standinAnswer: ((_ ask: Bool) -> OSStatus)?
    private static var waiting: (CGWindowID, CGRect)?, busy = false, idle: [() -> Void] = []
    private static let queue = DispatchQueue(label: "messages-window", qos: .userInteractive)

    /// You can change your mind in System Settings, so look again at the start of each drag, and when Messages comes forward. Shows nothing.
    static func check(_ then: @escaping () -> Void = {}) {
        guard access != .asking else { return then() }
        queue.async {
            let answer = permission(ask: false)
            DispatchQueue.main.async { if access != .asking { take(answer) }; then() }
        }
    }

    /// Puts the question of macOS on the screen. It asks only once: with an answer from before this only looks it up.
    static func ask(_ then: @escaping () -> Void) {
        access = .asking
        queue.async {
            let answer = permission(ask: true)
            DispatchQueue.main.async { take(answer); then() }
        }
    }

    static func forget() { access = .unknown } // for the live test: nobody was asked yet

    /// The first call puts the question of macOS on the screen; what you dragged meanwhile happens once you allow it.
    static func set(_ id: CGWindowID, _ bounds: CGRect) {
        guard access != .no else { return }
        waiting = (id, bounds)
        if access == .unknown { ask { if access == .unknown { waiting = nil }; next() } } else { next() }
    }

    /// You moved Messages yourself since then: what waits for your yes is no longer what you want.
    static func drop() { waiting = nil }

    /// Runs this when Messages has done all it was asked.
    static func whenDone(_ then: @escaping () -> Void) { idle.append(then); next() }

    private static func next() {
        guard !busy else { return }
        if access == .no { waiting = nil }
        guard access == .yes, let (id, bounds) = waiting else {
            let done = idle; idle = []; done.forEach { $0() }
            return
        }
        waiting = nil
        busy = true
        queue.async {
            let status = standin?(id, bounds) ?? send(id, bounds)
            DispatchQueue.main.async { busy = false; if status == OSStatus(errAEEventNotPermitted) { access = .no }; next() }
        }
    }

    private static func take(_ answer: OSStatus) {
        switch answer {
        case noErr: access = .yes
        case OSStatus(errAEEventNotPermitted): access = .no
        default: access = .unknown // not asked yet, or Messages is not open
        }
    }

    private static func permission(ask: Bool) -> OSStatus {
        if let standinAnswer { return standinAnswer(ask) }
        guard let target = NSAppleEventDescriptor(bundleIdentifier: app).aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, ask)
    }

    private static func send(_ id: CGWindowID, _ bounds: CGRect) -> OSStatus {
        do { _ = try event(to: NSAppleEventDescriptor(bundleIdentifier: app), id, bounds).sendEvent(options: [.waitForReply, .neverInteract], timeout: 3); return noErr } // it may still be busy with its own start
        catch { return OSStatus((error as NSError).code) }
    }

    /// Bounds count from the top left of the main screen, as the window server does.
    static func event(to target: NSAppleEventDescriptor, _ id: CGWindowID, _ r: CGRect) -> NSAppleEventDescriptor {
        func object(_ want: OSType, _ form: OSType, _ data: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
            let o = NSAppleEventDescriptor.record()
            o.setDescriptor(.init(typeCode: want), forKeyword: AEKeyword(keyAEDesiredClass))
            o.setDescriptor(.init(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
            o.setDescriptor(data, forKeyword: AEKeyword(keyAEKeyData))
            o.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
            return o.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? o
        }
        let window = object(OSType(cWindow), OSType(formUniqueID), .init(int32: Int32(bitPattern: id)), of: .null())
        let sides = NSAppleEventDescriptor.list()
        for (i, v) in [r.minX, r.minY, r.maxX, r.maxY].enumerated() { sides.insert(.init(int32: Int32(v.rounded())), at: i + 1) }
        let set = NSAppleEventDescriptor(eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAESetData), targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        set.setParam(object(OSType(cProperty), OSType(formPropertyID), .init(typeCode: OSType(pBounds)), of: window), forKeyword: AEKeyword(keyDirectObject))
        set.setParam(sides, forKeyword: AEKeyword(keyAEData))
        return set
    }
}
