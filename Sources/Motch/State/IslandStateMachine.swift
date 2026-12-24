import AppKit

/// Active tab shown inside the expanded Motch card.
enum ExpandedTab: String, CaseIterable, Identifiable, Sendable {
    case shelf
    case activities

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shelf: return "Shelf"
        case .activities: return "Activities"
        }
    }
}

/// The visual states of the Motch island.
enum IslandState: Equatable, Sendable {
    /// Nothing active: matches the physical notch exactly (or a quiet pill on non-notched displays).
    case idle
    /// Cursor is nearby (~20 pt) while idle: grows slightly with a light haptic tap.
    case peek
    /// One activity active: attached wings with icon on left, value on right.
    case compact
    /// Two or more activities active: primary attached, secondary as a detached circle.
    case minimal
    /// File, image, link, or text is dragged near the notch; opens at once and highlights.
    case dropTarget
    /// Cursor hovered for the configured delay (or user opened manually); full card visible.
    case expanded
}

/// Central state machine driving Motch's shape, content visibility, resting state, and timing.
/// All transitions happen on `@MainActor` so SwiftUI and AppKit stay strictly in sync.
@MainActor
@Observable
final class IslandStateMachine {
    private(set) var state: IslandState = .idle

    /// Active tab inside `.expanded`. Switched via click or two-finger sideways swipe.
    var selectedTab: ExpandedTab = .shelf

    /// Single source of truth for whether the expanded card should use the taller picker layout.
    var isShowingTallContent: (() -> Bool)?

    /// Convenience read used by both layout and hit-testing so rendered height and `interactiveRect`
    /// can never drift out of sync.
    var isTallExpanded: Bool {
        state == .expanded && (isShowingTallContent?() == true)
    }

    /// Extra height added to `.expanded` when the Timer wheel picker is open.
    static let pickerExtraHeight: CGFloat = 96

    /// Temporary rect preserving hover and click stability right after the wheel picker collapses back down.
    private var holdRectAfterShrink: CGRect?

    /// Short grace period blocking accidental outside-click / swipe-up dismissal right after picker shrink.
    private var dismissCooldownUntil: Date = .distantPast

    var isDismissCoolingDown: Bool {
        Date() < dismissCooldownUntil
    }

    /// Union of the live `interactiveRect` and any active post-shrink hold rect.
    var stayOpenRect: CGRect {
        if let holdRect = holdRectAfterShrink {
            return interactiveRect.union(holdRect)
        }
        return interactiveRect
    }

    /// Call right before/when closing the tall wheel picker so the cursor stays safely protected.
    func beginShrinkHold() {
        guard state == .expanded else { return }
        collapseTask?.cancel()
        collapseTask = nil
        holdRectAfterShrink = geometry.hitRect(
            for: CGSize(width: geometry.expandedSize.width, height: geometry.expandedSize.height + Self.pickerExtraHeight)
        )
        dismissCooldownUntil = Date().addingTimeInterval(0.6)
        onStateChange?()
    }

    func notifyTallLayoutChanged() {
        if isShowingTallContent?() == true {
            holdRectAfterShrink = nil
        }
        onStateChange?()
    }

    /// True once the shape has expanded enough for interior content to fade in.
    private(set) var isContentVisible: Bool = false

    /// Brief toast message shown below the notch after `⌥⌘V` without opening the card.
    private(set) var toastFeedback: ShelfFeedback?

    /// Updated whenever macOS Accessibility "Reduce Motion" changes.
    private(set) var reduceMotion: Bool

    /// Measured geometry of the active display's notch or floating pill.
    private(set) var geometry: NotchGeometry

    /// Number of currently active enabled live activities (drives `.idle` / `.compact` / `.minimal`).
    private(set) var activeActivityCount: Int = 0

    let settings: AppSettings

    /// Notified whenever the rendered island size or hit-test zone changes,
    /// so the panel controller can keep `ignoresMouseEvents` accurate.
    var onStateChange: (() -> Void)?

    /// Called right before showing the expanded card so expired items are pruned on open.
    var onWillExpand: (() -> Void)?

    /// Gives the active primary activity first chance to handle a direct tap (e.g. stopping a ringing alarm).
    var onPrimaryClick: (() -> Bool)?

    private var expandTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var contentFadeTask: Task<Void, Never>?
    private var toastClearTask: Task<Void, Never>?

    /// Prevents immediate re-opening if the user explicitly collapsed via Esc or swipe up
    /// while the cursor is still sitting on top of the notch.
    private var suppressHoverUntilExit: Bool = false

    /// Tracks whether the user is currently dragging something over the drop zone.
    private var isDropActive: Bool = false

    init(geometry: NotchGeometry, settings: AppSettings) {
        self.geometry = geometry
        self.settings = settings
        self.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Resting state when not hovering, dragging, or expanded.
    var restingState: IslandState {
        switch activeActivityCount {
        case 0: return .idle
        case 1: return .compact
        default: return .minimal
        }
    }

    var isRestingState: Bool {
        state == .idle || state == .compact || state == .minimal
    }

    var currentSize: CGSize {
        switch state {
        case .idle:
            if toastFeedback != nil {
                return CGSize(width: max(geometry.idleWidth + 88, 260), height: geometry.idleHeight + 28)
            }
            return CGSize(width: geometry.idleWidth, height: geometry.idleHeight)
        case .peek:
            if toastFeedback != nil {
                return CGSize(width: max(geometry.peekSize.width + 64, 260), height: geometry.idleHeight + 28)
            }
            return geometry.peekSize
        case .compact, .minimal:
            if toastFeedback != nil {
                return CGSize(width: max(geometry.compactSize.width, 280), height: geometry.compactSize.height + 28)
            }
            return geometry.compactSize
        case .dropTarget:
            return CGSize(width: geometry.expandedSize.width, height: geometry.expandedSize.height - 20)
        case .expanded:
            let extraHeight: CGFloat = isTallExpanded ? Self.pickerExtraHeight : 0
            return CGSize(width: geometry.expandedSize.width, height: geometry.expandedSize.height + extraHeight)
        }
    }

    /// Global screen rect for the currently visible black island shape
    /// (includes the detached minimal badge when two or more activities are active).
    var interactiveRect: CGRect {
        let base = geometry.hitRect(for: currentSize)
        if state == .minimal {
            let extra = geometry.minimalBadgeGap + geometry.minimalBadgeSize + 14
            return CGRect(x: base.minX, y: base.minY, width: base.width + extra, height: base.height)
        }
        return base
    }

    /// Expanded trigger zone around the resting shape that wakes the island on hover.
    var hoverTriggerRect: CGRect {
        let baseSize: CGSize
        switch restingState {
        case .compact, .minimal:
            baseSize = geometry.compactSize
        default:
            baseSize = CGSize(width: geometry.idleWidth, height: geometry.idleHeight)
        }
        let base = geometry.hitRect(for: baseSize)
        let pad = CGFloat(settings.peekPadding)
        let extraRight: CGFloat = restingState == .minimal ? (geometry.minimalBadgeGap + geometry.minimalBadgeSize + 14) : 0
        return CGRect(
            x: base.minX - pad,
            y: base.minY - pad,
            width: base.width + pad * 2 + extraRight,
            height: base.height + pad + 4
        )
    }

    /// Slightly wider trigger zone used while dragging files/text toward the notch.
    var dropTriggerRect: CGRect {
        let base = geometry.hitRect(for: CGSize(width: geometry.idleWidth, height: geometry.idleHeight))
        return CGRect(
            x: base.minX - 64,
            y: base.minY - 52,
            width: base.width + 128,
            height: base.height + 56
        )
    }

    /// Updates screen geometry after display changes, sleep/wake, or plugging in a monitor.
    func updateGeometry(_ newGeometry: NotchGeometry) {
        guard geometry != newGeometry else { return }
        geometry = newGeometry
        collapseImmediately(requireExit: false)
    }

    /// Updates resting state whenever activities start, stop, or toggle in Settings.
    func updateActiveActivityCount(_ count: Int) {
        activeActivityCount = max(0, count)
        if isRestingState && state != restingState {
            transition(to: restingState, triggerHaptic: false)
        } else {
            onStateChange?()
        }
    }

    func updateReduceMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func selectTab(_ tab: ExpandedTab) {
        selectedTab = tab
        onStateChange?()
    }

    func toggleExpandedTab() {
        selectTab(selectedTab == .shelf ? .activities : .shelf)
    }

    /// Feeds the latest cursor location (in global AppKit screen coordinates).
    func handleMouseMoved(to point: CGPoint, isDragging: Bool) {
        guard settings.isEnabled else {
            if !isRestingState {
                collapseImmediately(requireExit: false)
            }
            return
        }

        // During a drag gesture from outside, open immediately as a drop target when entering the zone.
        // Do not hijack `.expanded` so dragging a tile out of the Shelf works cleanly.
        if isDragging && state != .expanded {
            if dropTriggerRect.contains(point) || (isDropActive && interactiveRect.insetBy(dx: -16, dy: -16).contains(point)) {
                if state != .dropTarget {
                    beginDropTarget()
                }
                return
            } else if isDropActive {
                endDropTarget()
                return
            }
        } else if !isDragging && isDropActive {
            endDropTarget()
        }

        switch state {
        case .idle:
            if hoverTriggerRect.contains(point) {
                guard !suppressHoverUntilExit else { return }
                cancelTimers()
                transition(to: .peek, triggerHaptic: true)
                scheduleExpand()
            } else {
                suppressHoverUntilExit = false
            }

        case .compact, .minimal:
            if hoverTriggerRect.contains(point) {
                guard !suppressHoverUntilExit else { return }
                if expandTask == nil {
                    scheduleExpand()
                }
            } else {
                suppressHoverUntilExit = false
                expandTask?.cancel()
                expandTask = nil
            }

        case .peek:
            if hoverTriggerRect.contains(point) || interactiveRect.insetBy(dx: -8, dy: -8).contains(point) {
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

        case .dropTarget:
            break

        case .expanded:
            if interactiveRect.insetBy(dx: -10, dy: -10).contains(point) {
                if !isDismissCoolingDown {
                    holdRectAfterShrink = nil
                }
                collapseTask?.cancel()
                collapseTask = nil
            } else if let holdRect = holdRectAfterShrink, holdRect.insetBy(dx: -10, dy: -10).contains(point) {
                collapseTask?.cancel()
                collapseTask = nil
            } else if isDismissCoolingDown {
                collapseTask?.cancel()
                collapseTask = nil
            } else {
                holdRectAfterShrink = nil
                scheduleCollapse()
            }
        }
    }

    /// Opens immediately into the highlighted drop target state.
    func beginDropTarget() {
        cancelTimers()
        isDropActive = true
        suppressHoverUntilExit = false
        transition(to: .dropTarget, triggerHaptic: state == .idle)
    }

    /// Leaves the drop target state back to resting state after a drag moves away or cancels.
    func endDropTarget() {
        guard isDropActive || state == .dropTarget else { return }
        isDropActive = false
        if state == .dropTarget {
            scheduleCollapse()
        }
    }

    /// Called right after a successful drop onto the shelf so the user sees the new tile.
    func completeDrop(success: Bool) {
        isDropActive = false
        cancelTimers()
        if success {
            selectedTab = .shelf
            onWillExpand?()
            transition(to: .expanded, triggerHaptic: true)
        } else {
            transition(to: restingState, triggerHaptic: false)
        }
    }

    /// Displays a subtle transient toast under the notch without expanding the full card
    /// (used when stashing via global `⌥⌘V` shortcut).
    func showTransientFeedback(_ feedback: ShelfFeedback) {
        if settings.hapticsEnabled {
            let pattern: NSHapticFeedbackManager.FeedbackPattern = feedback.tone == .warning ? .levelChange : .alignment
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }

        // If the card is already open, ShelfStore shows the notice inside the header.
        guard isRestingState || state == .peek else { return }

        toastFeedback = feedback
        onStateChange?()
        toastClearTask?.cancel()
        toastClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.35))
            guard !Task.isCancelled, let self else { return }
            if self.toastFeedback?.id == feedback.id {
                self.toastFeedback = nil
                self.onStateChange?()
            }
        }
    }

    /// Clicking the island while resting or peeking opens it immediately,
    /// unless the primary activity handles the tap (such as silencing a ringing timer).
    func handleIslandClick() {
        guard settings.isEnabled else { return }
        if (state == .compact || state == .minimal || state == .peek), (onPrimaryClick?() == true) {
            return
        }
        switch state {
        case .idle, .peek:
            expandImmediately()
        case .compact, .minimal:
            selectedTab = .activities
            expandImmediately()
        case .dropTarget, .expanded:
            break
        }
    }

    /// Clicking anywhere outside the island collapses it back to its resting state.
    func handleOutsideClick() {
        guard !isRestingState else { return }
        if isDismissCoolingDown { return }
        holdRectAfterShrink = nil
        collapseImmediately(requireExit: false)
    }

    /// Pressing Escape or swiping up collapses to resting state until the cursor exits.
    func dismiss() {
        guard !isRestingState else { return }
        holdRectAfterShrink = nil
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
        isDropActive = false
        onWillExpand?()
        transition(to: .expanded, triggerHaptic: state == .idle)
    }

    func collapseImmediately(requireExit: Bool) {
        cancelTimers()
        isDropActive = false
        suppressHoverUntilExit = requireExit
        transition(to: restingState, triggerHaptic: false)
    }

    private func scheduleExpand() {
        let delay = max(0.0, settings.hoverDelay)
        expandTask?.cancel()
        expandTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self,
                  self.state == .peek || self.state == .compact || self.state == .minimal else { return }
            self.expandTask = nil
            if self.state == .compact || self.state == .minimal {
                self.selectedTab = .activities
            }
            self.onWillExpand?()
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
            self.isDropActive = false
            self.transition(to: self.restingState, triggerHaptic: false)
        }
    }

    private func transition(to newState: IslandState, triggerHaptic: Bool) {
        guard state != newState else { return }
        state = newState

        if newState == .expanded || newState == .dropTarget {
            toastFeedback = nil
            toastClearTask?.cancel()
        }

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
            holdRectAfterShrink = nil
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
