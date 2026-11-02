import Foundation
import ArasoCore

/// The fixed mode to come back to when switching from the automatic mode, kept in the bundle's
/// user defaults rather than settings.json: a settings change rebuilds every session
/// (`Runtime.generation`), which a mode switch must not do.
enum FixedModeDefaults {
    private static let key = "lastFixedMode"

    static var lastFixedMode: FixedLanguage {
        get { UserDefaults.standard.string(forKey: key).flatMap(FixedLanguage.init(rawValue:)) ?? .korean }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}
