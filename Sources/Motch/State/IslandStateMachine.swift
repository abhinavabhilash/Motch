import AppKit

/// The visual states of the Motch island.
/// Future milestones will add `.compact`, `.minimal`, and `.dropTarget` here.
enum IslandState: Equatable, Sendable {
    /// Matches the physical notch exactly (or a quiet pill on non-notched displays).
    case idle
    /// Cursor is nearby (~20 pt); island grows slightly with a light haptic tap.
    case peek
    /// Cursor hovered for the configured delay (or user opened manually); full card visible.
    case expanded
}

/// Central state machine driving Motch's shape, content visibility, and timing.
/// All transitions happen on `@MainActor` so SwiftUI and AppKit stay strictly in sync.
@MainActor
@Observable
final class IslandStateMachine {
    private(set) var state: IslandState = .idle

    /// True once the shape has expanded enough for interior content to fade in.
    private(set) var isContentVisible: Bool = false

    /// Updated whenever macOS Accessibility "Reduce Motion" changes.
    private(set) var reduceMotion: Bool

    /// Measured geometry of the active display's notch or floating pill.
    private(set) var geometry: NotchGeometry

    let settings: AppSettings

    /// Notified whenever the rendered island size or hit-test zone changes,
    /// so the panel controller can keep `ignoresMouseEvents` accurate.
    var onStateChange: (() -> Void)?

    private var expandTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var contentFadeTask: Task<Void, Never>?

    /// Prevents immediate re-opening if the user explicitly collapsed via Esc or swipe up
    /// while the cursor is still sitting on top of the notch.
    private var suppressHoverUntilExit: Bool = false

    init(geometry: NotchGeometry, settings: AppSettings) {
        self.geometry = geometry
        self.settings = settings
        self.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var currentSize: CGSize {
        switch state {
        case .idle:
            return CGSize(width: geometry.idleWidth, height: geometry.idleHeight)
        case .peek:
            return geometry.peekSize
        case .expanded:
            return geometry.expandedSize
        }
    }

    /// Global screen rect for the currently visible black island shape.
    var interactiveRect: CGRect {
        geometry.hitRect(for: currentSize)
    }

    /// Expanded trigger zone around the notch that wakes the island from `.idle` to `.peek`.
    var peekTriggerRect: CGRect {
        let base = geometry.hitRect(for: CGSize(width: geometry.idleWidth, height: geometry.idleHeight))
        let pad = CGFloat(settings.peekPadding)
        return CGRect(
            x: base.minX - pad,
            y: base.minY - pad,
            width: base.width + pad * 2,
            height: base.height + pad + 4
        )
    }

    /// Updates screen geometry after display changes, sleep/wake, or plugging in a monitor.
    func updateGeometry(_ newGeometry: NotchGeometry) {
        guard geometry != newGeometry else { return }
        geometry = newGeometry
        collapseImmediately(requireExit: false)
    }

    func updateReduceMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Feeds the latest cursor location (in global AppKit screen coordinates).
    func handleMouseMoved(to point: CGPoint) {
        guard settings.isEnabled else {
            if state != .idle {
                collapseImmediately(requireExit: false)
            }
            return
        }

        switch state {
        case .idle:
            if peekTriggerRect.contains(point) {
                guard !suppressHoverUntilExit else { return }
                cancelTimers()
                transition(to: .peek, triggerHaptic: true)
                scheduleExpand()
            } else {
                suppressHoverUntilExit = false
            }

        case .peek:
            // Keep peeking while inside either the trigger zone or the slightly larger peek shape.
            if peekTriggerRect.contains(point) || interactiveRect.insetBy(dx: -8, dy: -8).contains(point) {
                collapseTask?.cancel()
                collapseTask = nil
                if expandTask == nil {
                    scheduleExpand()
                }
            } else {
                expandTask?.cancel()
                expandTask = nil
                scheduleCollapse()
            }

        case .expanded:
            // Give a small margin around the expanded card so edge clicks never collapse it.
            if interactiveRect.insetBy(dx: -10, dy: -10).contains(point) {
                collapseTask?.cancel()
                collapseTask = nil
            } else {
                scheduleCollapse()
            }
        }
    }

    /// Clicking the island while peeking opens it immediately.
    func handleIslandClick() {
        guard settings.isEnabled else { return }
        switch state {
        case .idle, .peek:
            expandImmediately()
        case .expanded:
            break
        }
    }

    /// Clicking anywhere outside the island collapses it at once.
    func handleOutsideClick() {
        guard state != .idle else { return }
        collapseImmediately(requireExit: false)
    }

    /// Pressing Escape or swiping up collapses and waits for the cursor to leave before re-opening.
    func dismiss() {
        guard state != .idle else { return }
        collapseImmediately(requireExit: true)
    }

    /// Manual toggle exposed in the menu bar for testing and accessibility.
    func toggleExpanded() {
        if state == .expanded {
            collapseImmediately(requireExit: true)
        } else {
            suppressHoverUntilExit = false
            expandImmediately()
        }
    }

    func expandImmediately() {
        cancelTimers()
        transition(to: .expanded, triggerHaptic: state == .idle)
    }

    func collapseImmediately(requireExit: Bool) {
        cancelTimers()
        suppressHoverUntilExit = requireExit
        transition(to: .idle, triggerHaptic: false)
    }

    private func scheduleExpand() {
        let delay = max(0.0, settings.hoverDelay)
        expandTask?.cancel()
        expandTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self, self.state == .peek else { return }
            self.expandTask = nil
            self.transition(to: .expanded, triggerHaptic: false)
        }
    }

    private func scheduleCollapse() {
        guard collapseTask == nil else { return }
        let delay = max(0.0, settings.collapseDelay)
        collapseTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self else { return }
            self.collapseTask = nil
            self.transition(to: .idle, triggerHaptic: false)
        }
    }

    private func transition(to newState: IslandState, triggerHaptic: Bool) {
        guard state != newState else { return }
        state = newState

        // Hide content immediately on collapse so text never clips against a shrinking shape.
        // Fade content in shortly after the spring begins growing on expand.
        contentFadeTask?.cancel()
        contentFadeTask = nil

        if newState == .expanded {
            if reduceMotion {
                isContentVisible = true
            } else {
                isContentVisible = false
                contentFadeTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(90))
                    guard !Task.isCancelled, let self, self.state == .expanded else { return }
                    self.isContentVisible = true
                }
            }
        } else {
            isContentVisible = false
        }

        if triggerHaptic && settings.hapticsEnabled {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }

        onStateChange?()
    }

    private func cancelTimers() {
        expandTask?.cancel()
        expandTask = nil
        collapseTask?.cancel()
        collapseTask = nil
    }
}
