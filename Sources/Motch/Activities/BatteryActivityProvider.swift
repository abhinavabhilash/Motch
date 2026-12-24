import AppKit
import IOKit.ps
import SwiftUI

/// Live battery activity backed by IOKit power source notifications (zero polling).
/// Appears automatically in the notch while charging / plugged in or on low battery (<= 20%).
/// Stays completely quiet while discharging at normal battery levels or on desktops without a battery.
@MainActor
@Observable
final class BatteryActivityProvider: ActivityProvider {
    let id = "battery"
    let displayName = "Battery"
    let priority = 60

    static let lowBatteryThreshold = 20

    private(set) var hasBattery: Bool = false
    private(set) var percentage: Int = 100
    private(set) var isCharging: Bool = false
    private(set) var isPluggedIn: Bool = false
    private(set) var timeRemainingMinutes: Int?

    @ObservationIgnored
    var onChange: (() -> Void)?

    @ObservationIgnored
    private var runLoopSource: CFRunLoopSource?

    var isLowBattery: Bool {
        hasBattery && !isPluggedIn && percentage <= Self.lowBatteryThreshold
    }

    var isActive: Bool {
        hasBattery && (isPluggedIn || isCharging || isLowBattery)
    }

    /// Charge level (0.0...1.0) illuminated around the Motch edge.
    var edgeProgress: Double? {
        guard hasBattery && isActive else { return nil }
        return min(1.0, max(0.0, Double(percentage) / 100.0))
    }

    var accentColor: Color {
        if isPluggedIn || isCharging {
            return Color(red: 0.24, green: 0.86, blue: 0.48) // Green
        }
        if percentage <= 10 {
            return Color(red: 1.0, green: 0.30, blue: 0.28) // Red
        }
        if percentage <= Self.lowBatteryThreshold {
            return Color(red: 1.0, green: 0.74, blue: 0.18) // Amber
        }
        return Color.white.opacity(0.85)
    }

    var statusLabel: String {
        guard hasBattery else { return "AC Power" }
        if isCharging { return "Charging" }
        if isPluggedIn { return percentage >= 99 ? "Full" : "Plugged in" }
        if isLowBattery { return "Low Battery" }
        return "On Battery"
    }

    var formattedTimeRemaining: String? {
        guard let minutes = timeRemainingMinutes, minutes > 0, minutes < 1440 else { return nil }
        let hours = minutes / 60
        let mins = minutes % 60
        if hours > 0 {
            return "\(hours)h \(mins)m"
        }
        return "\(mins)m"
    }

    var symbolName: String {
        if isCharging || isPluggedIn {
            return "bolt.fill"
        }
        switch percentage {
        case 0...15: return "battery.0percent"
        case 16...35: return "battery.25percent"
        case 36...60: return "battery.50percent"
        case 61...85: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    func start() {
        readPowerSourceSnapshot()
        guard runLoopSource == nil else { return }

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ rawContext in
            guard let rawContext else { return }
            let provider = Unmanaged<BatteryActivityProvider>.fromOpaque(rawContext).takeUnretainedValue()
            Task { @MainActor in
                provider.readPowerSourceSnapshot()
            }
        }, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
    }

    func openSourceApp() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Reads current battery state directly from IOKit. Safe to call after sleep/wake too.
    func readPowerSourceSnapshot() {
        let oldActive = isActive
        let oldPercentage = percentage
        let oldCharging = isCharging
        let oldPlugged = isPluggedIn
        let oldHasBattery = hasBattery

        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            hasBattery = false
            if oldHasBattery != hasBattery || oldActive != isActive {
                onChange?()
            }
            return
        }

        var foundBattery = false
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let type = description[kIOPSTypeKey as String] as? String
            guard type == (kIOPSInternalBatteryType as String) else {
                continue
            }
            foundBattery = true

            let current = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maximum = max(1, description[kIOPSMaxCapacityKey as String] as? Int ?? 100)
            percentage = min(100, max(0, Int((Double(current) / Double(maximum)) * 100.0)))

            let powerState = description[kIOPSPowerSourceStateKey as String] as? String
            isPluggedIn = (powerState == (kIOPSACPowerValue as String))
            isCharging = description[kIOPSIsChargingKey as String] as? Bool ?? false

            if isCharging {
                let rawMinutes = description[kIOPSTimeToFullChargeKey as String] as? Int
                timeRemainingMinutes = (rawMinutes ?? -1) > 0 ? rawMinutes : nil
            } else if !isPluggedIn {
                let rawMinutes = description[kIOPSTimeToEmptyKey as String] as? Int
                timeRemainingMinutes = (rawMinutes ?? -1) > 0 ? rawMinutes : nil
            } else {
                timeRemainingMinutes = nil
            }
            break
        }

        hasBattery = foundBattery
        if oldHasBattery != hasBattery
            || oldActive != isActive
            || oldPercentage != percentage
            || oldCharging != isCharging
            || oldPlugged != isPluggedIn {
            onChange?()
        }
    }

    func makeCompactLeading() -> AnyView {
        AnyView(
            Image(systemName: symbolName)
                .font(.system(size: isPluggedIn ? 11.5 : 13, weight: .semibold))
                .foregroundStyle(accentColor)
                .accessibilityLabel(statusLabel)
        )
    }

    func makeCompactTrailing() -> AnyView {
        AnyView(
            Text("\(percentage)%")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isLowBattery ? accentColor : .white)
                .lineLimit(1)
        )
    }

    func makeMinimalBadge() -> AnyView {
        AnyView(
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 2.2)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.05, Double(percentage) / 100.0)))
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: isPluggedIn ? "bolt.fill" : "battery.25percent")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(accentColor)
            }
            .padding(5)
            .accessibilityLabel("Battery \(percentage) percent, \(statusLabel)")
        )
    }

    func makeExpandedView() -> AnyView {
        AnyView(BatteryExpandedCard(provider: self))
    }
}

private struct BatteryExpandedCard: View {
    let provider: BatteryActivityProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(provider.accentColor)
                Text("Battery")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    provider.openSourceApp()
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 18, height: 18)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Battery Settings")
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(provider.hasBattery ? "\(provider.percentage)%" : "AC")
                    .font(.system(size: 23, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)

                Text(provider.statusLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(provider.accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            if provider.hasBattery {
                ProgressView(value: Double(provider.percentage) / 100.0)
                    .tint(provider.accentColor)

                if let timeText = provider.formattedTimeRemaining {
                    Text(provider.isCharging ? "\(timeText) to full" : "\(timeText) remaining")
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(provider.isActive ? provider.accentColor.opacity(0.32) : Color.white.opacity(0.08), lineWidth: 0.75)
        }
    }
}
