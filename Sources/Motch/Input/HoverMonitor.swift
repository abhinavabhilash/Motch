import AppKit

/// Event-driven mouse, click, scroll, and Escape monitor.
/// Uses AppKit event monitors instead of polling timers so idle CPU stays near 0%.
@MainActor
final class HoverMonitor {
    private var globalMonitors: [Any] = []
    private var localMonitors: [Any] = []

    var onMouseMoved: ((CGPoint) -> Void)?
    var onGlobalClick: ((CGPoint) -> Void)?
    var onEscapeKey: (() -> Void)?
    var onSwipeUp: (() -> Void)?

    /// Cumulative upward scroll delta used to detect a deliberate swipe-up gesture.
    private var upwardScrollAccumulator: CGFloat = 0

    func start() {
        guard globalMonitors.isEmpty && localMonitors.isEmpty else { return }

        // Global mouse movement works without Accessibility permissions.
        if let moveGlobal = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onMouseMoved?(point)
            }
        }) {
            globalMonitors.append(moveGlobal)
        }

        // Detect clicks outside our panel so an expanded island collapses immediately.
        if let clickGlobal = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onGlobalClick?(point)
            }
        }) {
            globalMonitors.append(clickGlobal)
        }

        // Local movement covers events when the pointer is directly over the island.
        if let moveLocal = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] event in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onMouseMoved?(point)
            }
            return event
        }) {
            localMonitors.append(moveLocal)
        }

        // Local Escape closes the expanded island when the panel has focus.
        if let keyLocal = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if event.keyCode == 53 { // Escape
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let onEscapeKey = self.onEscapeKey else { return false }
                    onEscapeKey()
                    return true
                }
                return handled ? nil : event
            }
            return event
        }) {
            localMonitors.append(keyLocal)
        }

        // Trackpad swipe up (scroll upward on the expanded island) collapses it.
        if let scrollLocal = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            let deltaY = event.scrollingDeltaY
            let phase = event.phase
            MainActor.assumeIsolated {
                self?.handleScroll(deltaY: deltaY, phase: phase)
            }
            return event
        }) {
            localMonitors.append(scrollLocal)
        }
    }

    func stop() {
        for monitor in globalMonitors {
            NSEvent.removeMonitor(monitor)
        }
        for monitor in localMonitors {
            NSEvent.removeMonitor(monitor)
        }
        globalMonitors.removeAll()
        localMonitors.removeAll()
    }

    private func handleScroll(deltaY: CGFloat, phase: NSEvent.Phase) {
        if phase == .began || phase == .ended || phase == .cancelled {
            upwardScrollAccumulator = 0
        }
        if deltaY > 0 {
            upwardScrollAccumulator += deltaY
            if upwardScrollAccumulator > 28 {
                upwardScrollAccumulator = 0
                onSwipeUp?()
            }
        } else if deltaY < -4 {
            upwardScrollAccumulator = 0
        }
    }

    deinit {
        // Monitors are normally stopped explicitly from AppDelegate before teardown.
    }
}
