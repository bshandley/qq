import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settingsStore: SettingsStore!
    private var viewModel: AskSessionViewModel!
    private var panelController: SpotlightPanelController!
    private var hotkeyManager: HotkeyManager!
    private var settingsWindow: NSWindow?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Pure menu bar utility — no Dock icon
        NSApp.setActivationPolicy(.accessory)
        setupMainMenuForEditingShortcuts()

        settingsStore = SettingsStore()
        viewModel = AskSessionViewModel(settingsStore: settingsStore)
        panelController = SpotlightPanelController(viewModel: viewModel, settingsStore: settingsStore)
        hotkeyManager = HotkeyManager()

        viewModel.onOpenSettings = { [weak self] in
            self?.openSettings()
        }

        hotkeyManager.onTrigger = { [weak self] in
            self?.panelController.togglePanel()
        }

        hotkeyManager.register(shortcut: settingsStore.settings.hotkey)

        settingsStore.onSettingsChanged = { [weak self] updated in
            guard let self else { return }
            self.hotkeyManager.register(shortcut: updated.hotkey)
            self.panelController.applyAppearanceSettings(updated)
            self.statusItem?.button?.toolTip = "qq — Press \(updated.hotkey.displayString) to ask a quick question"
            self.rebuildStatusMenu()
        }

        setupStatusBarItem()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.unregister()
        viewModel?.stopEverythingForDismiss()
    }

    // MARK: - Status Bar Menu

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = MenuBarIcon.makeQQTemplateImage()
            button.toolTip = "qq — Press \(settingsStore.settings.hotkey.displayString) to ask a quick question"
        }
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let settings = settingsStore.settings

        let askItem = NSMenuItem(
            title: "Ask a Quick Question   \(settings.hotkey.displayString)",
            action: #selector(triggerAsk),
            keyEquivalent: ""
        )
        askItem.image = NSImage(systemSymbolName: "text.cursor", accessibilityDescription: nil)
        askItem.target = self
        menu.addItem(askItem)

        menu.addItem(.separator())

        let active = settings.activeProfile
        let endpointHeader = NSMenuItem(
            title: "Endpoint: \(active.name)" + (active.model.isEmpty ? "" : " (\(active.model))"),
            action: nil,
            keyEquivalent: ""
        )
        endpointHeader.isEnabled = false
        menu.addItem(endpointHeader)

        let profileSubmenuItem = NSMenuItem(title: "Switch Endpoint", action: nil, keyEquivalent: "")
        let profileSubmenu = NSMenu()
        for profile in settings.profiles {
            let item = NSMenuItem(title: profile.name, action: #selector(selectProfileFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = profile.id
            item.state = (profile.id == settings.selectedProfileID) ? .on : .off
            profileSubmenu.addItem(item)
        }
        profileSubmenuItem.submenu = profileSubmenu
        menu.addItem(profileSubmenuItem)

        if !active.cachedModels.isEmpty {
            let modelSubmenuItem = NSMenuItem(
                title: "Model: \(active.model.isEmpty ? "Auto" : active.model)",
                action: nil,
                keyEquivalent: ""
            )
            let modelSubmenu = NSMenu()
            for model in active.cachedModels {
                let prefix = model.isLoaded ? "● " : ""
                let suffix = model.detail.map { " (\($0))" } ?? ""
                let item = NSMenuItem(
                    title: "\(prefix)\(model.displayName)\(suffix)",
                    action: #selector(selectModelFromMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = model.id
                item.state = (model.id == active.model) ? .on : .off
                modelSubmenu.addItem(item)
            }
            modelSubmenuItem.submenu = modelSubmenu
            menu.addItem(modelSubmenuItem)
        }

        menu.addItem(.separator())

        let wikiItem = NSMenuItem(
            title: "Wikipedia Search Context",
            action: #selector(toggleWikipediaFromMenu),
            keyEquivalent: ""
        )
        wikiItem.target = self
        wikiItem.state = settings.useWikipediaSearch ? .on : .off
        menu.addItem(wikiItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit qq", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    public func menuWillOpen(_ menu: NSMenu) {
        viewModel.refreshActiveEndpointModelsInBackground()
        rebuildStatusMenu()
    }

    @objc private func triggerAsk() {
        panelController.togglePanel()
    }

    @objc private func selectProfileFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        settingsStore.selectProfile(id)
        viewModel.refreshActiveEndpointModelsInBackground()
    }

    @objc private func selectModelFromMenu(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String else { return }
        viewModel.selectModel(modelID)
    }

    @objc private func toggleWikipediaFromMenu() {
        settingsStore.settings.useWikipediaSearch.toggle()
    }

    @objc public func openSettings() {
        panelController.hide()

        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 770, height: 590),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "qq Settings"
        window.center()
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: SettingsView(settingsStore: settingsStore)
        )

        self.settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    /// Ensures standard macOS Edit shortcuts (⌘C, ⌘V, ⌘X, ⌘A, ⌘Z) work inside SwiftUI TextFields in an LSUIElement app.
    private func setupMainMenuForEditingShortcuts() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit qq", action: #selector(quitApp), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
