import SwiftUI

/// The single continuous black shape rendered inside the transparent NSPanel.
/// Never swaps windows or cross-fades two panels — only animates size, radii, and interior content.
struct IslandView: View {
    let stateMachine: IslandStateMachine

    private var geometry: NotchGeometry {
        stateMachine.geometry
    }

    private var state: IslandState {
        stateMachine.state
    }

    private var topEarRadius: CGFloat {
        guard geometry.hasNotch else { return 0 }
        switch state {
        case .idle: return 6
        case .peek: return 10
        case .expanded: return 16
        }
    }

    private var bottomCornerRadius: CGFloat {
        if !geometry.hasNotch {
            switch state {
            case .idle: return geometry.idleHeight / 2
            case .peek: return geometry.peekSize.height / 2
            case .expanded: return 24
            }
        }
        switch state {
        case .idle: return 10
        case .peek: return 14
        case .expanded: return 22
        }
    }

    private var shapeWidth: CGFloat {
        // Add space for the concave ears on attached mode so the inner body width
        // matches the physical notch cutout.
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

    var body: some View {
        let shape = currentShape
        let borderOpacity: Double = state == .expanded ? 0.11 : 0.08

        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)
                    .overlay {
                        // Subtle rim highlight only when active so the card separates cleanly
                        // against dark wallpapers while staying invisible inside the notch at idle.
                        if state != .idle {
                            shape.stroke(
                                Color.white.opacity(borderOpacity),
                                lineWidth: 0.75
                            )
                        }
                    }
                    .shadow(
                        color: Color.black.opacity(shadowOpacity),
                        radius: state == .expanded ? 18 : 6,
                        x: 0,
                        y: state == .expanded ? 8 : 2
                    )

                // Peek hint: quiet breathing dot inside the floating pill or under the notch.
                if state == .peek {
                    peekIndicator
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                // Expanded card content: fades in just after the shape starts growing.
                if stateMachine.isContentVisible {
                    expandedContent
                        .padding(.top, geometry.safeContentTopInset)
                        .padding(.horizontal, 20 + (geometry.hasNotch ? topEarRadius : 0))
                        .padding(.bottom, 16)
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
            .animation(.easeOut(duration: stateMachine.reduceMotion ? 0.12 : 0.18), value: stateMachine.isContentVisible)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Motch island")
            .accessibilityHint(state == .expanded ? "Move away or swipe up to collapse." : "Hover or click to expand.")
        }
        .frame(width: geometry.canvasSize.width, height: geometry.canvasSize.height, alignment: .top)
    }

    private var shadowOpacity: Double {
        switch state {
        case .idle:
            return geometry.hasNotch ? 0 : 0.25
        case .peek:
            return 0.30
        case .expanded:
            return 0.45
        }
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

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(red: 0.25, green: 0.85, blue: 0.55))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)

                Text("Motch")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)

                Text("v0.1")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45))

                Spacer()

                Button {
                    stateMachine.dismiss()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse island")
            }

            HStack(spacing: 10) {
                statusTile(
                    icon: geometry.hasNotch ? "laptopcomputer" : "display",
                    title: geometry.hasNotch ? "Notch Matched" : "Floating Pill",
                    detail: "\(Int(round(geometry.idleWidth)))×\(Int(round(geometry.idleHeight))) pt"
                )
                statusTile(
                    icon: "tray.and.arrow.down",
                    title: "Shelf",
                    detail: "Coming in v0.2"
                )
            }

            HStack {
                Text("Move away, click outside, or swipe up to close")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.40))
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func statusTile(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.50))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }
}
