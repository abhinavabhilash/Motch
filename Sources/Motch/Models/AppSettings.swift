import Foundation

/// Persisted user preferences for Motch.
/// Uses Observation (`@Observable`) so SwiftUI views update automatically
/// when any setting changes.
@MainActor
@Observable
final class AppSettings {
    private enum Keys {
        static let isEnabled = "motch.isEnabled"
        static let hoverDelay = "motch.hoverDelay"
        static let collapseDelay = "motch.collapseDelay"
        static let peekPadding = "motch.peekPadding"
        static let hapticsEnabled = "motch.hapticsEnabled"
        static let shelfExpiry = "motch.shelfExpiry"
        static let globalStashShortcutEnabled = "motch.globalStashShortcutEnabled"
        static let disabledActivityIDs = "motch.disabledActivityIDs"
    }

    private let defaults: UserDefaults

    /// Master switch to pause hover expansion while keeping the app running.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    /// Time the cursor must linger before expanding from Peek to Expanded (seconds).
    var hoverDelay: Double {
        didSet { defaults.set(hoverDelay, forKey: Keys.hoverDelay) }
    }

    /// Grace period after the cursor leaves before collapsing back to Idle (seconds).
    var collapseDelay: Double {
        didSet { defaults.set(collapseDelay, forKey: Keys.collapseDelay) }
    }

    /// Extra margin (in points) around the notch that triggers the Peek state.
    var peekPadding: Double {
        didSet { defaults.set(peekPadding, forKey: Keys.peekPadding) }
    }

    /// Plays a subtle trackpad tap when the island transitions from Idle to Peek.
    var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled) }
    }

    /// How long unpinned Shelf items remain before expiring automatically.
    var shelfExpiry: ShelfExpiry {
        didSet { defaults.set(shelfExpiry.rawValue, forKey: Keys.shelfExpiry) }
    }

    /// Enables the global ⌥⌘V shortcut that stashes clipboard contents without opening the island.
    var globalStashShortcutEnabled: Bool {
        didSet { defaults.set(globalStashShortcutEnabled, forKey: Keys.globalStashShortcutEnabled) }
    }

    /// Activity provider IDs explicitly turned off by the user (all default to enabled).
    var disabledActivityIDs: Set<String> {
        didSet { defaults.set(Array(disabledActivityIDs).sorted(), forKey: Keys.disabledActivityIDs) }
    }

    func isActivityEnabled(_ id: String) -> Bool {
        !disabledActivityIDs.contains(id)
    }

    func setActivityEnabled(_ id: String, enabled: Bool) {
        if enabled {
            disabledActivityIDs.remove(id)
        } else {
            disabledActivityIDs.insert(id)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
        self.hoverDelay = defaults.object(forKey: Keys.hoverDelay) as? Double ?? 0.15
        self.collapseDelay = defaults.object(forKey: Keys.collapseDelay) as? Double ?? 0.30
        self.peekPadding = defaults.object(forKey: Keys.peekPadding) as? Double ?? 20.0
        self.hapticsEnabled = defaults.object(forKey: Keys.hapticsEnabled) as? Bool ?? true
        if let rawExpiry = defaults.string(forKey: Keys.shelfExpiry),
           let parsed = ShelfExpiry(rawValue: rawExpiry) {
            self.shelfExpiry = parsed
        } else {
            self.shelfExpiry = .twentyFourHours
        }
        self.globalStashShortcutEnabled = defaults.object(forKey: Keys.globalStashShortcutEnabled) as? Bool ?? true
        let storedDisabled = defaults.stringArray(forKey: Keys.disabledActivityIDs) ?? []
        self.disabledActivityIDs = Set(storedDisabled)
    }

    func resetDefaults() {
        isEnabled = true
        hoverDelay = 0.15
        collapseDelay = 0.30
        peekPadding = 20.0
        hapticsEnabled = true
        shelfExpiry = .twentyFourHours
        globalStashShortcutEnabled = true
        disabledActivityIDs = []
    }
}
