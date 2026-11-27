import Foundation

/// Secure Event Input that another process than the app in front keeps on. While it is on, macOS
/// hands Araso no keys (they go to the app as typed) and global hotkeys don't fire (Hammerspoon):
/// `loginwindow` kept it after an unlock, real keys, 2026-11-24. Araso only says who holds it. An
/// input method can't turn it off, and one that tries is shut out (vChewing #628, macOS 27.2).
public enum SecureInputBlock {
    /// The process holding Secure Event Input, unless it is the app in front: that is its own
    /// password field at work, where Araso still gets keys (1Password, real keys, 2026-11-24).
    public static func holder(secureInput: Bool, owner: Int32?, frontmost: Int32?) -> Int32? {
        guard secureInput, let owner, owner != frontmost else { return nil }
        return owner
    }
}

/// When the caret note says it again: for a new holder, else once every `interval`.
public struct SecureInputNotice {
    public let interval: TimeInterval
    private var last: (holder: Int32, at: Date)?

    public init(interval: TimeInterval = 300) {
        self.interval = interval
    }

    public mutating func shouldShow(holder: Int32?, now: Date) -> Bool {
        guard let holder else {
            last = nil
            return false
        }
        if let last, last.holder == holder, now.timeIntervalSince(last.at) < interval { return false }
        last = (holder, now)
        return true
    }
}
