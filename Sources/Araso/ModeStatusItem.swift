import Cocoa
import os
import ArasoCore

private let log = Logger(subsystem: "com.nyttastudio.inputmethod.Araso", category: "mode")

/// Araso's own menu bar item showing the mode (A/한, 한 or A), since the input source's
/// icon in the input menu is fixed (the bundle is signed). Its menu switches the mode. Shown
/// while `Settings.menuBarIndicator` is on.
@MainActor enum ModeStatusItem {
    private static var item: NSStatusItem?
    private static var onSelect: ((Mode) -> Void)?
    private static let target = Target()

    /// Shows the item with `mode`'s icon, struck through when the text field in front is paused
    /// (`paused`: the language it types there), or takes it down when `shown` is false.
    /// `colored`: `Settings.menuBarLanguageColors`.
    /// `secure`: a lock in place of the mode, while Secure Event Input keeps keys from Araso, and
    /// what lets it go under the modes in the menu.
    static func update(_ mode: Mode, paused: FixedLanguage?, colored: Bool, shown: Bool,
                       secure: SecureInputWatch.Holder?, onSelect: @escaping (Mode) -> Void) {
        self.onSelect = onSelect
        guard shown else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            if NSApplication.shared.activationPolicy() == .accessory { NSApplication.shared.setActivationPolicy(.prohibited) }
            return
        }
        let item = self.item ?? make()
        let pausedLabel = mode != .auto ? L("Araso: paused")
            : paused == .korean ? L("Araso: paused, typing Korean") : L("Araso: paused, typing English")
        if let secure {
            item.button?.image = lock
            item.button?.setAccessibilityLabel(SecureInputWatch.menuLines(secure)[0])
        } else {
            item.button?.image = image(for: mode, paused: paused, colored: colored)
            item.button?.setAccessibilityLabel(paused != nil ? pausedLabel : PauseHUD.label(for: mode))
        }
        for (index, candidate) in Mode.allCases.enumerated() {
            item.menu?.item(at: index)?.state = candidate == mode ? .on : .off
        }
        if let menu = item.menu { show(secure, in: menu) }
    }

    private static let secureTag = 900

    private static let lock: NSImage? = {
        let image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        image?.isTemplate = true
        return image
    }()

    private static func show(_ secure: SecureInputWatch.Holder?, in menu: NSMenu) {
        for item in menu.items where item.tag == secureTag { menu.removeItem(item) }
        guard let secure else { return }
        let separator = NSMenuItem.separator()
        separator.tag = secureTag
        menu.addItem(separator)
        for line in SecureInputWatch.menuLines(secure) {
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.tag = secureTag
            item.isEnabled = false
            menu.addItem(item)
        }
    }

    /// `mode`'s icon, a template the menu bar tints. `colored`, a fixed mode's letter is in its
    /// color, and paused in the automatic mode the letter of the language typed and the slash are;
    /// the faint letter stays the menu bar's.
    private static func image(for mode: Mode, paused: FixedLanguage?, colored: Bool) -> NSImage? {
        let plain = PauseHUD.icon(for: mode, paused: paused != nil, language: paused)
        guard colored, let plain else { return plain }
        if let paused {
            let name = paused == .korean ? "ArasoAutoPausedKorean" : "ArasoAutoPausedEnglish"
            guard mode == .auto, let rest = PauseHUD.icon(name + "Rest"), let active = PauseHUD.icon(name + "Active") else { return plain }
            return layered([(rest, .menuBar), (active, .language(paused))], size: plain.size)
        }
        guard let language = mode.fixedLanguage else { return plain }
        return layered([(plain, .language(language))], size: plain.size)
    }

    /// What fills a layer, known only when it is drawn: the menu bar goes light and dark with what
    /// is behind it.
    private enum Ink {
        case menuBar, language(FixedLanguage)

        /// A template's color in the menu bar is solid, where `labelColor` is a little see-through.
        /// The languages' colors, not the capsule's: pastel on a dark menu bar, deep on a light one,
        /// since a solid color hardly showed on a mid-blue one (#6080A0, the wallpaper through it).
        @MainActor var color: NSColor {
            switch self {
            case .menuBar: return ModeStatusItem.menuBarIsDark ? .white : .black
            case .language(.korean):
                return ModeStatusItem.menuBarIsDark ? NSColor(srgbRed: 1, green: 0xC9 / 255, blue: 0x8A / 255, alpha: 1)
                    : NSColor(srgbRed: 0xC2 / 255, green: 0x57 / 255, blue: 0, alpha: 1)
            case .language(.english):
                return ModeStatusItem.menuBarIsDark ? NSColor(srgbRed: 0xA8 / 255, green: 0xF0 / 255, blue: 0xB8 / 255, alpha: 1)
                    : NSColor(srgbRed: 0x1B / 255, green: 0x8A / 255, blue: 0x3A / 255, alpha: 1)
            }
        }
    }

    /// The menu bar reads as dark: its templates come out white.
    private static var menuBarIsDark: Bool {
        let appearance = item?.button?.effectiveAppearance ?? NSApplication.shared.effectiveAppearance
        let match = appearance.bestMatch(from: [.aqua, .vibrantLight, .darkAqua, .vibrantDark])
        return match == .darkAqua || match == .vibrantDark
    }

    /// Templates' shapes filled with their inks, one over the other. Drawn each time it is shown
    /// (`cacheMode`), so the colors follow the menu bar between light and dark.
    private static func layered(_ layers: [(shape: NSImage, ink: Ink)], size: NSSize) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            for layer in layers {
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                layer.shape.draw(in: rect)
                MainActor.assumeIsolated { layer.ink.color }.setFill()
                rect.fill(using: .sourceIn)
                context.endTransparencyLayer()
            }
            return true
        }
        image.cacheMode = .never
        return image
    }

    private static func make() -> NSStatusItem {
        // A background-only process (LSBackgroundOnly) gets no place in the menu bar: it has to
        // be an accessory, like a menu bar app, for the item to show. Nothing else changes: the
        // input method still has no Dock icon and no windows of its own that take focus.
        // `NSApplication.shared`, not `NSApp`: the runtime can come up before the app object does.
        let app = NSApplication.shared
        if app.activationPolicy() == .prohibited { app.setActivationPolicy(.accessory) }
        // Narrower than a square item: A/한 fills 19 of its icon's 20 points, and one width for
        // every mode keeps the items beside it from moving on a switch.
        let item = NSStatusBar.system.statusItem(withLength: 19)
        log.info("mode status item made policy=\(app.activationPolicy().rawValue) button=\(item.button != nil)")
        item.button?.image?.isTemplate = true
        let menu = NSMenu()
        for mode in Mode.allCases {
            let entry = NSMenuItem(title: PauseHUD.label(for: mode), action: #selector(Target.choose(_:)), keyEquivalent: "")
            entry.target = target
            entry.representedObject = mode.rawValue
            menu.addItem(entry)
        }
        item.menu = menu
        self.item = item
        return item
    }

    private final class Target: NSObject {
        @MainActor @objc func choose(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let mode = Mode(rawValue: raw) else { return }
            ModeStatusItem.onSelect?(mode)
        }
    }
}
