import AppKit
import SwiftUI

/// Owns the transparent `IslandPanel`, keeps it anchored over the notch (or floating pill),
/// handles drag-and-drop via `IslandDropView`, and synchronizes click-through with `IslandStateMachine`.
@MainActor
final class IslandPanelController {
    let stateMachine: IslandStateMachine
    let shelfStore: ShelfStore
    let activityManager: ActivityManager

    private let panel: IslandPanel
    private let dropView: IslandDropView
    private let hostingView: NSHostingView<IslandView>
    private let hoverMonitor = HoverMonitor()

    init(
        stateMachine: IslandStateMachine,
        shelfStore: ShelfStore,
        activityManager: ActivityManager
    ) {
        self.stateMachine = stateMachine
        self.shelfStore = shelfStore
        self.activityManager = activityManager

        let panelFrame = stateMachine.geometry.panelFrame
        let canvasSize = panelFrame.size
        let panel = IslandPanel(contentRect: panelFrame)
        self.panel = panel

        let dropView = IslandDropView(frame: NSRect(origin: .zero, size: canvasSize))
        dropView.autoresizingMask = [.width, .height]
        self.dropView = dropView

        let rootView = IslandView(
            stateMachine: stateMachine,
            shelfStore: shelfStore,
            activityManager: activityManager
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: canvasSize)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.safeAreaRegions = []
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

        stateMachine.onPrimaryClick = { [weak self] in
            self?.activityManager.primaryActivity?.handlePrimaryTap() ?? false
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
        dropView.frame = NSRect(origin: .zero, size: updated.panelFrame.size)
        hostingView.frame = NSRect(origin: .zero, size: updated.panelFrame.size)
        hostingView.rootView = IslandView(
            stateMachine: stateMachine,
            shelfStore: shelfStore,
            activityManager: activityManager
        )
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
            shouldAcceptClicks = true
            panel.allowsKeyFocus = false
        case .peek, .compact, .minimal:
            shouldAcceptClicks = stateMachine.interactiveRect.contains(cursor)
            panel.allowsKeyFocus = false
        case .expanded:
            shouldAcceptClicks = stateMachine.stayOpenRect.contains(cursor)
            panel.allowsKeyFocus = true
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
            if !self.stateMachine.isRestingState && !self.stateMachine.stayOpenRect.contains(point) {
                self.stateMachine.handleOutsideClick()
                self.syncMousePassThrough(cursor: point)
            }
        }

        hoverMonitor.onEscapeKey = { [weak self] in
            guard let self, !self.stateMachine.isRestingState else { return }
            self.stateMachine.dismiss()
        }

        hoverMonitor.onPasteKey = { [weak self] in
            guard let self, self.stateMachine.state == .expanded else { return }
            self.stateMachine.selectTab(.shelf)
            self.shelfStore.addFromPasteboard(.general, sourceLabel: "Paste")
        }

        hoverMonitor.onSwipeUp = { [weak self] in
            guard let self, self.stateMachine.state == .expanded else { return }
            if self.isTimerWheelVisible || self.stateMachine.isDismissCoolingDown { return }
            self.stateMachine.dismiss()
        }

        hoverMonitor.onSwipeSideways = { [weak self] forward in
            guard let self else { return }
            if self.isTimerWheelVisible || self.stateMachine.isDismissCoolingDown { return }
            switch self.stateMachine.state {
            case .minimal:
                self.activityManager.cycleActivity(forward: forward)
            case .expanded:
                // Only switch tabs when not horizontally scrolling a wide Shelf or Activities strip.
                if self.stateMachine.selectedTab == .shelf && self.shelfStore.items.count <= 3 {
                    self.stateMachine.toggleExpandedTab()
                } else if self.stateMachine.selectedTab == .activities && self.activityManager.providers.filter({ self.activityManager.isProviderEnabled($0.id) }).count <= 2 {
                    self.stateMachine.toggleExpandedTab()
                }
            default:
                break
            }
        }
    }

    private var isTimerWheelVisible: Bool {
        guard stateMachine.state == .expanded,
              stateMachine.selectedTab == .activities,
              let timer = activityManager.providers.first(where: { $0.id == "timer" }) as? TimerActivityProvider else {
            return false
        }
        return timer.isShowingCustomInput && !timer.isActive
    }
}
