import AppKit
import AudioToolbox
import CoreAudio
import SwiftUI

/// Listens to CoreAudio default output device changes (zero polling, public API, no permissions).
/// Briefly displays a sleek connected banner in the notch whenever AirPods, headphones,
/// or a Bluetooth speaker connects as the active output device.
@MainActor
@Observable
final class AudioDeviceActivityProvider: ActivityProvider {
    let id = "audioDevice"
    let displayName = "AirPods & Audio"
    let priority = 110
    let accentColor = Color(red: 0.28, green: 0.84, blue: 0.96)

    private(set) var deviceName: String = "Speakers"
    private(set) var isBluetooth: Bool = false
    private(set) var isHeadphones: Bool = false
    private(set) var isShowingConnectionBanner: Bool = false

    @ObservationIgnored
    var onChange: (() -> Void)?

    @ObservationIgnored
    private var currentDeviceID: AudioDeviceID = kAudioObjectUnknown

    @ObservationIgnored
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    @ObservationIgnored
    private var hideTask: Task<Void, Never>?

    var isActive: Bool {
        isShowingConnectionBanner
    }

    var edgeProgress: Double? {
        isShowingConnectionBanner ? 1.0 : nil
    }

    var symbolName: String {
        let lower = deviceName.lowercased()
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods") { return "airpods" }
        if isBluetooth || isHeadphones || lower.contains("headphone") || lower.contains("beats") || lower.contains("sony") || lower.contains("bose") {
            return "headphones"
        }
        return "hifispeaker.fill"
    }

    func start() {
        // Read initial device silently without flashing a banner on app launch.
        refreshDefaultDevice(announce: false)
        installListener()
    }

    func stop() {
        removeListener()
        hideTask?.cancel()
        hideTask = nil
        if isShowingConnectionBanner {
            isShowingConnectionBanner = false
            onChange?()
        }
    }

    func openSourceApp() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Manually triggers the banner preview (handy for testing from the menu bar).
    func showPreview() {
        refreshDefaultDevice(announce: false)
        showBanner()
    }

    func makeCompactLeading() -> AnyView {
        AnyView(
            Image(systemName: symbolName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accentColor)
                .accessibilityLabel(deviceName)
        )
    }

    func makeCompactTrailing() -> AnyView {
        AnyView(
            Text(shortDisplayName)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
        )
    }

    func makeMinimalBadge() -> AnyView {
        AnyView(
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accentColor)
                .accessibilityLabel("\(deviceName) connected")
        )
    }

    func makeExpandedView() -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text("Audio Output")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        self.openSourceApp()
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .frame(width: 18, height: 18)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open Sound Settings")
                }

                Text(deviceName)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                Text(isBluetooth ? "Bluetooth Audio" : (isHeadphones ? "Wired Headphones" : "Built-in / Output"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(accentColor)
            }
            .padding(10)
            .frame(width: 158, height: 96, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.055))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isActive ? accentColor.opacity(0.38) : Color.white.opacity(0.08), lineWidth: 0.75)
            }
        )
    }

    private var shortDisplayName: String {
        let lower = deviceName.lowercased()
        if lower.contains("airpods pro") { return "AirPods" }
        if lower.contains("airpods max") { return "Max" }
        if lower.contains("airpods") { return "AirPods" }
        return deviceName.count > 9 ? "Audio" : deviceName
    }

    private func showBanner() {
        isShowingConnectionBanner = true
        onChange?()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, let self else { return }
            self.isShowingConnectionBanner = false
            self.onChange?()
        }
    }

    private func installListener() {
        guard listenerBlock == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshDefaultDevice(announce: true)
            }
        }
        listenerBlock = block

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
    }

    private func removeListener() {
        guard let block = listenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        listenerBlock = nil
    }

    private func refreshDefaultDevice(announce: Bool) {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return }

        let previousID = currentDeviceID
        currentDeviceID = deviceID

        let name = readDeviceName(deviceID) ?? "Audio Output"
        let transport = readTransportType(deviceID)
        let bluetooth = (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
        let headphones = isHeadphoneDevice(name: name, transport: transport)

        deviceName = name
        isBluetooth = bluetooth
        isHeadphones = headphones

        if announce && previousID != kAudioObjectUnknown && previousID != deviceID {
            // Highlight Bluetooth, AirPods, or headphones immediately on switch.
            if bluetooth || headphones {
                showBanner()
            } else {
                onChange?()
            }
        } else {
            onChange?()
        }
    }

    private func readDeviceName(_ deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanagedName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &unmanagedName)
        guard status == noErr, let name = unmanagedName?.takeRetainedValue() else { return nil }
        return name as String
    }

    private func readTransportType(_ deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport)
        return status == noErr ? transport : 0
    }

    private func isHeadphoneDevice(name: String, transport: UInt32) -> Bool {
        let lower = name.lowercased()
        return lower.contains("headphone")
            || lower.contains("airpods")
            || lower.contains("earbuds")
            || lower.contains("beats")
            || transport == kAudioDeviceTransportTypeUSB
    }
}
