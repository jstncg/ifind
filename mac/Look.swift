import AppKit

/// How Messages draws its sidebar, where the system colors do not tell. It adds vibrancy to gray things, which a web page
/// cannot ask for, and each macOS has its own. A strength is a share of white (dark mode) or of black (light mode).
struct Sidebar {
    var name: CGFloat = 1, second, line, placeholder, icon: CGFloat // the name; the second line and the time; the line between rows; "Search"; its icon
    var field: String, fieldAway: String? = nil                     // the search field, and the same with another app in front
    var shine = "none", rim = "transparent", inset = 10             // its bright edges, the thin line around its ends, its distance from the sides
    var back = "transparent", backAway = "transparent"              // transparent: the system's own sidebar material shows
    var bubble: String, bubbleAway: String? = nil                   // a text by somebody else. Messages adds its gray to what lies behind: 59 in dark, 233 - 255 in light (ChatKit: plusL and plusD, measured)

    /// For tests: IFIND_LOOK=27 shows the macOS 27 look on an older Mac, on the sidebar colors measured there; IFIND_LOOK=contrast "Increase contrast".
    static let test = ChatDB.env["IFIND_LOOK"] ?? "", preview27 = test.contains("27")
    static let on27: Bool = { if #available(macOS 27.0, *) { return true }; return preview27 }()

    static func shown(dark: Bool, contrast: Bool) -> Sidebar {
        var look: Sidebar
        if on27 {
            // Dark: measured in Messages on macOS 27.2. Light: in the pictures of Messages in Apple's guide for macOS 27.
            look = dark
                ? Sidebar(second: 0.366, line: 0.128, placeholder: 0.40, icon: 0.39,
                          field: "linear-gradient(rgba(255,255,255,.04), transparent 7px calc(100% - 7px), rgba(255,255,255,.04)), rgba(255,255,255,.133)",
                          shine: "inset 0 1px rgba(255,255,255,.16), inset 0 -1px rgba(255,255,255,.16)", rim: "rgba(0,0,0,.68)", inset: 8, bubble: "#636366")
                : Sidebar(second: 0.58, line: 0.09, placeholder: 0.59, icon: 0.57,
                          field: "linear-gradient(rgba(255,255,255,.55), rgba(255,255,255,.22) 6px 12px, rgba(255,255,255,.44) 19px 29px, rgba(255,255,255,.55))",
                          shine: "inset 0 1px rgba(255,255,255,.75), inset 0 -1px rgba(255,255,255,.5), 0 2px 5px rgba(0,0,0,.03)", rim: "rgba(0,0,0,.13)", inset: 8, bubble: "#d7d7d9")
        } else {
            // Measured in the list that Messages' own code draws on macOS 26.7 (ChatKit, on Dec 21, 2026). There the sidebar has a fixed color.
            look = dark
                ? Sidebar(name: 0.95, second: 0.60, line: 0.13, placeholder: 0.55, icon: 0.60, field: "#1e1e1e", fieldAway: "#222222", back: "#1b1b1b", backAway: "#292929", bubble: "#565658", bubbleAway: "#646466")
                : Sidebar(second: 0.56, line: 0.09, placeholder: 0.50, icon: 0.58, field: "#f0f0f0", fieldAway: "#eeeeee", back: "#fafafa", backAway: "#f7f7f7", bubble: "#e4e4e6", bubbleAway: "#e1e1e3")
        }
        if preview27 { look.back = dark ? "#252526" : "#ededed" }
        if contrast {
            (look.name, look.second, look.line, look.placeholder, look.icon) = (1, dark ? 0.7 : 0.76, 0.25, 0.75, 0.75)
            (look.shine, look.rim) = ("inset 0 0 0 1px \(dark ? "rgba(255,255,255,.6)" : "rgba(0,0,0,.6)")", "transparent")
        }
        return look
    }
}

/// The look of Messages, from the system: its semantic colors, the accent and highlight colors, and the colors
/// Contacts gives people with no photo. Read again whenever a system setting changes.
enum Look {
    /// macOS 26 values, until mac/avatar-colors.m answers. That also brings the pictures for a company and an unknown number.
    static var avatars: [String: [String: String]] = [
        "light": ["top": "rgb(183,205,231)", "bottom": "rgb(136,149,198)"],
        "dark": ["top": "rgb(106,102,123)", "bottom": "rgb(64,54,92)"],
    ]

    static func loadAvatarColors(then done: @escaping () -> Void) {
        guard let tool = Bundle.main.url(forAuxiliaryExecutable: "avatar-colors") else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let said = Seal.ask(tool.path), let got = try? JSONSerialization.jsonObject(with: said) as? [String: [String: String]],
                  got["light"]?.count == 4, got["dark"]?.count == 4 else { return }
            DispatchQueue.main.async { avatars = got; done() }
        }
    }

    static func css(_ color: NSColor, alpha: CGFloat = 1) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "currentColor" }
        let byte = { (v: CGFloat) in Int((v * 255).rounded()) }
        return "rgba(\(byte(c.redComponent)),\(byte(c.greenComponent)),\(byte(c.blueComponent)),\(String(format: "%.3f", min(1, c.alphaComponent * alpha))))"
    }

    /// A system symbol as a CSS mask, so each macOS brings its own drawing.
    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> String {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight)) else { return "none" }
        let scale: CGFloat = 4, wide = Int(image.size.width * scale), high = Int(image.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return "none" }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return "url(data:image/png;base64,\(rep.representation(using: .png, properties: [:])?.base64EncodedString() ?? "")) center / \(image.size.width)px \(image.size.height)px no-repeat"
    }

    static let magnifier = symbol("magnifyingglass", size: 13, weight: .regular)
    static let cloud = symbol("icloud.and.arrow.down", size: 20, weight: .regular), lock = symbol("lock.fill", size: 17, weight: .regular)
    /// The filters, with the signs that the search of Messages has for them, and the signs on a card with no picture.
    static let signs = ["--i-links": symbol("link", size: 11, weight: .medium), "--i-photos": symbol("photo", size: 11, weight: .medium), "--i-files": symbol("doc", size: 11, weight: .medium),
                        "--i-places": symbol("mappin.and.ellipse", size: 11, weight: .medium),
                        "--compass": symbol("safari", size: 51, weight: .regular), "--pin": symbol("mappin.and.ellipse", size: 36, weight: .regular), "--people": symbol("person.2", size: 32, weight: .regular),
                        "--album": symbol("rectangle.stack.badge.person.crop", size: 9.5, weight: .regular),
                        "--i-lock": symbol("lock.fill", size: 9, weight: .medium), "--i-send": symbol("arrow.up", size: 12, weight: .bold)] // Ask
    static let clear = symbol("xmark.circle.fill", size: 13, weight: .regular)

    /// With the accent on "Multicolor", Messages uses the system blue.
    static var accent: NSColor { UserDefaults.standard.object(forKey: "AppleAccentColor") == nil ? .systemBlue : .controlAccentColor }

    /// The JavaScript that dresses the page.
    static func script(_ appearance: NSAppearance) -> String {
        let name = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) ?? .aqua
        let dark = name == .darkAqua || name == .accessibilityHighContrastDarkAqua
        let contrast = name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || Sidebar.test.contains("contrast")
        var vars: [String: String] = [:]
        appearance.performAsCurrentDrawingAppearance {
            let ink: NSColor = dark ? .white : .black
            let avatar = avatars[dark ? "dark" : "light"] ?? [:]
            let side = Sidebar.shown(dark: dark, contrast: contrast)
            vars = [
                "--name": css(ink), "--preview": css(ink, alpha: side.second), "--placeholder": css(ink, alpha: side.placeholder), "--glyph": css(ink, alpha: side.icon),
                "--text": css(.labelColor), "--strong": Sidebar.on27 ? css(ink) : css(.labelColor), // Messages has its label colors in both, but text on the glass of macOS 27 comes out stronger: 255 and 167 in dark, measured
                "--dim": contrast ? css(.labelColor) : Sidebar.on27 ? css(ink, alpha: dark ? 0.59 : 0.58) : css(.secondaryLabelColor), "--line": css(.separatorColor, alpha: contrast ? 2.5 : 1),
                "--bg": css(.textBackgroundColor), "--hairline": css(ink, alpha: side.line), "--side": side.back, "--side-away": side.backAway,
                "--field": side.field, "--field-away": side.fieldAway ?? side.field, "--field-shine": side.shine, "--field-rim": side.rim, "--field-inset": "\(side.inset)px",
                "--accent": css(accent),
                "--me": contrast ? "#0040dd" : css(.systemBlue), "--me-mid": contrast ? "#0040dd" : dark ? "rgb(42,151,255)" : "rgb(55,168,253)", "--me-top": contrast ? "#0040dd" : dark ? "rgb(64,156,255)" : "rgb(55,168,253)", // the two blues of ChatKit. In light its top is 90,200,250, where white has 1.9:1 at best: iFind stops at the middle. It mixes them in Display P3, so the middle is its own number
                "--sms": contrast ? "#006923" : "rgb(52,199,89)", // the green of ChatKit, the same in light and dark
                "--them": side.bubble, "--them-away": side.bubbleAway ?? side.bubble,
                "--raised": css(ink, alpha: dark ? 0.09 : 0.06), "--chosen": css(ink, alpha: dark ? 0.15 : 0.11), "--magnifier": magnifier, "--clear": clear, "--cloud": cloud, "--lock": lock,
                "--face-top": avatar["top"] ?? "", "--face-bottom": avatar["bottom"] ?? "", "--face-group": dark ? "#3a3a3c" : "#dedee0",
                "--face-nobody": avatar["nobody"] ?? "none", "--face-company": avatar["company"] ?? "linear-gradient(var(--face-top), var(--face-bottom))",
                "color-scheme": dark ? "dark" : "light",
            ]
        }
        vars.merge(signs) { a, _ in a }
        let short = DateFormatter()
        func pattern(_ date: DateFormatter.Style, _ time: DateFormatter.Style) -> String {
            short.dateStyle = date; short.timeStyle = time
            return short.dateFormat ?? ""
        }
        let formats = ["date": pattern(.short, .none), "time": pattern(.none, .short), "am": short.amSymbol ?? "AM", "pm": short.pmSymbol ?? "PM"]
        let data = json(["css": vars, "formats": formats])
        return "(t => { const s = document.documentElement.style; for (const k in t.css) s.setProperty(k, t.css[k]); window.__formats = t.formats; })(\(String(decoding: data, as: UTF8.self)))"
    }
}

/// macOS 27 puts glass under the chat list of Messages, as under every sidebar: it dims the background of its own window and, while the
/// window looks active, mixes in the light from around it. AppKit has the same glass, with no public name: variant 18 has the same 74
/// settings as the list of a Catalyst app, light and dark, active and inactive (read on 27.2.1). The window keeps its standard background:
/// AppKit mixes 5% of the wallpaper into it, and without that iFind is 3 to 6 of 255 darker than the list.
enum SidebarGlass {
    /// nil on macOS 26 and older, and when AppKit lacks one of these private names: then the sidebar material stays.
    static func make(for window: NSWindow, active: @escaping () -> Bool) -> NSView? {
        guard #available(macOS 27.0, *) else { return nil }
        let glass = NSGlassEffectView(), looksActive = Selector(("_hasActiveAppearanceIgnoringKeyFocus")), shadowState = Selector(("_setShadowActiveState"))
        guard ["set_variant:", "_variant", "_windowChangedKeyState"].allSatisfy({ glass.responds(to: Selector(($0))) }),
              let old = class_getInstanceMethod(NSWindow.self, looksActive), let oldShadow = class_getInstanceMethod(NSWindow.self, shadowState) else { return nil }
        glass.setValue(18, forKey: "_variant")
        guard glass.value(forKey: "_variant") as? Int == 18 else { return nil }
        if glass.responds(to: Selector(("set_adaptiveAppearance:"))) { glass.setValue(1, forKey: "_adaptiveAppearance") } // as in AppKit's own sidebar
        glass.cornerRadius = 0
        // The glass asks its window whether that looks active. iFind has to look as active as Messages, so iFind answers. The shadow asks
        // the same; it gets the answer of AppKit, or iFind would throw a larger one on Messages.
        typealias Ask = @convention(c) (NSWindow, Selector) -> Bool
        typealias Set = @convention(c) (NSWindow, Selector) -> Void
        let ask = unsafeBitCast(method_getImplementation(old), to: Ask.self), set = unsafeBitCast(method_getImplementation(oldShadow), to: Set.self)
        var forShadow = false
        let answer: @convention(block) (NSWindow) -> Bool = { forShadow ? ask($0, looksActive) : active() }
        let shadow: @convention(block) (NSWindow) -> Void = { forShadow = true; set($0, shadowState); forShadow = false }
        let panel: AnyClass = type(of: window)
        guard class_addMethod(panel, shadowState, imp_implementationWithBlock(shadow), method_getTypeEncoding(oldShadow)),
              class_addMethod(panel, looksActive, imp_implementationWithBlock(answer), method_getTypeEncoding(old)) else { return nil }
        return glass
    }

    /// After a change of `active`: the glass does not notice it by itself.
    static func refresh(_ glass: NSView?) { glass?.perform(Selector(("_windowChangedKeyState"))) }
}
