import Cocoa
import Carbon
import os
import ArasoCore

private let log = Logger(subsystem: "com.nyttastudio.inputmethod.Araso", category: "secure")

/// Which process keeps Secure Event Input on against Araso (`SecureInputBlock`), for the caret note,
/// the menu bar item and the input menu. Polled, since it starts and ends with no call into Araso.
@MainActor enum SecureInputWatch {
    struct Holder: Equatable {
        let pid: Int32
        let name: String
        /// `loginwindow` is also what the system names when another app's password prompt held it
        /// (vChewing #534: VS Code's ssh prompt).
        let isLoginWindow: Bool
    }

    private(set) static var holder: Holder?
    private static var notice = SecureInputNotice()
    private static var timer: Timer?
    private static var changed: (() -> Void)?

    static func start(onChange: @escaping () -> Void) {
        changed = onChange
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { _ = refresh() }
        }
        _ = refresh()
    }

    /// The holder now, the menu bar item following a change.
    static func refresh() -> Holder? {
        let next = current()
        guard next != holder else { return next }
        if let next {
            log.notice("secure input held by \(next.name, privacy: .public) pid=\(next.pid)")
        } else if let holder {
            log.notice("secure input let go by \(holder.name, privacy: .public) pid=\(holder.pid)")
        }
        holder = next
        changed?()
        return next
    }

    private static func current() -> Holder? {
        guard IsSecureEventInputEnabled() else { return nil }
        let owner = (CGSessionCopyCurrentDictionary() as? [String: Any])?["kCGSSessionSecureInputPID"] as? NSNumber
        guard let pid = SecureInputBlock.holder(secureInput: true, owner: owner?.int32Value,
                                                frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        else { return nil }
        let app = NSRunningApplication(processIdentifier: pid)
        return Holder(pid: pid, name: app?.localizedName ?? processName(pid) ?? "PID \(pid)",
                      isLoginWindow: app?.bundleIdentifier == "com.apple.loginwindow")
    }

    private static func processName(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Says so under the caret as a text field comes to the front, not again for the same holder
    /// for a while (`SecureInputNotice`). True when it did.
    static func note(caret: NSRect) -> Bool {
        let holder = refresh()
        guard notice.shouldShow(holder: holder?.pid, now: Date()), let holder else { return false }
        StripHUD.note(L("🔒 Secure input on (%@): Araso gets no keys", holder.name), word: caret, neutral: true)
        return true
    }

    /// Who holds it and what lets it go, for a menu.
    static func menuLines(_ holder: Holder) -> [String] {
        var lines = [L("🔒 Secure input on (%@): Araso gets no keys", holder.name)]
        if holder.isLoginWindow {
            lines.append(L("Another app may hold it: a password manager, sudo or ssh in a terminal"))
        }
        lines.append(L("Close its password field or window, or quit it"))
        lines.append(L("Or lock the screen and unlock it, or log out"))
        return lines
    }
}
