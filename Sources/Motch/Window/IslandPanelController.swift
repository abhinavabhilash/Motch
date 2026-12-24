import AppKit
import SwiftUI

/// Owns the transparent `IslandPanel`, keeps it anchored over the notch (or floating pill),
/// handles drag-and-drop via `IslandDropView`, and synchronizes click-through with `IslandStateMachine`.
@MainActor
final class IslandPanelController {
    let stateMachine: IslandStateMachine
    let shelfStore: ShelfStore

    private let panel: IslandPanel
    private let dropView: IslandDropView
    private let hostingView: NSHostingView<IslandView>
    private let hoverMonitor = HoverMonitor()

    init(stateMachine: IslandStateMachine, shelfStore: ShelfStore) {
        self.stateMachine = stateMachine
        self.shelfStore = shelfStore

        let canvasSize = stateMachine.geometry.canvasSize
        let panel = IslandPanel(contentRect: stateMachine.geometry.panelFrame)
        self.panel = panel

        let dropView = IslandDropView(frame: NSRect(origin: .zero, size: canvasSize))
        dropView.autoresizingMask = [.width, .height]
        self.dropView = dropView

        let rootView = IslandView(stateMachine: stateMachine, shelfStore: shelfStore)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: canvasSize)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = hostingView

        dropView.addSubview(hostingView)
        panel.contentView = dropView

        stateMachine.onStateChange = { [weak self] in
            self?.syncMousePassThrough(cursor: NSEvent.mouseLocation)
        }

        stateMachine.onWillExpand = { [weak shelfStore] in
            shelfStore?.pruneExpired()
        }

        configureDropView()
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
        dropView.frame = NSRect(origin: .zero, size: updated.canvasSize)
        hostingView.frame = NSRect(origin: .zero, size: updated.canvasSize)
        hostingView.rootView = IslandView(stateMachine: stateMachine, shelfStore: shelfStore)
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
        case .dropTarget:
            // Keep the panel receiving drag events while the user hovers a drag payload over it.
            shouldAcceptClicks = true
            panel.allowsKeyFocus = false
        case .peek, .expanded:
            shouldAcceptClicks = stateMachine.interactiveRect.contains(cursor)
            panel.allowsKeyFocus = (stateMachine.state == .expanded)
        }

        if panel.ignoresMouseEvents == shouldAcceptClicks {
            panel.ignoresMouseEvents = !shouldAcceptClicks
        }
    }

    private func configureDropView() {
        dropView.onDragEntered = { [weak self] in
            self?.stateMachine.beginDropTarget()
        }

        dropView.onDragExited = { [weak self] in
            self?.stateMachine.endDropTarget()
        }

        dropView.onPerformDrop = { [weak self] pasteboard in
            guard let self else { return false }
            let added = self.shelfStore.addFromPasteboard(pasteboard, sourceLabel: "Drop")
            self.stateMachine.completeDrop(success: added)
            return added
        }
    }

    private func configureHoverMonitor() {
        hoverMonitor.onMouseMoved = { [weak self] point, isDragging in
            guard let self else { return }
            self.stateMachine.handleMouseMoved(to: point, isDragging: isDragging)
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
            guard let self, self.stateMachine.state != .idle else { return }
            self.stateMachine.dismiss()
        }

        hoverMonitor.onPasteKey = { [weak self] in
            guard let self, self.stateMachine.state == .expanded else { return }
            self.shelfStore.addFromPasteboard(.general, sourceLabel: "Paste")
        }

        hoverMonitor.onSwipeUp = { [weak self] in
            guard let self, self.stateMachine.state == .expanded else { return }
            self.stateMachine.dismiss()
        }
    }
}
