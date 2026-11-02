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

    /// Shows the item with `mode`'s icon, struck through when the text field in front is paused,
    /// or takes it down when `shown` is false.
    static func update(_ mode: Mode, paused: Bool, shown: Bool, onSelect: @escaping (Mode) -> Void) {
        self.onSelect = onSelect
        guard shown else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            if NSApplication.shared.activationPolicy() == .accessory { NSApplication.shared.setActivationPolicy(.prohibited) }
            return
        }
        let item = self.item ?? make()
        item.button?.image = PauseHUD.icon(for: mode, paused: paused)
        item.button?.setAccessibilityLabel(paused ? L("Araso: paused") : PauseHUD.label(for: mode))
        for (index, candidate) in Mode.allCases.enumerated() {
            item.menu?.item(at: index)?.state = candidate == mode ? .on : .off
        }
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
