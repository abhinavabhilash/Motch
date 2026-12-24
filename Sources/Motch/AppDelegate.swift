import AppKit
import SwiftUI

/// Coordinates app startup, Shelf persistence, global `⌥⌘V` hotkey,
/// display/wake/accessibility notifications, panel controller, menu bar, and Settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let launchAtLogin = LaunchAtLoginModel()
    private var shelfStore: ShelfStore?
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

        shelfStore.onFeedback = { [weak stateMachine] feedback in
            stateMachine?.showTransientFeedback(feedback)
        }

        let panelController = IslandPanelController(stateMachine: stateMachine, shelfStore: shelfStore)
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
            onStashClipboard: { [weak self] in self?.stashCurrentClipboardSilently() },
            onOpenSettings: { [weak self] in self?.showSettingsWindow() },
            onQuit: { NSApp.terminate(nil) }
        )

        registerSystemObservers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        globalHotKey?.unregister()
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
    }

    @objc private func handleAccessibilityChanged() {
        stateMachine?.updateReduceMotion()
    }

    private func showSettingsWindow() {
        guard let stateMachine, let shelfStore else { return }
        launchAtLogin.refresh()

        let view = SettingsView(
            settings: settings,
            shelfStore: shelfStore,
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
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 500),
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
