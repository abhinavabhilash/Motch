import AppKit

/// Describes the physical notch (or floating pill fallback) for a specific display.
/// All measurements are derived dynamically from AppKit screen metrics — never hard-coded pixels.
struct NotchGeometry: Equatable, Sendable {
    /// True on MacBook Air M2+ and notched 14"/16" MacBook Pros.
    let hasNotch: Bool

    /// Full frame of the target screen in global AppKit coordinates (origin bottom-left).
    let screenFrame: CGRect

    /// Width of the notch cutout (or idle pill width on non-notched displays).
    let idleWidth: CGFloat

    /// Height of the notch cutout (or idle pill height on non-notched displays).
    let idleHeight: CGFloat

    /// Gap between the top edge of the screen and the top of the floating pill.
    /// Zero for notched screens so the island merges straight into the bezel.
    let topOffset: CGFloat

    /// Fixed maximum window canvas size used by the transparent NSPanel.
    /// Keeping the window a constant size lets SwiftUI morph one continuous shape
    /// without resizing an AppKit window per frame.
    let canvasSize: CGSize

    /// Dimensions for the three v0.1 states.
    let peekSize: CGSize
    let expandedSize: CGSize

    /// Safe top inset inside the expanded card so content clears the physical notch.
    var safeContentTopInset: CGFloat {
        hasNotch ? idleHeight + 8 : 16
    }

    /// Global screen rect for the transparent NSPanel (anchored at top-centre).
    var panelFrame: CGRect {
        CGRect(
            x: screenFrame.midX - canvasSize.width / 2,
            y: screenFrame.maxY - canvasSize.height,
            width: canvasSize.width,
            height: canvasSize.height
        )
    }

    /// Returns the rendered island rect in global screen coordinates for a given state size.
    /// This exact rect is used for both hover hit-testing and click-through toggling.
    func hitRect(for size: CGSize) -> CGRect {
        CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - topOffset - size.height,
            width: size.width,
            height: size.height
        )
    }

    /// Human-readable description shown in the menu bar and Settings.
    var summary: String {
        let mode = hasNotch ? "Notch" : "Floating Pill"
        return "\(mode) • \(Int(round(idleWidth)))×\(Int(round(idleHeight))) pt"
    }

    /// Picks the best screen to host Motch: prefers a notched built-in display,
    /// falling back to the primary screen (floating pill mode).
    static func preferredScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// Measures the notch (or constructs a top-centre floating pill) for `screen`.
    static func measure(screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        let leftAux = screen.auxiliaryTopLeftArea
        let rightAux = screen.auxiliaryTopRightArea

        let isNotched: Bool
        let measuredWidth: CGFloat
        let measuredHeight: CGFloat
        let topOffset: CGFloat

        if safeTop > 0, let leftAux, let rightAux {
            // Standard macOS formula: the notch is the gap between the left and right auxiliary areas.
            let rawGap = frame.width - leftAux.width - rightAux.width
            // Guard against unusual scaled/virtual display metrics producing tiny or huge widths.
            if rawGap > 80 && rawGap < 400 {
                isNotched = true
                measuredWidth = rawGap
                measuredHeight = safeTop
                topOffset = 0
            } else {
                isNotched = false
                measuredWidth = 148
                measuredHeight = 30
                topOffset = 6
            }
        } else {
            // Non-notched display (external monitor, Mac mini, iMac, 13" M2 MacBook Pro).
            isNotched = false
            measuredWidth = 148
            measuredHeight = 30
            topOffset = 6
        }

        // State sizes scale cleanly relative to the measured notch/pill.
        let peekWidth = measuredWidth + 32
        let peekHeight = measuredHeight + 10
        let expandedWidth = max(388, measuredWidth + 180)
        let expandedHeight = (isNotched ? measuredHeight : 14) + 132

        // Canvas leaves breathing room around the expanded shape so spring overshoot
        // and concave top ears are never clipped by the NSPanel bounds.
        let canvasWidth = expandedWidth + 80
        let canvasHeight = expandedHeight + topOffset + 48

        return NotchGeometry(
            hasNotch: isNotched,
            screenFrame: frame,
            idleWidth: measuredWidth,
            idleHeight: measuredHeight,
            topOffset: topOffset,
            canvasSize: CGSize(width: canvasWidth, height: canvasHeight),
            peekSize: CGSize(width: peekWidth, height: peekHeight),
            expandedSize: CGSize(width: expandedWidth, height: expandedHeight)
        )
    }
}
