import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let coordinator = GestureCoordinator()
    private var macrosWindowController: MacrosWindowController?
    private var statusItem: NSStatusItem!
    private var enabledMenuItem: NSMenuItem!
    private var statusMenuItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()

        let windowController = MacrosWindowController(
            coordinator: coordinator,
            actionRunner: coordinator.makeActionRunner()
        )
        macrosWindowController = windowController

        coordinator.onStatusUpdated = { [weak self] in
            self?.updateMenuUI()
            self?.macrosWindowController?.refresh()
        }
        coordinator.onRecordingLivePoints = { [weak self] points in
            self?.macrosWindowController?.forwardTrackpadLivePoints(points)
        }
        coordinator.onRecordingCompletedStroke = { [weak self] stroke in
            self?.macrosWindowController?.forwardTrackpadCompletedStroke(stroke)
        }
        coordinator.onRecordingCancelled = { [weak self] in
            self?.macrosWindowController?.forwardTrackpadCancelled()
        }
        coordinator.onActionError = { [weak self] title, message in
            self?.presentErrorAlert(title: title, message: message)
        }

        coordinator.start()
        updateMenuUI()
        windowController.showWindowAndFocus()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutdown()
    }

    func menuWillOpen(_ menu: NSMenu) {
        coordinator.refreshSystemStatus()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About TrackpadGestures", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide TrackpadGestures", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthersItem = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit TrackpadGestures", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (enables standard copy/paste/cut/select-all in text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let symbol = NSImage(systemSymbolName: "rectangle.and.hand.point.up.left", accessibilityDescription: "TrackpadGestures") {
                symbol.isTemplate = true
                button.image = symbol
            } else {
                button.title = "TG"
            }
        }

        let menu = NSMenu()
        menu.delegate = self

        let openItem = NSMenuItem(title: "Open TrackpadGestures", action: #selector(openMainWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        enabledMenuItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        enabledMenuItem.target = self
        menu.addItem(enabledMenuItem)

        menu.addItem(.separator())

        // Placeholder items for overall status + 5 subsystem status lines.
        for _ in 0..<6 {
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            statusMenuItems.append(item)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func updateMenuUI() {
        enabledMenuItem.state = coordinator.isEnabled ? .on : .off

        let lines = [coordinator.overallStatusText] + coordinator.detailStatusLines
        for (index, item) in statusMenuItems.enumerated() {
            if index < lines.count {
                item.title = lines[index]
                item.isHidden = false
            } else {
                item.isHidden = true
            }
        }
    }

    @objc private func openMainWindow() {
        macrosWindowController?.showWindowAndFocus()
    }

    @objc private func toggleEnabled() {
        coordinator.isEnabled.toggle()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
