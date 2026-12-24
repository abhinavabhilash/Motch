import AppKit
import SwiftUI

/// Built-in countdown timer activity (orange accent).
/// Only runs its tick loop while actively counting down — zero CPU when idle or paused.
/// When the timer finishes, it keeps ringing and pulsing until the user clicks to stop it.
@MainActor
@Observable
final class TimerActivityProvider: ActivityProvider {
    let id = "timer"
    let displayName = "Timer"
    let priority = 100
    let accentColor = Color(red: 1.0, green: 0.60, blue: 0.16)

    private(set) var totalSeconds: Int = 0
    private(set) var remainingSeconds: Int = 0
    private(set) var isRunning: Bool = false
    private(set) var isFinished: Bool = false
    /// Alternates while ringing so the bell icon and glowing edge pulse noticeably.
    private(set) var ringPulse: Bool = false

    /// Inline wheel picker state (stored on this `@Observable` model to avoid `@State`).
    var isShowingCustomInput: Bool = false
    var customHours: Int = 0
    var customMinutes: Int = 5
    var customSeconds: Int = 0

    @ObservationIgnored
    var onPickerVisibilityChange: ((Bool) -> Void)?

    var customDurationSeconds: Int {
        customHours * 3600 + customMinutes * 60 + customSeconds
    }

    func setCustomPickerVisible(_ visible: Bool) {
        guard isShowingCustomInput != visible else { return }
        isShowingCustomInput = visible
        onPickerVisibilityChange?(visible)
        onChange?()
    }

    @ObservationIgnored
    var onChange: (() -> Void)?

    @ObservationIgnored
    private var endDate: Date?

    @ObservationIgnored
    private var tickTask: Task<Void, Never>?

    @ObservationIgnored
    private var ringTask: Task<Void, Never>?

    var isActive: Bool {
        isRunning || remainingSeconds > 0 || isFinished
    }

    var isAlerting: Bool {
        isFinished
    }

    /// Fraction of time left (1.0 full -> 0.0 empty), illuminated around the Motch edge.
    /// Pulses at 1.0 while ringing until dismissed.
    var edgeProgress: Double? {
        guard isActive else { return nil }
        if isFinished { return 1.0 }
        guard totalSeconds > 0 else { return 0.0 }
        return min(1.0, max(0.0, Double(remainingSeconds) / Double(totalSeconds)))
    }

    var progress: Double {
        guard totalSeconds > 0 else { return isFinished ? 1.0 : 0.0 }
        return min(1.0, max(0.0, 1.0 - (Double(remainingSeconds) / Double(totalSeconds))))
    }

    var formattedRemaining: String {
        if isFinished { return "Stop" }
        let clamped = max(0, remainingSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    func start() {
        if isRunning {
            scheduleTickLoop()
        } else if isFinished {
            startRingingLoop()
        }
    }

    func stop() {
        tickTask?.cancel()
        tickTask = nil
        stopRingingLoop()
    }

    /// Clicking the Motch island while the alarm is ringing silences and clears it immediately.
    func handlePrimaryTap() -> Bool {
        guard isFinished else { return false }
        reset()
        return true
    }

    func startPreset(minutes: Int) {
        startCustom(seconds: max(1, minutes * 60))
    }

    func startCustom(seconds: Int) {
        stopRingingLoop()
        let clamped = min(24 * 3600, max(1, seconds))
        totalSeconds = clamped
        remainingSeconds = clamped
        isFinished = false
        isRunning = true
        if isShowingCustomInput {
            isShowingCustomInput = false
            onPickerVisibilityChange?(false)
        }
        endDate = Date().addingTimeInterval(TimeInterval(clamped))
        scheduleTickLoop()
        onChange?()
    }

    @discardableResult
    func submitCustomWheel() -> Bool {
        let total = customDurationSeconds
        guard total > 0 else { return false }
        startCustom(seconds: total)
        return true
    }

    /// Parses friendly duration strings into seconds (1 s ... 24 h).
    /// Examples: `"15"` (15 min), `"90s"`, `"1.5h"`, `"1h 20m"`, `"2:30"`, `"1:05:30"`.
    static func parseDuration(_ raw: String) -> Int? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !input.isEmpty else { return nil }

        // Colon format: mm:ss or hh:mm:ss
        if input.contains(":") {
            let parts = input.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 || parts.count == 3 else { return nil }
            var numbers: [Int] = []
            for part in parts {
                guard let value = Int(part.trimmingCharacters(in: .whitespaces)), value >= 0 else {
                    return nil
                }
                numbers.append(value)
            }
            let total: Int
            if numbers.count == 2 {
                total = numbers[0] * 60 + numbers[1]
            } else {
                total = numbers[0] * 3600 + numbers[1] * 60 + numbers[2]
            }
            return (total > 0 && total <= 24 * 3600) ? total : nil
        }

        // Plain number (supports decimals): defaults to minutes (e.g. "15" -> 15 min, "0.5" -> 30 sec).
        if let plainMinutes = Double(input) {
            let total = Int(round(plainMinutes * 60))
            return (total > 0 && total <= 24 * 3600) ? total : nil
        }

        // Unit format: "1h 20m 30s", "90s", "45 sec", "45m", "1.5h" (longest units first so alternation matches full words).
        let pattern = #"(\d+(?:\.\d+)?)\s*(hours|hour|hrs|hr|h|minutes|minute|mins|min|m|seconds|second|secs|sec|s)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(input.startIndex..., in: input)
        let matches = regex.matches(in: input, range: nsRange)
        guard !matches.isEmpty else { return nil }

        // Ensure the entire string consists only of matched tokens and whitespace.
        var matchedText = input
        for match in matches.reversed() {
            if let range = Range(match.range, in: matchedText) {
                matchedText.removeSubrange(range)
            }
        }
        guard matchedText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        var totalSeconds: Double = 0
        for match in matches {
            guard let numRange = Range(match.range(at: 1), in: input),
                  let unitRange = Range(match.range(at: 2), in: input),
                  let value = Double(input[numRange]) else {
                return nil
            }
            let unit = input[unitRange]
            if unit.hasPrefix("h") {
                totalSeconds += value * 3600
            } else if unit.hasPrefix("m") {
                totalSeconds += value * 60
            } else {
                totalSeconds += value
            }
        }

        let rounded = Int(round(totalSeconds))
        return (rounded > 0 && rounded <= 24 * 3600) ? rounded : nil
    }

    func togglePauseResume() {
        if isFinished {
            reset()
            return
        }
        guard totalSeconds > 0 || remainingSeconds > 0 else {
            startPreset(minutes: 5)
            return
        }
        if isRunning {
            if let endDate {
                remainingSeconds = max(0, Int(ceil(endDate.timeIntervalSinceNow)))
            }
            self.endDate = nil
            isRunning = false
            tickTask?.cancel()
            tickTask = nil
        } else {
            isRunning = true
            endDate = Date().addingTimeInterval(TimeInterval(remainingSeconds))
            scheduleTickLoop()
        }
        onChange?()
    }

    func addMinute() {
        guard isActive else {
            startPreset(minutes: 1)
            return
        }
        stopRingingLoop()
        isFinished = false
        totalSeconds += 60
        remainingSeconds += 60
        if isRunning {
            endDate = (endDate ?? Date()).addingTimeInterval(60)
        }
        onChange?()
    }

    func reset() {
        tickTask?.cancel()
        tickTask = nil
        stopRingingLoop()
        endDate = nil
        isRunning = false
        isFinished = false
        totalSeconds = 0
        remainingSeconds = 0
        onChange?()
    }

    func makeCompactLeading() -> AnyView {
        AnyView(
            Image(systemName: isFinished ? "bell.and.waves.left.and.right.fill" : (isRunning ? "timer" : "pause.fill"))
                .font(.system(size: isFinished ? 11.5 : 12, weight: .semibold))
                .foregroundStyle(isFinished ? (ringPulse ? accentColor : .white) : (isRunning ? accentColor : accentColor.opacity(0.65)))
                .scaleEffect(isFinished && ringPulse ? 1.15 : 1.0)
                .animation(.easeInOut(duration: 0.25), value: ringPulse)
                .accessibilityLabel(isFinished ? "Timer ringing, click to stop" : (isRunning ? "Timer running" : "Timer paused"))
        )
    }

    func makeCompactTrailing() -> AnyView {
        AnyView(
            Text(formattedRemaining)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isFinished ? (ringPulse ? accentColor : .white) : .white)
                .lineLimit(1)
        )
    }

    func makeMinimalBadge() -> AnyView {
        AnyView(
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 2.2)
                Circle()
                    .trim(from: 0, to: CGFloat(isFinished ? 1.0 : max(0.05, 1.0 - progress)))
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: isFinished ? "bell.fill" : "timer")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(isFinished && !ringPulse ? .white : accentColor)
                    .scaleEffect(isFinished && ringPulse ? 1.16 : 1.0)
                    .animation(.easeInOut(duration: 0.25), value: ringPulse)
            }
            .padding(5)
            .accessibilityLabel(isFinished ? "Timer ringing, click to stop" : "Timer \(formattedRemaining)")
        )
    }

    func makeExpandedView() -> AnyView {
        AnyView(TimerExpandedCard(provider: self))
    }

    private func scheduleTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                self.updateFromClock()
                if !self.isRunning {
                    return
                }
            }
        }
    }

    private func updateFromClock() {
        guard isRunning, let endDate else { return }
        let nextRemaining = max(0, Int(ceil(endDate.timeIntervalSinceNow)))
        if nextRemaining != remainingSeconds {
            remainingSeconds = nextRemaining
            if remainingSeconds == 0 {
                finishTimer()
            } else {
                onChange?()
            }
        }
    }

    private func finishTimer() {
        tickTask?.cancel()
        tickTask = nil
        endDate = nil
        isRunning = false
        isFinished = true
        remainingSeconds = 0
        startRingingLoop()
        onChange?()
    }

    private func startRingingLoop() {
        guard ringTask == nil else { return }
        ringTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self, self.isFinished else { return }
                self.ringPulse = (tick % 2 == 0)
                if tick % 2 == 0 {
                    // Play chime and haptic tap repeatedly until the user stops it.
                    if let sound = NSSound(named: NSSound.Name("Glass")) {
                        sound.stop()
                        sound.play()
                    }
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                }
                self.onChange?()
                tick += 1
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }

    private func stopRingingLoop() {
        ringTask?.cancel()
        ringTask = nil
        ringPulse = false
    }
}

private struct TimerExpandedCard: View {
    let provider: TimerActivityProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: provider.isFinished ? "bell.and.waves.left.and.right.fill" : "timer")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(provider.accentColor)
                Text(provider.isFinished ? "Timer Ringing" : "Timer")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                if provider.isActive && !provider.isFinished {
                    Button {
                        provider.reset()
                    } label: {
                        Text("Reset")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.60))
                    }
                    .buttonStyle(.plain)
                }
            }

            if provider.isFinished {
                HStack(spacing: 8) {
                    Button {
                        provider.addMinute()
                    } label: {
                        Text("+1m")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        provider.reset()
                    } label: {
                        Label("Stop Alarm", systemImage: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(provider.accentColor, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop ringing timer alarm")
                }
            } else if provider.isActive {
                HStack(alignment: .center, spacing: 10) {
                    Text(provider.formattedRemaining)
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        provider.addMinute()
                    } label: {
                        Text("+1m")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        provider.togglePauseResume()
                    } label: {
                        Image(systemName: provider.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 28, height: 28)
                            .background(provider.accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(provider.isRunning ? "Pause timer" : "Resume timer")
                }

                ProgressView(value: provider.progress)
                    .tint(provider.accentColor)
            } else {
                HStack(spacing: 5) {
                    ForEach([1, 5, 10, 25], id: \.self) { minutes in
                        Button {
                            provider.startPreset(minutes: minutes)
                        } label: {
                            Text("\(minutes)m")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        provider.setCustomPickerVisible(true)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(provider.accentColor)
                            .frame(width: 30)
                            .padding(.vertical, 7)
                            .background(provider.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Custom timer duration")
                    .accessibilityLabel("Custom timer duration")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(provider.isFinished && provider.ringPulse ? 0.10 : 0.055))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    provider.isActive ? provider.accentColor.opacity(provider.isFinished ? (provider.ringPulse ? 0.90 : 0.40) : 0.32) : Color.white.opacity(0.08),
                    lineWidth: provider.isFinished ? 1.25 : 0.75
                )
        }
    }
}
