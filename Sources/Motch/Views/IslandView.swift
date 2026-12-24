import SwiftUI

/// The single continuous black shape rendered inside the transparent NSPanel,
/// plus the small detached circle in `.minimal` when two or more activities are active.
struct IslandView: View {
    let stateMachine: IslandStateMachine
    let shelfStore: ShelfStore
    let activityManager: ActivityManager

    private static let shelfAccent = Color(red: 0.29, green: 0.62, blue: 1.0)
    private static let successGreen = Color(red: 0.28, green: 0.86, blue: 0.56)
    private static let warningAmber = Color(red: 1.0, green: 0.72, blue: 0.24)

    private var geometry: NotchGeometry {
        stateMachine.geometry
    }

    private var state: IslandState {
        stateMachine.state
    }

    private var bottomCornerRadius: CGFloat {
        if !geometry.hasNotch {
            switch state {
            case .idle:
                return stateMachine.toastFeedback == nil ? geometry.idleHeight / 2 : 18
            case .peek, .compact, .minimal:
                return geometry.compactSize.height / 2
            case .dropTarget, .expanded:
                return 28
            }
        }
        switch state {
        case .idle:
            return stateMachine.toastFeedback == nil ? 14 : 18
        case .peek, .compact, .minimal:
            return 18
        case .dropTarget, .expanded:
            return 28
        }
    }

    private var shapeWidth: CGFloat {
        stateMachine.currentSize.width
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
            bottomCornerRadius: bottomCornerRadius,
            isAttachedToTopEdge: geometry.hasNotch
        )
    }

    var body: some View {
        // Read revision so live updates from any provider refresh this view.
        let _ = activityManager.revision
        let shape = currentShape

        ZStack(alignment: .top) {
            Color.clear

            // Detached minimal circle rendered to the right of the primary attached island.
            if state == .minimal, let secondary = activityManager.secondaryActivity {
                minimalDetachedCircle(for: secondary)
                    .offset(
                        x: (shapeWidth / 2) + geometry.minimalBadgeGap + (geometry.minimalBadgeSize / 2),
                        y: geometry.topBleed + geometry.topOffset + ((geometry.compactSize.height - geometry.minimalBadgeSize) / 2)
                    )
                    .transition(
                        stateMachine.reduceMotion
                            ? .opacity
                            : .scale(scale: 0.5).combined(with: .opacity)
                    )
            }

            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)
                    .overlay {
                        illuminatedBorderOverlay(shape: shape)
                    }
                    .shadow(
                        color: shadowColor,
                        radius: state == .expanded ? 20 : (state == .dropTarget ? 18 : 6),
                        x: 0,
                        y: state == .expanded || state == .dropTarget ? 8 : 2
                    )

                // Compact / Minimal attached wings flanking the physical notch.
                if (state == .compact || state == .minimal), let primary = activityManager.primaryActivity {
                    compactWings(for: primary)
                        .frame(height: geometry.compactSize.height)
                        .padding(.top, geometry.topBleed)
                        .padding(.horizontal, geometry.hasNotch ? 12 : 14)
                }

                // Subtle transient pill confirmation (used when ⌥⌘V runs without opening the card).
                if let toast = stateMachine.toastFeedback, stateMachine.isRestingState || state == .peek {
                    toastBanner(toast)
                        .padding(.top, geometry.topBleed + (geometry.hasNotch ? geometry.idleHeight : 4))
                        .padding(.horizontal, 18)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else if state == .peek {
                    peekIndicator
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                if state == .dropTarget {
                    dropTargetContent
                        .padding(.top, geometry.topBleed + geometry.safeContentTopInset)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 16)
                        .transition(.opacity)
                }

                if stateMachine.isContentVisible && state == .expanded {
                    expandedContent
                        .padding(.top, geometry.topBleed + geometry.safeContentTopInset)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 14)
                        .transition(
                            stateMachine.reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                        )
                }
            }
            .frame(width: shapeWidth, height: shapeHeight + geometry.topBleed, alignment: .top)
            .padding(.top, geometry.topOffset)
            .contentShape(shape)
            .onTapGesture {
                stateMachine.handleIslandClick()
            }
            .animation(morphAnimation, value: state)
            .animation(morphAnimation, value: stateMachine.isTallExpanded)
            .animation(morphAnimation, value: stateMachine.toastFeedback != nil)
            .animation(.easeOut(duration: stateMachine.reduceMotion ? 0.12 : 0.18), value: stateMachine.isContentVisible)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Motch island")
            .accessibilityHint(
                state == .expanded
                    ? "Press Command V to paste on Shelf, swipe sideways to switch views, or move away to close."
                    : "Hover, drop a file, or click to expand."
            )
        }
        .frame(width: geometry.canvasSize.width, height: geometry.canvasSize.height + geometry.topBleed, alignment: .top)
        .ignoresSafeArea(.all)
    }

    @ViewBuilder
    private func illuminatedBorderOverlay(shape: IslandShape) -> some View {
        let edgePath = IslandEdgePath(
            bottomCornerRadius: bottomCornerRadius,
            isAttachedToTopEdge: geometry.hasNotch
        )

        if state == .dropTarget {
            edgePath.stroke(Self.shelfAccent.opacity(0.9), lineWidth: 1.75)
        } else if let toast = stateMachine.toastFeedback, stateMachine.isRestingState || state == .peek {
            edgePath.stroke(toastColor(for: toast.tone).opacity(0.55), lineWidth: 1.25)
        } else if (state == .compact || state == .minimal || state == .expanded),
                  let primary = activityManager.primaryActivity,
                  let progress = primary.edgeProgress {
            let clamped = CGFloat(min(1.0, max(0.0, progress)))
            let isAlerting = primary.isAlerting
            let pulse = (primary as? TimerActivityProvider)?.ringPulse ?? false
            let glowOpacity: Double = isAlerting ? (pulse ? 0.85 : 0.30) : 0.50
            let coreOpacity: Double = isAlerting ? (pulse ? 1.0 : 0.55) : 0.96

            ZStack {
                // Dim track showing the remaining outline behind the illuminated arc.
                edgePath.stroke(
                    primary.accentColor.opacity(isAlerting ? 0.25 : 0.16),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                )

                // Soft illuminated halo in the activity's accent color.
                edgePath
                    .trim(from: 0, to: clamped)
                    .stroke(
                        primary.accentColor.opacity(glowOpacity),
                        style: StrokeStyle(lineWidth: isAlerting ? 5.5 : 4.2, lineCap: .round)
                    )
                    .blur(radius: isAlerting ? 4.0 : 2.8)
                    .animation(stateMachine.reduceMotion ? nil : .easeInOut(duration: 0.4), value: clamped)

                // Crisp bright rim representing exact charge % or time remaining.
                edgePath
                    .trim(from: 0, to: clamped)
                    .stroke(
                        primary.accentColor.opacity(coreOpacity),
                        style: StrokeStyle(lineWidth: isAlerting ? 2.4 : 2.0, lineCap: .round)
                    )
                    .animation(stateMachine.reduceMotion ? nil : .easeInOut(duration: 0.4), value: clamped)
            }
            .allowsHitTesting(false)
        } else if state != .idle {
            edgePath.stroke(Color.white.opacity(state == .expanded ? 0.12 : 0.08), lineWidth: 0.75)
        }
    }

    private func compactWings(for provider: any ActivityProvider) -> some View {
        HStack(spacing: 0) {
            provider.makeCompactLeading()
                .frame(width: geometry.hasNotch ? geometry.compactWingWidth - 8 : nil, alignment: .leading)

            Spacer(minLength: geometry.hasNotch ? geometry.idleWidth - 4 : 16)

            provider.makeCompactTrailing()
                .frame(width: geometry.hasNotch ? geometry.compactWingWidth - 4 : nil, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .allowsHitTesting(false)
    }

    private func minimalDetachedCircle(for provider: any ActivityProvider) -> some View {
        Button {
            activityManager.cycleActivity(forward: true)
            stateMachine.selectTab(.activities)
            stateMachine.expandImmediately()
        } label: {
            Circle()
                .fill(Color.black)
                .frame(width: geometry.minimalBadgeSize, height: geometry.minimalBadgeSize)
                .overlay {
                    Circle()
                        .stroke(provider.accentColor.opacity(0.35), lineWidth: 0.75)
                }
                .overlay {
                    provider.makeMinimalBadge()
                }
                .shadow(color: Color.black.opacity(0.35), radius: 5, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(provider.displayName) activity")
        .accessibilityHint("Click to focus and expand.")
    }

    private var shadowColor: Color {
        if state == .dropTarget {
            return Self.shelfAccent.opacity(0.28)
        }
        let opacity: Double
        switch state {
        case .idle: opacity = geometry.hasNotch ? 0 : 0.25
        case .peek, .compact, .minimal: opacity = 0.30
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

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                tabSwitcher

                if stateMachine.selectedTab == .shelf {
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
                } else if !activityManager.activeProviders.isEmpty {
                    Text("\(activityManager.activeProviders.count) active")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                }

                Spacer()

                if stateMachine.selectedTab == .shelf {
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
                }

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

            if stateMachine.selectedTab == .shelf {
                shelfBody
            } else {
                activitiesBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var tabSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(ExpandedTab.allCases) { tab in
                let isSelected = stateMachine.selectedTab == tab
                Button {
                    stateMachine.selectTab(tab)
                } label: {
                    HStack(spacing: 4) {
                        Text(tab.displayName)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? .white : Color.white.opacity(0.55))

                        if tab == .activities, let primary = activityManager.primaryActivity {
                            Circle()
                                .fill(primary.accentColor)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        isSelected ? Color.white.opacity(0.15) : Color.clear,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(tab.displayName) tab")
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    @ViewBuilder
    private var shelfBody: some View {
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

    private var activitiesBody: some View {
        let timerProvider = activityManager.providers.first(where: { $0.id == "timer" }) as? TimerActivityProvider
        let musicProvider = activityManager.providers.first(where: { $0.id == "music" }) as? MusicActivityProvider
        let rawEnabled = activityManager.providers.filter { activityManager.isProviderEnabled($0.id) }
        // Put Now Playing first when a song is loaded so hovering open shows the full song card right away.
        let enabledProviders: [any ActivityProvider] = {
            if let musicProvider, musicProvider.hasTrack, activityManager.isProviderEnabled(musicProvider.id) {
                return [musicProvider] + rawEnabled.filter { $0.id != musicProvider.id }
            }
            return rawEnabled
        }()
        return Group {
            if let timerProvider, timerProvider.isShowingCustomInput, !timerProvider.isActive {
                TimerWheelPicker(
                    provider: timerProvider,
                    onStart: {
                        timerProvider.submitCustomWheel()
                    },
                    onCancel: {
                        timerProvider.setCustomPickerVisible(false)
                    }
                )
                .frame(height: 176)
            } else if enabledProviders.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text("No activities enabled")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Text("Turn on Timer or Battery in Motch Settings")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 96)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(enabledProviders, id: \.id) { provider in
                            provider.makeExpandedView()
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .frame(height: 102)
            }
        }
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
