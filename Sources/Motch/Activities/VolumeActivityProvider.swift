import AppKit
import AudioToolbox
import CoreAudio
import SwiftUI

/// Live system Volume HUD backed by CoreAudio property listeners (zero polling, public API).
/// Pops up in the notch for 1.8 seconds with an illuminated edge matching the exact volume level
/// whenever the user changes volume or mute state.
@MainActor
@Observable
final class VolumeActivityProvider: ActivityProvider {
    let id = "volume"
    let displayName = "Volume HUD"
    let priority = 120

    private(set) var volume: Float = 0.5
    private(set) var isMuted: Bool = false
    private(set) var isShowingHUD: Bool = false
    private(set) var isAvailable: Bool = false

    @ObservationIgnored
    var onChange: (() -> Void)?

    @ObservationIgnored
    private var observedDeviceID: AudioDeviceID = kAudioObjectUnknown

    @ObservationIgnored
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?

    @ObservationIgnored
    private var volumeListener: AudioObjectPropertyListenerBlock?

    @ObservationIgnored
    private var muteListener: AudioObjectPropertyListenerBlock?

    @ObservationIgnored
    private var hideTask: Task<Void, Never>?

    var isActive: Bool {
        isShowingHUD
    }

    var percentage: Int {
        isMuted ? 0 : Int((volume * 100).rounded())
    }

    var accentColor: Color {
        if isMuted {
            return Color.white.opacity(0.45)
        }
        return Color(red: 0.45, green: 0.78, blue: 1.0)
    }

    var edgeProgress: Double? {
        guard isShowingHUD else { return nil }
        return isMuted ? 0.0 : Double(min(1.0, max(0.0, volume)))
    }

    var symbolName: String {
        if isMuted || volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.33 { return "speaker.wave.1.fill" }
        if volume < 0.66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    func start() {
        installDefaultDeviceListener()
        attachToCurrentDefaultDevice(announce: false)
    }

    func stop() {
        detachFromObservedDevice()
        removeDefaultDeviceListener()
        hideTask?.cancel()
        hideTask = nil
        if isShowingHUD {
            isShowingHUD = false
            onChange?()
        }
    }

    func openSourceApp() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func setVolume(_ newVolume: Float) {
        let clamped = min(1.0, max(0.0, newVolume))
        guard observedDeviceID != kAudioObjectUnknown else { return }
        var value = clamped
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            observedDeviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &value
        )
        if status == noErr {
            volume = clamped
            if clamped > 0 && isMuted {
                setMuted(false)
            } else {
                showHUD()
            }
        }
    }

    func setMuted(_ muted: Bool) {
        guard observedDeviceID != kAudioObjectUnknown else { return }
        var value: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            observedDeviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
        if status == noErr {
            isMuted = muted
            showHUD()
        }
    }

    func toggleMute() {
        setMuted(!isMuted)
    }

    func makeCompactLeading() -> AnyView {
        AnyView(
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isMuted ? Color.white.opacity(0.6) : accentColor)
                .accessibilityLabel(isMuted ? "Muted" : "Volume \(percentage) percent")
        )
    }

    func makeCompactTrailing() -> AnyView {
        AnyView(
            Text(isMuted ? "Muted" : "\(percentage)%")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isMuted ? Color.white.opacity(0.55) : .white)
                .lineLimit(1)
        )
    }

    func makeMinimalBadge() -> AnyView {
        AnyView(
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 2.2)
                Circle()
                    .trim(from: 0, to: CGFloat(isMuted ? 0 : volume))
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbolName)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(accentColor)
            }
            .padding(5)
        )
    }

    func makeExpandedView() -> AnyView {
        AnyView(VolumeExpandedCard(provider: self))
    }

    private func showHUD() {
        isShowingHUD = true
        onChange?()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled, let self else { return }
            self.isShowingHUD = false
            self.onChange?()
        }
    }

    private func installDefaultDeviceListener() {
        guard defaultDeviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.attachToCurrentDefaultDevice(announce: false)
            }
        }
        defaultDeviceListener = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
    }

    private func removeDefaultDeviceListener() {
        guard let block = defaultDeviceListener else { return }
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
        defaultDeviceListener = nil
    }

    private func attachToCurrentDefaultDevice(announce: Bool) {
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
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            detachFromObservedDevice()
            isAvailable = false
            return
        }
        if deviceID == observedDeviceID { return }

        detachFromObservedDevice()
        observedDeviceID = deviceID
        readVolume(announce: announce)
        readMute(announce: announce)

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.readVolume(announce: true)
            }
        }
        volumeListener = volBlock
        AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, DispatchQueue.main, volBlock)

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let muteBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.readMute(announce: true)
            }
        }
        muteListener = muteBlock
        AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, muteBlock)
    }

    private func detachFromObservedDevice() {
        guard observedDeviceID != kAudioObjectUnknown else { return }
        if let block = volumeListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &addr, DispatchQueue.main, block)
            volumeListener = nil
        }
        if let block = muteListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedDeviceID, &addr, DispatchQueue.main, block)
            muteListener = nil
        }
        observedDeviceID = kAudioObjectUnknown
    }

    private func readVolume(announce: Bool) {
        guard observedDeviceID != kAudioObjectUnknown else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(observedDeviceID, &address, 0, nil, &size, &value)
        guard status == noErr else {
            isAvailable = false
            return
        }
        isAvailable = true
        let changed = abs(value - volume) > 0.005
        volume = min(1.0, max(0.0, value))
        if announce && changed {
            showHUD()
        }
    }

    private func readMute(announce: Bool) {
        guard observedDeviceID != kAudioObjectUnknown else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(observedDeviceID, &address, 0, nil, &size, &value)
        guard status == noErr else { return }
        let muted = (value != 0)
        let changed = (muted != isMuted)
        isMuted = muted
        if announce && changed {
            showHUD()
        }
    }
}

private struct VolumeExpandedCard: View {
    let provider: VolumeActivityProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(provider.accentColor)
                Text("Volume")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(provider.isMuted ? "Muted" : "\(provider.percentage)%")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(provider.isMuted ? Color.white.opacity(0.55) : provider.accentColor)
            }

            HStack(spacing: 8) {
                Button {
                    provider.toggleMute()
                } label: {
                    Image(systemName: provider.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(provider.isMuted ? .black : .white)
                        .frame(width: 26, height: 26)
                        .background(
                            provider.isMuted ? Color.white.opacity(0.85) : Color.white.opacity(0.10),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(provider.isMuted ? "Unmute" : "Mute")

                Slider(
                    value: Binding(
                        get: { Double(provider.volume) },
                        set: { provider.setVolume(Float($0)) }
                    ),
                    in: 0...1
                )
                .tint(provider.accentColor)
                .disabled(!provider.isAvailable)
            }

            Text(provider.isAvailable ? "Adjusts system output volume" : "No controllable output volume")
                .font(.system(size: 9, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.42))
                .lineLimit(1)
        }
        .padding(10)
        .frame(width: 170, height: 96, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(provider.isActive ? provider.accentColor.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 0.75)
        }
    }
}
