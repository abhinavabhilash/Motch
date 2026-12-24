import AppKit

/// Owns the monochrome menu bar icon and its dropdown menu for Activities, Shelf, settings, and quit.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let stateMachine: IslandStateMachine
    private let shelfStore: ShelfStore
    private let activityManager: ActivityManager
    private let timerProvider: TimerActivityProvider
    private let batteryProvider: BatteryActivityProvider
    private let musicProvider: MusicActivityProvider
    private let audioDeviceProvider: AudioDeviceActivityProvider
    private let volumeProvider: VolumeActivityProvider
    private let onStashClipboard: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    init(
        stateMachine: IslandStateMachine,
        shelfStore: ShelfStore,
        activityManager: ActivityManager,
        timerProvider: TimerActivityProvider,
        batteryProvider: BatteryActivityProvider,
        musicProvider: MusicActivityProvider,
        audioDeviceProvider: AudioDeviceActivityProvider,
        volumeProvider: VolumeActivityProvider,
        onStashClipboard: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.stateMachine = stateMachine
        self.shelfStore = shelfStore
        self.activityManager = activityManager
        self.timerProvider = timerProvider
        self.batteryProvider = batteryProvider
        self.musicProvider = musicProvider
        self.audioDeviceProvider = audioDeviceProvider
        self.volumeProvider = volumeProvider
        self.onStashClipboard = onStashClipboard
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            let symbol = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Motch")
                ?? NSImage(systemSymbolName: "circle.inset.filled", accessibilityDescription: "Motch")
            symbol?.isTemplate = true
            button.image = symbol
            button.toolTip = "Motch"
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let titleItem = NSMenuItem(title: "Motch v1.0", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        let screenItem = NSMenuItem(title: stateMachine.geometry.summary, action: nil, keyEquivalent: "")
        screenItem.isEnabled = false
        menu.addItem(screenItem)

        if batteryProvider.hasBattery {
            let batteryLine = NSMenuItem(
                title: "Battery: \(batteryProvider.percentage)% • \(batteryProvider.statusLabel)",
                action: nil,
                keyEquivalent: ""
            )
            batteryLine.isEnabled = false
            menu.addItem(batteryLine)
        }

        let audioLine = NSMenuItem(
            title: "Audio: \(audioDeviceProvider.deviceName) (\(volumeProvider.isMuted ? "Muted" : "\(volumeProvider.percentage)%"))",
            action: nil,
            keyEquivalent: ""
        )
        audioLine.isEnabled = false
        menu.addItem(audioLine)

        menu.addItem(.separator())

        let toggleTitle = stateMachine.state == .expanded ? "Collapse Island" : "Expand Island"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleIsland), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        // Quick Timer submenu for testing & everyday use.
        let timerMenu = NSMenu()
        if timerProvider.isActive {
            let statusLine = NSMenuItem(title: "Remaining: \(timerProvider.formattedRemaining)", action: nil, keyEquivalent: "")
            statusLine.isEnabled = false
            timerMenu.addItem(statusLine)

            let pauseTitle = timerProvider.isFinished ? "Stop Alarm" : (timerProvider.isRunning ? "Pause" : "Resume")
            let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(toggleTimer), keyEquivalent: "")
            pauseItem.target = self
            timerMenu.addItem(pauseItem)

            let addMinItem = NSMenuItem(title: "Add 1 Minute", action: #selector(addTimerMinute), keyEquivalent: "")
            addMinItem.target = self
            timerMenu.addItem(addMinItem)

            let resetItem = NSMenuItem(title: "Reset Timer", action: #selector(resetTimer), keyEquivalent: "")
            resetItem.target = self
            timerMenu.addItem(resetItem)
        } else {
            for minutes in [1, 5, 10, 25] {
                let item = NSMenuItem(title: "Start \(minutes) min Timer", action: #selector(startTimerPreset(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = minutes
                timerMenu.addItem(item)
            }
            timerMenu.addItem(.separator())
            let customItem = NSMenuItem(title: "Custom Timer…", action: #selector(promptCustomTimer), keyEquivalent: "")
            customItem.target = self
            timerMenu.addItem(customItem)
        }
        let timerParent = NSMenuItem(title: "Timer", action: nil, keyEquivalent: "")
        timerParent.submenu = timerMenu
        menu.addItem(timerParent)

        if musicProvider.hasTrack {
            let musicMenu = NSMenu()
            let trackItem = NSMenuItem(
                title: musicProvider.artist.isEmpty ? musicProvider.title : "\(musicProvider.title) — \(musicProvider.artist)",
                action: nil,
                keyEquivalent: ""
            )
            trackItem.isEnabled = false
            musicMenu.addItem(trackItem)

            let playPauseItem = NSMenuItem(
                title: musicProvider.isPlaying ? "Pause" : "Play",
                action: #selector(toggleMusicPlayback),
                keyEquivalent: ""
            )
            playPauseItem.target = self
            musicMenu.addItem(playPauseItem)

            let nextItem = NSMenuItem(title: "Next Track", action: #selector(nextMusicTrack), keyEquivalent: "")
            nextItem.target = self
            musicMenu.addItem(nextItem)

            let prevItem = NSMenuItem(title: "Previous Track", action: #selector(prevMusicTrack), keyEquivalent: "")
            prevItem.target = self
            musicMenu.addItem(prevItem)

            let musicParent = NSMenuItem(title: musicProvider.source?.displayName ?? "Music", action: nil, keyEquivalent: "")
            musicParent.submenu = musicMenu
            menu.addItem(musicParent)
        }

        menu.addItem(.separator())

        let stashItem = NSMenuItem(title: "Stash Clipboard", action: #selector(stashClipboard), keyEquivalent: "v")
        stashItem.keyEquivalentModifierMask = [.option, .command]
        stashItem.target = self
        menu.addItem(stashItem)

        let usageItem = NSMenuItem(title: "Shelf: \(shelfStore.formattedUsage)", action: nil, keyEquivalent: "")
        usageItem.isEnabled = false
        menu.addItem(usageItem)

        let expiryMenu = NSMenu()
        for option in ShelfExpiry.allCases {
            let item = NSMenuItem(title: option.displayName, action: #selector(selectExpiry(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = (stateMachine.settings.shelfExpiry == option) ? .on : .off
            expiryMenu.addItem(item)
        }
        let expiryParent = NSMenuItem(title: "Shelf Expiry", action: nil, keyEquivalent: "")
        expiryParent.submenu = expiryMenu
        menu.addItem(expiryParent)

        let clearItem = NSMenuItem(title: "Clear Unpinned Items", action: #selector(clearUnpinned), keyEquivalent: "")
        clearItem.target = self
        clearItem.isEnabled = shelfStore.items.contains(where: { !$0.isPinned })
        menu.addItem(clearItem)

        menu.addItem(.separator())

        let hoverItem = NSMenuItem(title: "Enable Hover", action: #selector(toggleHoverEnabled), keyEquivalent: "")
        hoverItem.target = self
        hoverItem.state = stateMachine.settings.isEnabled ? .on : .off
        menu.addItem(hoverItem)

        let hoverDelayMenu = NSMenu()
        for value in [0.08, 0.15, 0.30] {
            let label = value == 0.15 ? "0.15 s (Default)" : String(format: "%.2f s", value)
            let item = NSMenuItem(title: label, action: #selector(selectHoverDelay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = abs(stateMachine.settings.hoverDelay - value) < 0.005 ? .on : .off
            hoverDelayMenu.addItem(item)
        }
        let hoverDelayParent = NSMenuItem(title: "Hover Delay", action: nil, keyEquivalent: "")
        hoverDelayParent.submenu = hoverDelayMenu
        menu.addItem(hoverDelayParent)

        let collapseDelayMenu = NSMenu()
        for value in [0.15, 0.30, 0.60] {
            let label = value == 0.30 ? "0.30 s (Default)" : String(format: "%.2f s", value)
            let item = NSMenuItem(title: label, action: #selector(selectCollapseDelay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = abs(stateMachine.settings.collapseDelay - value) < 0.005 ? .on : .off
            collapseDelayMenu.addItem(item)
        }
        let collapseDelayParent = NSMenuItem(title: "Collapse Delay", action: nil, keyEquivalent: "")
        collapseDelayParent.submenu = collapseDelayMenu
        menu.addItem(collapseDelayParent)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Motch", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleIsland() {
        stateMachine.toggleExpanded()
    }

    @objc private func startTimerPreset(_ sender: NSMenuItem) {
        if let minutes = sender.representedObject as? Int {
            activityManager.setProviderEnabled(timerProvider.id, enabled: true)
            timerProvider.startPreset(minutes: minutes)
        }
    }

    @objc private func promptCustomTimer() {
        activityManager.setProviderEnabled(timerProvider.id, enabled: true)
        stateMachine.selectTab(.activities)
        timerProvider.setCustomPickerVisible(true)
        stateMachine.expandImmediately()
    }

    @objc private func toggleTimer() {
        timerProvider.togglePauseResume()
    }

    @objc private func addTimerMinute() {
        timerProvider.addMinute()
    }

    @objc private func resetTimer() {
        timerProvider.reset()
    }

    @objc private func toggleMusicPlayback() {
        musicProvider.togglePlayPause()
    }

    @objc private func nextMusicTrack() {
        musicProvider.nextTrack()
    }

    @objc private func prevMusicTrack() {
        musicProvider.previousTrack()
    }

    @objc private func stashClipboard() {
        onStashClipboard()
    }

    @objc private func selectExpiry(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let option = ShelfExpiry(rawValue: raw) {
            stateMachine.settings.shelfExpiry = option
            shelfStore.pruneExpired()
        }
    }

    @objc private func clearUnpinned() {
        shelfStore.clearUnpinned()
    }

    @objc private func toggleHoverEnabled() {
        stateMachine.settings.isEnabled.toggle()
        if !stateMachine.settings.isEnabled {
            stateMachine.collapseImmediately(requireExit: false)
        }
    }

    @objc private func selectHoverDelay(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? Double {
            stateMachine.settings.hoverDelay = value
        }
    }

    @objc private func selectCollapseDelay(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? Double {
            stateMachine.settings.collapseDelay = value
        }
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func quitApp() {
        onQuit()
    }
}
