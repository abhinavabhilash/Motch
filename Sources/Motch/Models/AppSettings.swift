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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
        self.hoverDelay = defaults.object(forKey: Keys.hoverDelay) as? Double ?? 0.15
        self.collapseDelay = defaults.object(forKey: Keys.collapseDelay) as? Double ?? 0.30
        self.peekPadding = defaults.object(forKey: Keys.peekPadding) as? Double ?? 20.0
        self.hapticsEnabled = defaults.object(forKey: Keys.hapticsEnabled) as? Bool ?? true
    }

    func resetDefaults() {
        isEnabled = true
        hoverDelay = 0.15
        collapseDelay = 0.30
        peekPadding = 20.0
        hapticsEnabled = true
    }
}
