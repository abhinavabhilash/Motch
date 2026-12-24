import SwiftUI

/// Common contract implemented by every live activity shown in Motch.
/// Keeping each activity isolated behind this protocol ensures one failing
/// provider cannot take down the app and makes new providers easy to add.
@MainActor
protocol ActivityProvider: AnyObject {
    /// Stable identifier used for settings persistence and SwiftUI identity.
    var id: String { get }

    /// Human-readable name displayed in Settings and accessibility labels.
    var displayName: String { get }

    /// Higher priority claims the primary attached compact slot.
    var priority: Int { get }

    /// True while this activity should appear in the notch (compact / minimal).
    var isActive: Bool { get }

    /// Accent color for this activity (one accent color per activity per design rules).
    var accentColor: Color { get }

    /// Optional normalized value (0.0...1.0) rendered as an illuminated edge around the island.
    var edgeProgress: Double? { get }

    /// True while the activity is actively alerting (for example, a ringing timer alarm).
    var isAlerting: Bool { get }

    /// Invoked whenever `isActive`, `isAlerting`, or displayed values change.
    var onChange: (() -> Void)? { get set }

    func start()
    func stop()

    /// Handles a direct click on the compact/minimal island before expanding.
    /// Return `true` if handled (e.g. silencing a ringing timer alarm).
    func handlePrimaryTap() -> Bool

    /// Opens the related app or System Settings pane when requested.
    func openSourceApp()

    /// Left-wing view beside the notch in `.compact` and `.minimal` states.
    func makeCompactLeading() -> AnyView

    /// Right-wing view beside the notch in `.compact` and `.minimal` states.
    func makeCompactTrailing() -> AnyView

    /// Content rendered inside the small detached circle in `.minimal` state.
    func makeMinimalBadge() -> AnyView

    /// Rich interactive card rendered inside the expanded island.
    func makeExpandedView() -> AnyView
}

extension ActivityProvider {
    var edgeProgress: Double? { nil }
    var isAlerting: Bool { false }
    func handlePrimaryTap() -> Bool { false }
    func openSourceApp() {}
}
