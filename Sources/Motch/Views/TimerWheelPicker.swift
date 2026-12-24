import AppKit
import SwiftUI

/// Per-column transient scroll state stored as a class so macOS wheel/drag accumulators
/// persist smoothly across SwiftUI re-renders without using `@State`.
@MainActor
private final class WheelColumnState {
    var scrollAccumulator: CGFloat = 0
    var dragStartValue: Int?
}

/// Pure-black iOS-style drum/wheel duration picker (`0 hours   5 min   0 sec`).
/// Supports trackpad/mouse wheel scrolling, vertical dragging, and clicking nearby rows,
/// with subtle haptic ticks on each step.
struct TimerWheelPicker: View {
    let provider: TimerActivityProvider
    let onStart: () -> Void
    let onCancel: () -> Void

    private static let rowHeight: CGFloat = 24
    private static let selectionHeight: CGFloat = 30

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                // Dark rounded capsule highlight across the active center row.
                Capsule()
                    .fill(Color.white.opacity(0.11))
                    .frame(height: Self.selectionHeight)
                    .padding(.horizontal, 6)

                HStack(spacing: 0) {
                    WheelColumnView(
                        value: Binding(
                            get: { provider.customHours },
                            set: { provider.customHours = $0 }
                        ),
                        range: 0...23,
                        unitLabel: "hours",
                        rowHeight: Self.rowHeight
                    )

                    WheelColumnView(
                        value: Binding(
                            get: { provider.customMinutes },
                            set: { provider.customMinutes = $0 }
                        ),
                        range: 0...59,
                        unitLabel: "min",
                        rowHeight: Self.rowHeight
                    )

                    WheelColumnView(
                        value: Binding(
                            get: { provider.customSeconds },
                            set: { provider.customSeconds = $0 }
                        ),
                        range: 0...59,
                        unitLabel: "sec",
                        rowHeight: Self.rowHeight
                    )
                }
                .padding(.horizontal, 12)
            }
            .frame(height: Self.rowHeight * 5 + 4)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.22),
                        .init(color: .black, location: 0.78),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            HStack(spacing: 8) {
                Button {
                    onCancel()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    onStart()
                } label: {
                    Text("Start")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            provider.customDurationSeconds > 0
                                ? provider.accentColor
                                : provider.accentColor.opacity(0.35),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .disabled(provider.customDurationSeconds <= 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}

private struct WheelColumnView: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unitLabel: String
    let rowHeight: CGFloat

    private let scrollState = WheelColumnState()

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                ForEach(-2...2, id: \.self) { offset in
                    let candidate = value + offset
                    if range.contains(candidate) {
                        rowView(number: candidate, offset: offset)
                            .frame(height: rowHeight)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if offset != 0 {
                                    setValue(candidate)
                                }
                            }
                    } else {
                        Color.clear
                            .frame(height: rowHeight)
                    }
                }
            }
            .animation(.easeOut(duration: 0.14), value: value)

            // Native AppKit overlay handling scroll wheel, click-to-step, and vertical drag cleanly.
            WheelInteractionOverlay(
                rowHeight: rowHeight,
                onScroll: { deltaY in handleScroll(deltaY: deltaY) },
                onTapOffset: { offset in
                    if offset != 0 {
                        setValue(value + offset)
                    }
                },
                onDragStart: {
                    scrollState.dragStartValue = value
                },
                onDragDeltaY: { totalDeltaY in
                    let base = scrollState.dragStartValue ?? value
                    let steps = Int((-totalDeltaY / rowHeight).rounded())
                    setValue(base + steps)
                },
                onDragEnd: {
                    scrollState.dragStartValue = nil
                }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(unitLabel)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setValue(value + 1)
            case .decrement: setValue(value - 1)
            @unknown default: break
            }
        }
    }

    private func rowView(number: Int, offset: Int) -> some View {
        let distance = abs(offset)
        let opacity: Double
        let scale: CGFloat
        let weight: Font.Weight

        switch distance {
        case 0:
            opacity = 1.0
            scale = 1.0
            weight = .regular
        case 1:
            opacity = 0.42
            scale = 0.90
            weight = .regular
        default:
            opacity = 0.18
            scale = 0.80
            weight = .regular
        }

        return HStack(spacing: 4) {
            Text("\(number)")
                .font(.system(size: distance == 0 ? 19 : 16, weight: weight, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(opacity))
                .frame(minWidth: 24, alignment: .trailing)

            if distance == 0 {
                Text(unitLabel)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            } else {
                // Keep numbers vertically aligned with the selected column.
                Text(unitLabel)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .hidden()
                    .lineLimit(1)
            }
        }
        .scaleEffect(scale)
    }

    private func handleScroll(deltaY: CGFloat) {
        scrollState.scrollAccumulator += deltaY
        let threshold: CGFloat = 14
        if abs(scrollState.scrollAccumulator) >= threshold {
            let steps = Int((scrollState.scrollAccumulator / threshold).rounded(.towardZero))
            scrollState.scrollAccumulator -= CGFloat(steps) * threshold
            // Natural macOS scroll: scrolling up moves to lower values; down moves to higher values.
            setValue(value - steps)
        }
    }

    private func setValue(_ candidate: Int) {
        let clamped = min(range.upperBound, max(range.lowerBound, candidate))
        guard clamped != value else { return }
        value = clamped
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// Native AppKit view handling trackpad scroll wheel, mouse wheel, click-to-step,
/// and vertical drag directly over a single wheel picker column.
private struct WheelInteractionOverlay: NSViewRepresentable {
    let rowHeight: CGFloat
    let onScroll: (CGFloat) -> Void
    let onTapOffset: (Int) -> Void
    let onDragStart: () -> Void
    let onDragDeltaY: (CGFloat) -> Void
    let onDragEnd: () -> Void

    func makeNSView(context: Context) -> WheelNSView {
        let view = WheelNSView()
        applyCallbacks(to: view)
        return view
    }

    func updateNSView(_ nsView: WheelNSView, context: Context) {
        applyCallbacks(to: nsView)
    }

    private func applyCallbacks(to view: WheelNSView) {
        view.rowHeight = rowHeight
        view.onScroll = onScroll
        view.onTapOffset = onTapOffset
        view.onDragStart = onDragStart
        view.onDragDeltaY = onDragDeltaY
        view.onDragEnd = onDragEnd
    }

    final class WheelNSView: NSView {
        var rowHeight: CGFloat = 24
        var onScroll: ((CGFloat) -> Void)?
        var onTapOffset: ((Int) -> Void)?
        var onDragStart: (() -> Void)?
        var onDragDeltaY: ((CGFloat) -> Void)?
        var onDragEnd: (() -> Void)?

        private var dragStartPoint: NSPoint?
        private var didDrag: Bool = false

        override var isFlipped: Bool { true }

        override func scrollWheel(with event: NSEvent) {
            onScroll?(event.scrollingDeltaY)
        }

        override func mouseDown(with event: NSEvent) {
            dragStartPoint = convert(event.locationInWindow, from: nil)
            didDrag = false
            onDragStart?()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = dragStartPoint else { return }
            let current = convert(event.locationInWindow, from: nil)
            let deltaY = current.y - start.y
            if abs(deltaY) > 3 {
                didDrag = true
            }
            if didDrag {
                onDragDeltaY?(deltaY)
            }
        }

        override func mouseUp(with event: NSEvent) {
            defer {
                dragStartPoint = nil
                didDrag = false
                onDragEnd?()
            }
            guard !didDrag else { return }
            let point = convert(event.locationInWindow, from: nil)
            let offset = Int(((point.y - bounds.midY) / rowHeight).rounded())
            onTapOffset?(offset)
        }
    }
}
