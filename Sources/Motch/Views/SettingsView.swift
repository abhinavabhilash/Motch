import ServiceManagement
import SwiftUI

/// Observable wrapper around `SMAppService.mainApp` so SettingsView avoids `@State`
/// (which requires Xcode's SwiftUIMacros plugin on Command Line Tools-only setups).
@MainActor
@Observable
final class LaunchAtLoginModel {
    private(set) var isEnabled: Bool = (SMAppService.mainApp.status == .enabled)
    private(set) var errorMessage: String?

    func refresh() {
        isEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            isEnabled = (SMAppService.mainApp.status == .enabled)
            errorMessage = nil
        } catch {
            isEnabled = (SMAppService.mainApp.status == .enabled)
            errorMessage = "Move Motch.app to /Applications to enable Launch at Login (\(error.localizedDescription))."
        }
    }
}

/// Lightweight macOS Settings window for Motch v0.3.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let shelfStore: ShelfStore
    let activityManager: ActivityManager
    let launchAtLogin: LaunchAtLoginModel
    let geometrySummary: String
    let reduceMotion: Bool
    let onShortcutSettingChanged: (Bool) -> Void

    var body: some View {
        Form {
            Section("Live Activities") {
                ForEach(activityManager.providers, id: \.id) { provider in
                    Toggle(provider.displayName, isOn: Binding(
                        get: { activityManager.isProviderEnabled(provider.id) },
                        set: { activityManager.setProviderEnabled(provider.id, enabled: $0) }
                    ))
                }
            }

            Section("Temporary Shelf") {
                Picker("Expire unpinned items", selection: $settings.shelfExpiry) {
                    ForEach(ShelfExpiry.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Toggle("Global stash shortcut (⌥⌘V)", isOn: Binding(
                    get: { settings.globalStashShortcutEnabled },
                    set: { enabled in
                        settings.globalStashShortcutEnabled = enabled
                        onShortcutSettingChanged(enabled)
                    }
                ))

                LabeledContent("Storage used") {
                    Text(shelfStore.formattedUsage)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack {
                    Button("Reveal Shelf Folder") {
                        shelfStore.revealShelfFolder()
                    }
                    Spacer()
                    Button("Clear Unpinned") {
                        shelfStore.clearUnpinned()
                    }
                    .disabled(!shelfStore.items.contains(where: { !$0.isPinned }))
                }
            }

            Section("Behavior") {
                Toggle("Enable hover activation", isOn: $settings.isEnabled)

                LabeledContent("Hover delay") {
                    HStack(spacing: 8) {
                        Slider(value: $settings.hoverDelay, in: 0.05...0.50, step: 0.01)
                            .frame(width: 150)
                        Text(String(format: "%.2f s", settings.hoverDelay))
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent("Collapse delay") {
                    HStack(spacing: 8) {
                        Slider(value: $settings.collapseDelay, in: 0.10...1.00, step: 0.05)
                            .frame(width: 150)
                        Text(String(format: "%.2f s", settings.collapseDelay))
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent("Peek zone margin") {
                    HStack(spacing: 8) {
                        Slider(value: $settings.peekPadding, in: 8...44, step: 2)
                            .frame(width: 150)
                        Text("\(Int(round(settings.peekPadding))) pt")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                Toggle("Light haptic tap on peek", isOn: $settings.hapticsEnabled)
            }

            Section("System") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))

                if let loginItemError = launchAtLogin.errorMessage {
                    Text(loginItemError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Reduce Motion") {
                    Text(reduceMotion ? "On (simplified fade)" : "Off (spring morph)")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Display") {
                LabeledContent("Active surface") {
                    Text(geometrySummary)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Spacer()
                    Button("Reset to Defaults") {
                        settings.resetDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
