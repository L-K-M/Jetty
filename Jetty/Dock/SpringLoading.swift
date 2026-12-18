import Foundation

/// The system's spring-loading setting (System Settings ▸ Accessibility ▸ Pointer
/// Control): whether a folder opens when a drag pauses over it, and after how long.
/// A folder tile springs open in Finder the same way, so a drag can carry on into
/// the folder. `delay(enabled:storedDelay:)` is pure and unit-tested.
enum SpringLoading {

    /// Global-domain keys the setting is stored under. Both are absent until the
    /// user changes the setting.
    static let enabledKey = "com.apple.springing.enabled"
    static let delayKey = "com.apple.springing.delay"

    /// The delay when the user never changed it. macOS doesn't document its own
    /// default, so this stands in for it.
    static let fallbackDelay: TimeInterval = 0.5

    /// The longest delay honoured, so a corrupt value can't park the timer for good.
    static let maximumDelay: TimeInterval = 5

    /// Seconds a drag must pause over a folder tile before it springs open, or nil
    /// when spring-loading is off. `defaults` searches the global domain, as
    /// `UserDefaults.standard` does.
    static func delay(in defaults: UserDefaults) -> TimeInterval? {
        // `bool`/`double(forKey:)` read the stored number whatever its width
        // (`defaults write -g … -float`); the presence checks keep "never set" apart
        // from "set to off" or "set to zero".
        let enabled = defaults.object(forKey: enabledKey) == nil ? nil : defaults.bool(forKey: enabledKey)
        let stored = defaults.object(forKey: delayKey) == nil ? nil : defaults.double(forKey: delayKey)
        return delay(enabled: enabled, storedDelay: stored)
    }

    /// What the stored setting means; nil arguments were never set. Kept apart from
    /// `delay(in:)` so tests don't depend on the Mac's own setting: on macOS every
    /// defaults suite also searches the global domain.
    static func delay(enabled: Bool?, storedDelay: Double?) -> TimeInterval? {
        if enabled == false { return nil }
        guard let value = storedDelay, value.isFinite else { return fallbackDelay }
        return min(max(value, 0), maximumDelay)
    }
}
