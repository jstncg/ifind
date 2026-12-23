import AppKit
import CryptoKit
import Security
import WebKit

/// A key of the reader, or the tokens of a ChatGPT plan, while iFind has it in its hands: from the field to the keychain, and from there to the sender for one question. Its bytes are overwritten as
/// soon as nobody needs them any more. A String is never overwritten, so none is made of it where iFind can choose.
final class Key {
    let bytes: UnsafeMutableRawBufferPointer
    init(_ from: some Collection<UInt8>) { bytes = .allocate(byteCount: from.count, alignment: 1); bytes.copyBytes(from: from) }
    deinit { memset_s(bytes.baseAddress, bytes.count, 0, bytes.count); bytes.deallocate() }

    /// One line of JSON, for the start of a sign-in.
    convenience init?(json what: [String: Any]) { let line = json(what); guard !line.contains(10) else { return nil }; self.init(line) }

    /// What was typed or pasted. A key has only plain letters: the spaces and line breaks that come along with a copy fall away, so nothing in it can end its line on the way to the sender.
    convenience init(typed: String) { self.init(typed.utf8.filter { 33...126 ~= $0 }) }

    /// Whose key it surely is, from its first letters. Only "sk-" says nothing: OpenAI and DeepSeek both begin like that.
    var company: String? {
        [("sk-ant-", "claude"), ("sk-or-", "openrouter"), ("AIza", "gemini"), ("AQ.", "gemini"), ("xai-", "grok"), ("gsk_", "groq"), ("sk-proj-", "chatgpt"), ("sk-svcacct-", "chatgpt")].first { bytes.starts(with: $0.0.utf8) }?.1
    }
    var last: String { String(decoding: bytes.suffix(4), as: UTF8.self) }
}

/// Where a key stays: in the keychain of this Mac, never in iCloud. macOS gives it to the app that put it there, by its signature, and asks the reader before any other program gets it.
/// There is one at most, for the company that is connected. All of this is for the line `vault` of Ask.
enum Keys {
    enum Answer { case key(Key), gone, no }

    /// The keychain gets the key sealed, each time with a new number, and the number stands in the store of iFind, which macOS guards in another way (Seal.folder). Every program can delete an entry and
    /// put one of its own there, or bring a keychain along and make it the default one: the first would send the texts to an account of somebody else, the second would hand out the key. Now both are
    /// worth nothing without the other half.
    static func store(_ key: Key, _ company: String) -> Bool {
        let seal = SymmetricKey(size: .bits256)
        guard let sealed = try? AES.GCM.seal(UnsafeRawBufferPointer(key.bytes), using: seal, authenticating: Data(company.utf8)).combined else { return false }
        let number = seal.withUnsafeBytes { Data($0) }.base64EncodedString()
        seals = [number] + seals.prefix(1) // the one before stays too, should iFind end right now
        return seals.first == number && put(sealed, company) // read back: on a full disk nothing was written, and nobody could open the entry any more
    }

    static func read(_ company: String) -> Answer {
        let (said, data) = get(company)
        guard let data, let box = try? AES.GCM.SealedBox(combined: data) else { return said == errSecItemNotFound || said == errSecSuccess ? .gone : .no }
        let seals = seals
        guard !seals.isEmpty else { return .no } // the store of iFind did not open this time, and that is no reason to forget a sign-in
        for seal in seals.compactMap({ Data(base64Encoded: $0) }) where seal.count == 32 {
            guard var plain = try? AES.GCM.open(box, using: SymmetricKey(data: seal), authenticating: Data(company.utf8)) else { continue }
            defer { plain.resetBytes(in: 0..<plain.count) }
            return .key(Key(plain))
        }
        return .gone // not the one that iFind put there
    }

    #if IFIND_TESTS
    /// A test build never touches a keychain: macOS would ask about it on the screen of whoever sits there.
    private static var held: (company: String, data: Data)?, seals: [String] = []
    private static func put(_ data: Data, _ company: String) -> Bool { held = (company, data); return true }
    private static func get(_ company: String) -> (OSStatus, Data?) { held?.company == company ? (errSecSuccess, held?.data) : (errSecItemNotFound, nil) }
    static func isGone(_ company: String) -> Bool { held?.company != company }
    static func remove() { (held, seals) = (nil, []) }
    /// What another program can do.
    static func plant(_ data: Data) { held?.data = data }
    #else
    private static var seals: [String] {
        get { (Insides.kept()["askSeals"] ?? "").split(separator: " ").map(String.init) }
        set { Insides.keep(["askSeals": newValue.joined(separator: " ")], now: true) }
    }

    /// The login keychain. The other one, for this device only, wants a permission from Apple, and an app with a wrong one does not start. An app with another id has an entry of its own, as it has its
    /// own settings, so no test reaches the real one.
    private static let entry: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Bundle.main.bundleIdentifier ?? "co.ryulabs.ifind", kSecUseDataProtectionKeychain: false, kSecAttrSynchronizable: false]

    /// Always a new entry, never a change of the one that is there: another program could have made that, with itself among those that may read it. Without a list of our own macOS writes one with
    /// iFind alone in it.
    private static func put(_ data: Data, _ company: String) -> Bool {
        delete()
        return SecItemAdd(entry.merging([kSecAttrAccount: company, kSecAttrLabel: "iFind: the key for Ask", kSecValueData: data]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    private static func get(_ company: String) -> (OSStatus, Data?) {
        var found: CFTypeRef?
        let said = SecItemCopyMatching(entry.merging([kSecAttrAccount: company, kSecReturnData: true]) { $1 } as CFDictionary, &found)
        return (said, found as? Data)
    }

    /// Somebody can take it out in Keychain Access. This looks only whether the entry is there, and macOS asks nothing for that.
    static func isGone(_ company: String) -> Bool { SecItemCopyMatching(entry.merging([kSecAttrAccount: company]) { $1 } as CFDictionary, nil) == errSecItemNotFound }

    static func remove() { delete(); seals = [] }
    /// One entry at a time, until there is none. Not with SecItemDelete: that compares the place of the program too, so iFind could not take out what it put there under another name, or from another folder
    /// (errSecInvalidOwnerEdit), and no new key would go in either. The older call has no other name today, and `security` uses it as well.
    private static func delete() {
        for _ in 0..<20 {
            var one: CFTypeRef?
            guard SecItemCopyMatching(entry.merging([kSecReturnRef: true]) { $1 } as CFDictionary, &one) == errSecSuccess, let one, SecKeychainItemDelete(one as! SecKeychainItem) == errSecSuccess else { return }
        }
    }
    #endif
}

/// The password field of macOS. It lies over the place that the card of the page keeps free, so no key ever comes into the page: that only hears whether something is typed, and whose key it surely is.
final class KeyField: NSObject, NSTextFieldDelegate {
    /// The card draws the box, and this the one line in its middle.
    private final class Line: NSSecureTextFieldCell {
        private func middle(_ r: NSRect) -> NSRect { let high = min(r.height, cellSize.height); return NSRect(x: r.minX + 7, y: r.midY - high / 2, width: max(0, r.width - 14), height: high) }
        override func drawingRect(forBounds r: NSRect) -> NSRect { super.drawingRect(forBounds: middle(r)) }
        override func edit(withFrame r: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) { super.edit(withFrame: middle(r), in: view, editor: editor, delegate: delegate, event: event) }
        override func select(withFrame r: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) { super.select(withFrame: middle(r), in: view, editor: editor, delegate: delegate, start: start, length: length) }
    }
    private final class Field: NSSecureTextField {
        override static var cellClass: AnyClass? { get { Line.self } set {} }
        override var allowsVibrancy: Bool { false } // the letters of the page have none either
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } // as the page (Page)
    }
    private var field: Field?, told = "", used = Date() // used: when it came, or somebody typed in it
    private(set) var company: String? // that the page shows for it
    private let typed: (Bool, String?) -> Void, pressed: () -> Void
    init(typed: @escaping (Bool, String?) -> Void, pressed: @escaping () -> Void) { (self.typed, self.pressed) = (typed, pressed) }

    /// place: in the points of the page, from its top left. When it comes, or changes its company, it gets the keyboard; when only its place changes, the keyboard stays where it is.
    /// away: the card is scrolled, and the field would stand over something else.
    func lay(over web: WKWebView, _ place: NSRect, for company: String?, away: Bool) {
        guard let back = web.superview else { return }
        let new = field == nil || company != self.company, f = field ?? make()
        (field, self.company) = (f, company)
        if !place.isNull { f.frame = back.convert(place, from: web) } // the page counts from the top, the view behind it from the bottom
        let again = f.isHidden && !away
        f.isHidden = away
        if f.superview == nil { back.addSubview(f, positioned: .above, relativeTo: web) }
        if new { used = Date() }
        if new || again { focus() }
    }

    private func make() -> Field {
        let f = Field(frame: .zero)
        (f.isBordered, f.drawsBackground, f.focusRingType, f.font, f.textColor) = (false, false, .none, .systemFont(ofSize: 13), .labelColor)
        (f.placeholderString, f.delegate, f.autoresizingMask) = ("Paste your key", self, .minYMargin) // while the window grows it keeps its distance from the top, as the page does
        (f.cell as? NSTextFieldCell).map { ($0.usesSingleLineMode, $0.isScrollable, $0.wraps, $0.allowsUndo) = (true, true, false, false) } // ⌘Z would keep what was typed
        return f
    }

    /// Says whether there is a field to type in.
    @discardableResult func focus(within seconds: Double = .infinity) -> Bool {
        guard let field, !field.isHidden, -used.timeIntervalSinceNow < seconds else { return false }
        if field.currentEditor() == nil { field.window?.makeFirstResponder(field) } // once more, and it would select all
        return true
    }

    /// What stands in it. The field is empty then.
    func take() -> Key? {
        guard let field else { return nil }
        let key = Key(typed: field.stringValue)
        guard !key.bytes.isEmpty else { return nil }
        empty(key.company ?? company)
        return key
    }

    /// Forgets what was typed.
    func empty(_ company: String? = nil) {
        guard let field, !field.stringValue.isEmpty else { return }
        field.stringValue = ""
        tell(false, company)
    }

    func leave(_ web: WKWebView?) {
        guard let field else { return }
        field.stringValue = ""
        if field.currentEditor() != nil { field.window?.makeFirstResponder(web) }
        field.removeFromSuperview()
        (self.field, company, told) = (nil, nil, "")
    }

    private func tell(_ filled: Bool, _ company: String?) {
        let now = "\(filled) \(company ?? "")"
        if now != told { told = now; typed(filled, company) }
    }

    func controlTextDidChange(_ note: Notification) { used = Date(); if let field { let key = Key(typed: field.stringValue); tell(!key.bytes.isEmpty, key.company) } }

    /// Return connects. Escape is for the page, as everywhere in iFind.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy what: Selector) -> Bool {
        switch what {
        case #selector(NSResponder.insertNewline(_:)): pressed(); return true
        case #selector(NSResponder.cancelOperation(_:)): Ask.shared.escape(); return true
        default: return false
        }
    }

    #if IFIND_TESTS
    /// What a hand does, for a test: ⌘V, from the clipboard of the tests, or a key.
    func does(_ what: String) {
        guard let field, let editor = field.currentEditor() as? NSTextView else { return }
        switch what {
        case "paste": editor.readSelection(from: E2E.pasteboard)
        case "return": editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case "escape": editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        default: break
        }
    }
    #endif
}
