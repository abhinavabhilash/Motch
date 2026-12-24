import AppKit
import SwiftUI

/// Coordinates app startup, Shelf persistence, Activity providers, global `⌥⌘V` hotkey,
/// display/wake/accessibility notifications, panel controller, menu bar, and Settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let launchAtLogin = LaunchAtLoginModel()
    private var shelfStore: ShelfStore?
    private var activityManager: ActivityManager?
    private var timerProvider: TimerActivityProvider?
    private var batteryProvider: BatteryActivityProvider?
    private var musicProvider: MusicActivityProvider?
    private var audioDeviceProvider: AudioDeviceActivityProvider?
    private var volumeProvider: VolumeActivityProvider?
    private var stateMachine: IslandStateMachine?
    private var panelController: IslandPanelController?
    private var statusBarController: StatusBarController?
    private var globalHotKey: GlobalHotKey?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NotchGeometry.preferredScreen() else {
            NSApp.terminate(nil)
            return
        }

        let shelfStore = ShelfStore(settings: settings)
        self.shelfStore = shelfStore
        shelfStore.startMaintenanceLoop()

        let geometry = NotchGeometry.measure(screen: screen)
        let stateMachine = IslandStateMachine(geometry: geometry, settings: settings)
        self.stateMachine = stateMachine

        let activityManager = ActivityManager(settings: settings)
        self.activityManager = activityManager

        let timerProvider = TimerActivityProvider()
        let batteryProvider = BatteryActivityProvider()
        let musicProvider = MusicActivityProvider()
        let audioDeviceProvider = AudioDeviceActivityProvider()
        let volumeProvider = VolumeActivityProvider()

        self.timerProvider = timerProvider
        self.batteryProvider = batteryProvider
        self.musicProvider = musicProvider
        self.audioDeviceProvider = audioDeviceProvider
        self.volumeProvider = volumeProvider

        stateMachine.isShowingTallContent = { [weak stateMachine, weak timerProvider] in
            guard let stateMachine, let timerProvider else { return false }
            return stateMachine.selectedTab == .activities
                && timerProvider.isShowingCustomInput
                && !timerProvider.isActive
        }

        timerProvider.onPickerVisibilityChange = { [weak stateMachine] visible in
            guard let stateMachine else { return }
            if visible {
                stateMachine.notifyTallLayoutChanged()
            } else {
                stateMachine.beginShrinkHold()
            }
        }

        activityManager.onActivitiesChanged = { [weak stateMachine, weak activityManager] in
            guard let stateMachine, let activityManager else { return }
            stateMachine.updateActiveActivityCount(activityManager.activeProviders.count)
        }

        // Register in build-plan order (runtime display priority is resolved by ActivityManager).
        activityManager.register(timerProvider)
        activityManager.register(batteryProvider)
        activityManager.register(musicProvider)
        activityManager.register(audioDeviceProvider)
        activityManager.register(volumeProvider)

        shelfStore.onFeedback = { [weak stateMachine] feedback in
            stateMachine?.showTransientFeedback(feedback)
        }

        let panelController = IslandPanelController(
            stateMachine: stateMachine,
            shelfStore: shelfStore,
            activityManager: activityManager
        )
        self.panelController = panelController
        panelController.show()

        let globalHotKey = GlobalHotKey { [weak self] in
            self?.stashCurrentClipboardSilently()
        }
        self.globalHotKey = globalHotKey
        if settings.globalStashShortcutEnabled {
            globalHotKey.register()
        }

        self.statusBarController = StatusBarController(
            stateMachine: stateMachine,
            shelfStore: shelfStore,
            activityManager: activityManager,
            timerProvider: timerProvider,
            batteryProvider: batteryProvider,
            musicProvider: musicProvider,
            audioDeviceProvider: audioDeviceProvider,
            volumeProvider: volumeProvider,
            onStashClipboard: { [weak self] in self?.stashCurrentClipboardSilently() },
            onOpenSettings: { [weak self] in self?.showSettingsWindow() },
            onQuit: { NSApp.terminate(nil) }
        )

        registerSystemObservers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        globalHotKey?.unregister()
        activityManager?.stopAll()
        if settings.shelfExpiry == .untilQuit {
            shelfStore?.clearUnpinned()
        }
        shelfStore?.stopMaintenanceLoop()
        panelController?.stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func stashCurrentClipboardSilently() {
        shelfStore?.addFromPasteboard(.general, sourceLabel: "Shortcut")
    }

    private func updateGlobalShortcut(enabled: Bool) {
        if enabled {
            globalHotKey?.register()
        } else {
            globalHotKey?.unregister()
        }
    }

    private func registerSystemObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleAccessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
    }

    @objc private func handleScreenParametersChanged() {
        panelController?.repositionForCurrentScreens()
    }

    @objc private func handleSystemDidWake() {
        panelController?.repositionForCurrentScreens()
        batteryProvider?.readPowerSourceSnapshot()
    }

    @objc private func handleAccessibilityChanged() {
        stateMachine?.updateReduceMotion()
    }

    private func showSettingsWindow() {
        guard let stateMachine, let shelfStore, let activityManager else { return }
        launchAtLogin.refresh()

        let view = SettingsView(
            settings: settings,
            shelfStore: shelfStore,
            activityManager: activityManager,
            launchAtLogin: launchAtLogin,
            geometrySummary: stateMachine.geometry.summary,
            reduceMotion: stateMachine.reduceMotion,
            onShortcutSettingChanged: { [weak self] enabled in
                self?.updateGlobalShortcut(enabled: enabled)
            }
        )

        if let window = settingsWindow {
            window.contentView = NSHostingView(rootView: view)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 630),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Motch Settings"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: view)
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
