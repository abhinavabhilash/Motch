import SwiftUI

/// The single continuous black shape rendered inside the transparent NSPanel.
/// Never swaps windows or cross-fades two panels — only animates size, radii, and interior content.
struct IslandView: View {
    let stateMachine: IslandStateMachine
    let shelfStore: ShelfStore

    private static let shelfAccent = Color(red: 0.29, green: 0.62, blue: 1.0)
    private static let successGreen = Color(red: 0.28, green: 0.86, blue: 0.56)
    private static let warningAmber = Color(red: 1.0, green: 0.72, blue: 0.24)

    private var geometry: NotchGeometry {
        stateMachine.geometry
    }

    private var state: IslandState {
        stateMachine.state
    }

    private var topEarRadius: CGFloat {
        guard geometry.hasNotch else { return 0 }
        switch state {
        case .idle:
            return stateMachine.toastFeedback == nil ? 6 : 12
        case .peek:
            return 10
        case .dropTarget, .expanded:
            return 16
        }
    }

    private var bottomCornerRadius: CGFloat {
        if !geometry.hasNotch {
            switch state {
            case .idle:
                return stateMachine.toastFeedback == nil ? geometry.idleHeight / 2 : 16
            case .peek:
                return geometry.peekSize.height / 2
            case .dropTarget, .expanded:
                return 24
            }
        }
        switch state {
        case .idle:
            return stateMachine.toastFeedback == nil ? 10 : 14
        case .peek:
            return 14
        case .dropTarget, .expanded:
            return 22
        }
    }

    private var shapeWidth: CGFloat {
        stateMachine.currentSize.width + (geometry.hasNotch ? topEarRadius * 2 : 0)
    }

    private var shapeHeight: CGFloat {
        stateMachine.currentSize.height
    }

    private var morphAnimation: Animation {
        if stateMachine.reduceMotion {
            return .easeOut(duration: 0.14)
        }
        return .spring(response: 0.38, dampingFraction: 0.78)
    }

    private var currentShape: IslandShape {
        IslandShape(
            topEarRadius: topEarRadius,
            bottomCornerRadius: bottomCornerRadius,
            isAttachedToTopEdge: geometry.hasNotch
        )
    }

    private var borderColor: Color {
        if state == .dropTarget {
            return Self.shelfAccent.opacity(0.85)
        }
        if stateMachine.toastFeedback != nil {
            return toastColor(for: stateMachine.toastFeedback!.tone).opacity(0.45)
        }
        return Color.white.opacity(state == .expanded ? 0.12 : 0.08)
    }

    private var borderWidth: CGFloat {
        state == .dropTarget ? 1.5 : 0.75
    }

    var body: some View {
        let shape = currentShape

        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)
                    .overlay {
                        if state != .idle || stateMachine.toastFeedback != nil {
                            shape.stroke(borderColor, lineWidth: borderWidth)
                        }
                    }
                    .shadow(
                        color: shadowColor,
                        radius: state == .expanded ? 20 : (state == .dropTarget ? 18 : 6),
                        x: 0,
                        y: state == .expanded || state == .dropTarget ? 8 : 2
                    )

                // Subtle transient pill confirmation (used when ⌥⌘V runs without opening the card).
                if let toast = stateMachine.toastFeedback, state == .idle || state == .peek {
                    toastBanner(toast)
                        .padding(.top, geometry.hasNotch ? geometry.idleHeight : 4)
                        .padding(.horizontal, 18 + (geometry.hasNotch ? topEarRadius : 0))
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else if state == .peek {
                    peekIndicator
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                if state == .dropTarget {
                    dropTargetContent
                        .padding(.top, geometry.safeContentTopInset)
                        .padding(.horizontal, 22 + (geometry.hasNotch ? topEarRadius : 0))
                        .padding(.bottom, 16)
                        .transition(.opacity)
                }

                if stateMachine.isContentVisible && state == .expanded {
                    expandedShelfContent
                        .padding(.top, geometry.safeContentTopInset)
                        .padding(.horizontal, 20 + (geometry.hasNotch ? topEarRadius : 0))
                        .padding(.bottom, 14)
                        .transition(
                            stateMachine.reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                        )
                }
            }
            .frame(width: shapeWidth, height: shapeHeight, alignment: .top)
            .padding(.top, geometry.topOffset)
            .contentShape(shape)
            .onTapGesture {
                stateMachine.handleIslandClick()
            }
            .animation(morphAnimation, value: state)
            .animation(morphAnimation, value: stateMachine.toastFeedback != nil)
            .animation(.easeOut(duration: stateMachine.reduceMotion ? 0.12 : 0.18), value: stateMachine.isContentVisible)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Motch island")
            .accessibilityHint(
                state == .expanded
                    ? "Shelf open. Press Command V to paste, or move away to close."
                    : "Hover, drop a file, or click to expand."
            )
        }
        .frame(width: geometry.canvasSize.width, height: geometry.canvasSize.height, alignment: .top)
    }

    private var shadowColor: Color {
        if state == .dropTarget {
            return Self.shelfAccent.opacity(0.28)
        }
        let opacity: Double
        switch state {
        case .idle: opacity = geometry.hasNotch ? 0 : 0.25
        case .peek: opacity = 0.30
        case .dropTarget: opacity = 0.45
        case .expanded: opacity = 0.48
        }
        return Color.black.opacity(opacity)
    }

    private func toastColor(for tone: ShelfFeedback.Tone) -> Color {
        switch tone {
        case .info: return Color.white.opacity(0.85)
        case .success: return Self.successGreen
        case .warning: return Self.warningAmber
        }
    }

    private func toastBanner(_ toast: ShelfFeedback) -> some View {
        HStack(spacing: 6) {
            Image(systemName: toast.tone == .warning ? "lock.shield" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(toastColor(for: toast.tone))

            Text(toast.message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .allowsHitTesting(false)
    }

    private var peekIndicator: some View {
        VStack {
            Spacer()
            Capsule()
                .fill(Color.white.opacity(0.32))
                .frame(width: 28, height: 3)
                .padding(.bottom, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private var dropTargetContent: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Self.shelfAccent)

            Text("Drop to stash on Shelf")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)

            Text("Files are copied safely into Motch • \(shelfStore.items.count)/\(ShelfStore.maxItems) items")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Self.shelfAccent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }

    private var expandedShelfContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Self.shelfAccent)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)

                Text("Shelf")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)

                if let feedback = shelfStore.latestFeedback {
                    Text(feedback.message)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(toastColor(for: feedback.tone))
                        .lineLimit(1)
                        .transition(.opacity)
                } else {
                    Text("\(shelfStore.items.count)/\(ShelfStore.maxItems)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                }

                Spacer()

                Button {
                    shelfStore.addFromPasteboard(.general, sourceLabel: "Paste")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Paste")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Paste clipboard into Shelf")

                Button {
                    stateMachine.dismiss()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse island")
            }

            if shelfStore.items.isEmpty {
                emptyShelfDropZone
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(shelfStore.items) { item in
                            ShelfTileView(item: item, shelfStore: shelfStore)
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .frame(height: 98)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptyShelfDropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.45))

            Text("Drop files, images, links, or text here")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.75))

            Text("Click & press ⌘V to paste • ⌥⌘V anywhere stashes silently")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.42))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 96)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
        )
    }
}
