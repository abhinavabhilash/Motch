import AppKit

/// Owns the monochrome menu bar icon and its dropdown menu for Shelf actions, settings, and quit.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let stateMachine: IslandStateMachine
    private let shelfStore: ShelfStore
    private let onStashClipboard: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    init(
        stateMachine: IslandStateMachine,
        shelfStore: ShelfStore,
        onStashClipboard: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.stateMachine = stateMachine
        self.shelfStore = shelfStore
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

        let titleItem = NSMenuItem(title: "Motch v0.2", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        let screenItem = NSMenuItem(title: stateMachine.geometry.summary, action: nil, keyEquivalent: "")
        screenItem.isEnabled = false
        menu.addItem(screenItem)

        menu.addItem(.separator())

        let toggleTitle = stateMachine.state == .expanded ? "Collapse Island" : "Expand Island"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleIsland), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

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
