import AppKit

/// Moves and reorders of another app's windows, straight from the window server: within 1 ms, where NSWorkspace takes 20
/// or more. Window border and tiling tools use the same calls. They are private: without them `start` answers false, and
/// iFind follows Messages through the public notifications, a little later.
enum WindowServer {
    enum Event: UInt32 { case closed = 804, moved = 806, resized = 807, reordered = 808, shown = 815, hidden = 816, created = 1325 }

    static var onEvent: ((Event, CGWindowID) -> Void)?
    private(set) static var working = false // an event of a watched window has arrived, so this macOS sends them

    private typealias Handler = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?) -> Void
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
    private static let connection = symbol("SLSMainConnectionID", (@convention(c) () -> Int32).self)
    private static let register = symbol("SLSRegisterNotifyProc", (@convention(c) (Handler, UInt32, UnsafeMutableRawPointer?) -> Int32).self)
    private static let request = symbol("SLSRequestNotificationsForWindows", (@convention(c) (Int32, UnsafePointer<UInt32>, Int32) -> Int32).self)

    static func start(_ handler: @escaping (Event, CGWindowID) -> Void) {
        guard let register, onEvent == nil, ChatDB.env["IFIND_NO_EVENTS"] == nil else { return } // a test of the way without them
        onEvent = handler
        let receive: Handler = { code, data, size, _ in
            guard let event = Event(rawValue: code), let data, size >= (event == .created ? 12 : 4) else { return }
            let id = data.load(fromByteOffset: event == .created ? 8 : 0, as: UInt32.self) // of a new window, of any app, first its Space
            if WindowServer.watched.contains(id) { WindowServer.working = true }
            WindowServer.onEvent?(event, id)
        }
        for event in [Event.closed, .moved, .resized, .reordered, .shown, .hidden, .created] { _ = register(receive, event.rawValue, nil) }
    }

    private static let orderWindow = symbol("SLSOrderWindow", (@convention(c) (Int32, UInt32, Int32, UInt32) -> Int32).self)

    /// Puts a window of ours right above another app's window, or above all windows of its layer (0).
    static func order(_ window: NSWindow, above other: CGWindowID) {
        if let connection, let orderWindow, window.isVisible { _ = orderWindow(connection(), UInt32(window.windowNumber), 1, other) }
        if other == 0 { window.orderFrontRegardless() } else { window.order(.above, relativeTo: Int(other)) }
    }

    private static let moveWindow = symbol("SLSMoveWindow", (@convention(c) (Int32, UInt32, UnsafePointer<CGPoint>) -> Int32).self)

    /// Moves a window of ours at once. AppKit, which must know the place too, gets there up to a screen refresh later.
    static func move(_ window: NSWindow, to origin: NSPoint) {
        if let connection, let moveWindow, window.isVisible {
            var corner = CGPoint(x: origin.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - origin.y - window.frame.height)
            _ = moveWindow(connection(), UInt32(window.windowNumber), &corner)
        }
        window.setFrameOrigin(origin)
    }

    private static let bounds = symbol("SLSGetWindowBounds", (@convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> Int32).self)

    /// Where a window really is. While macOS zooms it in, or lets it fly out of the Dock, the public list tells where the picture of it is, for up to half a second.
    static func frame(_ id: CGWindowID) -> CGRect? {
        var r = CGRect.zero
        guard let connection, let bounds, bounds(connection(), id, &r) == 0, !r.isEmpty else { return nil }
        return r
    }

    private static let ordered = symbol("SLSWindowIsOrderedIn", (@convention(c) (Int32, UInt32, UnsafeMutablePointer<UInt8>) -> Int32).self)
    private static let space = symbol("SLSGetActiveSpace", (@convention(c) (Int32) -> UInt64).self)
    private static let kind = symbol("SLSSpaceGetType", (@convention(c) (Int32, UInt64) -> Int32).self)

    /// Closed, minimized or hidden. "hidden" also comes when you change the Space, and then the window is still in its place there.
    static func isGone(_ id: CGWindowID) -> Bool {
        var yes: UInt8 = 0
        guard let connection, let ordered else { return false }
        return ordered(connection(), id, &yes) != 0 || yes == 0
    }

    /// You look at an app in full screen. The size does not tell: a window that fills the screen has the same.
    static var fullScreen: Bool { if let connection, let space, let kind { return kind(connection(), space(connection())) == 4 } else { return false } }

    /// Which of these are windows of their own: not a dialog, a sheet or a popover, which hang on another window, and not a settings window or a panel,
    /// which cannot be tiled. Nothing when this macOS does not tell.
    static func chatWindows(_ ids: [CGWindowID]) -> [CGWindowID] {
        typealias Number = @convention(c) (CFTypeRef) -> UInt32
        guard let connection, let query = symbol("SLSWindowQueryWindows", (@convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self),
              let copy = symbol("SLSWindowQueryResultCopyWindows", (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self), let next = symbol("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self),
              let id = symbol("SLSWindowIteratorGetWindowID", Number.self), let parent = symbol("SLSWindowIteratorGetParentID", Number.self), let tags = symbol("SLSWindowIteratorGetTags", (@convention(c) (CFTypeRef) -> UInt64).self),
              let asked = query(connection(), ids.map { NSNumber(value: $0) } as CFArray, Int32(ids.count))?.takeRetainedValue(), let list = copy(asked)?.takeRetainedValue() else { return [] }
        var out: [CGWindowID] = []
        while next(list) { if parent(list) == 0, tags(list) & 0x0200_0000_0000_0000 != 0 { out.append(id(list)) } }
        return out
    }

    private(set) static var watched: [CGWindowID] = []

    static func watch(_ windows: [CGWindowID]) {
        guard windows != watched, !windows.isEmpty, let connection, let request else { return }
        watched = windows
        _ = request(connection(), windows, Int32(windows.count))
    }
}
