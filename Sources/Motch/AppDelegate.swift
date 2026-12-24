import AppKit
import SwiftUI

/// Coordinates app startup, display/wake/accessibility notifications,
/// the notch panel controller, menu bar item, and Settings window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let launchAtLogin = LaunchAtLoginModel()
    private var stateMachine: IslandStateMachine?
    private var panelController: IslandPanelController?
    private var statusBarController: StatusBarController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NotchGeometry.preferredScreen() else {
            NSApp.terminate(nil)
            return
        }

        let geometry = NotchGeometry.measure(screen: screen)
        let stateMachine = IslandStateMachine(geometry: geometry, settings: settings)
        self.stateMachine = stateMachine

        let panelController = IslandPanelController(stateMachine: stateMachine)
        self.panelController = panelController
        panelController.show()

        self.statusBarController = StatusBarController(
            stateMachine: stateMachine,
            onOpenSettings: { [weak self] in self?.showSettingsWindow() },
            onQuit: { NSApp.terminate(nil) }
        )

        registerSystemObservers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController?.stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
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
        guard let stateMachine else { return }
        launchAtLogin.refresh()

        let view = SettingsView(
            settings: settings,
            launchAtLogin: launchAtLogin,
            geometrySummary: stateMachine.geometry.summary,
            reduceMotion: stateMachine.reduceMotion
        )

        if let window = settingsWindow {
            window.contentView = NSHostingView(rootView: view)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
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
