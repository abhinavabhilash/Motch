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

    /// Extra upward bleed past the screen top edge on notched displays so scaled
    /// resolutions never show a hairline gap while keeping the bottom edge exact.
    var topBleed: CGFloat {
        hasNotch ? 2 : 0
    }

    /// Fixed maximum window canvas size used by the transparent NSPanel.
    /// Keeping the window a constant size lets SwiftUI morph one continuous shape
    /// without resizing an AppKit window per frame.
    let canvasSize: CGSize

    /// Dimensions for Motch's island states.
    let peekSize: CGSize
    let compactSize: CGSize
    let expandedSize: CGSize

    /// Diameter and spacing for the detached circle shown alongside the primary activity in `.minimal`.
    let minimalBadgeSize: CGFloat
    let minimalBadgeGap: CGFloat

    /// Width of each wing beside the physical notch cutout in `.compact` / `.minimal`.
    var compactWingWidth: CGFloat {
        max(52, (compactSize.width - idleWidth) / 2)
    }

    /// Safe top inset inside the expanded card so content clears the physical notch.
    var safeContentTopInset: CGFloat {
        hasNotch ? idleHeight + 8 : 16
    }

    /// Global screen rect for the transparent NSPanel (anchored flush to the top edge,
    /// with a 2 pt upward bleed past `maxY` on notched displays without shifting the bottom edge).
    var panelFrame: CGRect {
        CGRect(
            x: screenFrame.midX - canvasSize.width / 2,
            y: screenFrame.maxY - canvasSize.height,
            width: canvasSize.width,
            height: canvasSize.height + topBleed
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
                // Match the full visible menu bar height when present so the bottom of the
                // island lands right on the top edge of app windows (macOS menu bar is often
                // a few points taller than `safeAreaInsets.top`).
                let menuBarHeight = frame.maxY - screen.visibleFrame.maxY
                if menuBarHeight > safeTop && menuBarHeight <= 48 {
                    measuredHeight = menuBarHeight
                } else {
                    measuredHeight = safeTop
                }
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
        let compactWidth = isNotched ? measuredWidth + 116 : max(196, measuredWidth + 48)
        let compactHeight = measuredHeight
        let expandedWidth = max(520, measuredWidth + 320)
        let expandedHeight = (isNotched ? measuredHeight : 14) + 168
        let minimalBadgeSize = max(28, min(32, measuredHeight - 4))
        let minimalBadgeGap: CGFloat = 8

        // Canvas leaves breathing room around the expanded shape, wheel picker expansion,
        // and detached minimal badge so spring overshoot is never clipped by the NSPanel.
        let canvasWidth = expandedWidth + 112
        let canvasHeight = expandedHeight + topOffset + 150

        return NotchGeometry(
            hasNotch: isNotched,
            screenFrame: frame,
            idleWidth: measuredWidth,
            idleHeight: measuredHeight,
            topOffset: topOffset,
            canvasSize: CGSize(width: canvasWidth, height: canvasHeight),
            peekSize: CGSize(width: peekWidth, height: peekHeight),
            compactSize: CGSize(width: compactWidth, height: compactHeight),
            expandedSize: CGSize(width: expandedWidth, height: expandedHeight),
            minimalBadgeSize: minimalBadgeSize,
            minimalBadgeGap: minimalBadgeGap
        )
    }
}
