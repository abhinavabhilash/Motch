import AppKit
import SwiftUI

/// Owns the transparent `IslandPanel`, keeps it anchored over the notch (or floating pill),
/// and synchronizes hover / click-through behavior with `IslandStateMachine`.
@MainActor
final class IslandPanelController {
    let stateMachine: IslandStateMachine
    private let panel: IslandPanel
    private let hostingView: NSHostingView<IslandView>
    private let hoverMonitor = HoverMonitor()

    init(stateMachine: IslandStateMachine) {
        self.stateMachine = stateMachine

        let panel = IslandPanel(contentRect: stateMachine.geometry.panelFrame)
        self.panel = panel

        let rootView = IslandView(stateMachine: stateMachine)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: stateMachine.geometry.canvasSize)
        hostingView.autoresizingMask = [.width, .height]
        // Clear layer background so only the SwiftUI black shape is drawn.
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = hostingView

        panel.contentView = hostingView

        stateMachine.onStateChange = { [weak self] in
            self?.syncMousePassThrough(cursor: NSEvent.mouseLocation)
        }

        configureHoverMonitor()
    }

    func show() {
        panel.setFrame(stateMachine.geometry.panelFrame, display: true)
        panel.orderFrontRegardless()
        hoverMonitor.start()
        syncMousePassThrough(cursor: NSEvent.mouseLocation)
    }

    func stop() {
        hoverMonitor.stop()
        panel.orderOut(nil)
    }

    /// Re-measures the preferred display (e.g., monitor plugged/unplugged, resolution change, wake).
    func repositionForCurrentScreens() {
        guard let screen = NotchGeometry.preferredScreen() else { return }
        let updated = NotchGeometry.measure(screen: screen)
        stateMachine.updateGeometry(updated)
        panel.setFrame(updated.panelFrame, display: true)
        hostingView.frame = NSRect(origin: .zero, size: updated.canvasSize)
        hostingView.rootView = IslandView(stateMachine: stateMachine)
        syncMousePassThrough(cursor: NSEvent.mouseLocation)
    }

    /// Ensures every transparent pixel outside the visible black island passes clicks straight through.
    private func syncMousePassThrough(cursor: CGPoint) {
        let shouldAcceptClicks: Bool
        switch stateMachine.state {
        case .idle:
            // In idle, the island sits inside the physical notch (or is a passive pill),
            // so pass all clicks straight through to the desktop/menu bar.
            shouldAcceptClicks = false
            panel.allowsKeyFocus = false
            if panel.isKeyWindow {
                panel.resignKey()
            }
        case .peek, .expanded:
            shouldAcceptClicks = stateMachine.interactiveRect.contains(cursor)
            panel.allowsKeyFocus = (stateMachine.state == .expanded)
        }

        if panel.ignoresMouseEvents == shouldAcceptClicks {
            panel.ignoresMouseEvents = !shouldAcceptClicks
        }
    }

    private func configureHoverMonitor() {
        hoverMonitor.onMouseMoved = { [weak self] point in
            guard let self else { return }
            self.stateMachine.handleMouseMoved(to: point)
            self.syncMousePassThrough(cursor: point)
        }

        hoverMonitor.onGlobalClick = { [weak self] point in
            guard let self else { return }
            if self.stateMachine.state != .idle && !self.stateMachine.interactiveRect.contains(point) {
                self.stateMachine.handleOutsideClick()
                self.syncMousePassThrough(cursor: point)
            }
        }

        hoverMonitor.onEscapeKey = { [weak self] in
            self?.stateMachine.dismiss()
        }

        hoverMonitor.onSwipeUp = { [weak self] in
            guard let self, self.stateMachine.state == .expanded else { return }
            self.stateMachine.dismiss()
        }
    }
}
