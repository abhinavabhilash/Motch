import AppKit

/// Event-driven mouse, drag, click, scroll, paste (`⌘V`), and Escape monitor.
/// Uses AppKit event monitors instead of polling timers so idle CPU stays near 0%.
@MainActor
final class HoverMonitor {
    private var globalMonitors: [Any] = []
    private var localMonitors: [Any] = []

    var onMouseMoved: ((CGPoint, Bool) -> Void)?
    var onGlobalClick: ((CGPoint) -> Void)?
    var onEscapeKey: (() -> Void)?
    var onPasteKey: (() -> Void)?
    var onSwipeUp: (() -> Void)?
    /// Fires when the user performs a two-finger horizontal swipe (`true` = swipe left/next, `false` = swipe right/previous).
    var onSwipeSideways: ((Bool) -> Void)?

    /// Cumulative scroll deltas used to detect deliberate swipe gestures.
    private var upwardScrollAccumulator: CGFloat = 0
    private var horizontalScrollAccumulator: CGFloat = 0
    private var horizontalSwipeTriggered: Bool = false

    func start() {
        guard globalMonitors.isEmpty && localMonitors.isEmpty else { return }

        // Global mouse movement (non-drag).
        if let moveGlobal = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onMouseMoved?(point, false)
            }
        }) {
            globalMonitors.append(moveGlobal)
        }

        // Global drag movement wakes the drop target when files/text approach the notch.
        if let dragGlobal = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] _ in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onMouseMoved?(point, true)
            }
        }) {
            globalMonitors.append(dragGlobal)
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
        if let moveLocal = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onMouseMoved?(point, false)
            }
            return event
        }) {
            localMonitors.append(moveLocal)
        }

        if let dragLocal = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] event in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                self?.onMouseMoved?(point, true)
            }
            return event
        }) {
            localMonitors.append(dragLocal)
        }

        // Local keyboard shortcuts when the expanded island has focus: Esc closes, ⌘V pastes into Shelf.
        if let keyLocal = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if event.keyCode == 53 { // Escape
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let onEscapeKey = self.onEscapeKey else { return false }
                    onEscapeKey()
                    return true
                }
                return handled ? nil : event
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "v" {
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let onPasteKey = self.onPasteKey else { return false }
                    onPasteKey()
                    return true
                }
                return handled ? nil : event
            }

            return event
        }) {
            localMonitors.append(keyLocal)
        }

        // Trackpad swipe up collapses; two-finger swipe sideways switches activity or tab.
        // Ignore inertial momentum events so lingering wheel-picker scrolling never closes Motch.
        if let scrollLocal = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            guard event.momentumPhase.isEmpty else { return event }
            let deltaX = event.scrollingDeltaX
            let deltaY = event.scrollingDeltaY
            let phase = event.phase
            MainActor.assumeIsolated {
                self?.handleScroll(deltaX: deltaX, deltaY: deltaY, phase: phase)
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

    private func handleScroll(deltaX: CGFloat, deltaY: CGFloat, phase: NSEvent.Phase) {
        if phase == .began || phase == .ended || phase == .cancelled {
            upwardScrollAccumulator = 0
            horizontalScrollAccumulator = 0
            horizontalSwipeTriggered = false
        }

        // Prioritize the dominant axis so diagonal swipes feel crisp and predictable.
        if abs(deltaX) > abs(deltaY) * 1.25 {
            upwardScrollAccumulator = 0
            guard !horizontalSwipeTriggered else { return }
            horizontalScrollAccumulator += deltaX
            if abs(horizontalScrollAccumulator) > 36 {
                let forward = horizontalScrollAccumulator < 0
                horizontalSwipeTriggered = true
                horizontalScrollAccumulator = 0
                onSwipeSideways?(forward)
            }
            return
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
}
