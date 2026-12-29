import AppKit
import ServiceManagement

enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func set(_ on: Bool) throws {
        let service = SMAppService.mainApp
        if on {
            if service.status != .enabled { try service.register() }
        } else if service.status == .enabled || service.status == .requiresApproval {
            try service.unregister()
        }
    }

    static var description: String {
        switch status {
        case .enabled: "enabled"
        case .requiresApproval: "waiting for approval in System Settings > General > Login Items"
        case .notRegistered, .notFound: "off"
        @unknown default: "unknown"
        }
    }
}

@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    struct Actions {
        var edit, reveal, reload, toggleHidden: () -> Void
        var isHidden: () -> Bool
        var toggleLockScreen: () throws -> Void
        var quit: () -> Void
    }

    var citiesError: String?

    private let actions: Actions
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let errorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var hiddenItem = NSMenuItem()
    private var lockItem = NSMenuItem()
    private var loginItem = NSMenuItem()

    init(actions: Actions) {
        self.actions = actions
        super.init()

        let image = NSImage(systemSymbolName: "globe.asia.australia.fill", accessibilityDescription: "World Clock Wallpaper")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "World Clock Wallpaper"

        menu.delegate = self
        errorItem.isEnabled = false
        menu.addItem(errorItem)
        add("Edit cities…", #selector(edit))
        add("Show in Finder", #selector(reveal))
        menu.addItem(.separator())
        add("Reload", #selector(reload))
        hiddenItem = add("Show my normal wallpaper", #selector(toggleHidden))
        lockItem = add("Show on lock screen", #selector(toggleLockScreen))
        lockItem.isHidden = !LockScreen.isAvailable
        loginItem = add("Open at login", #selector(toggleLogin))
        menu.addItem(.separator())
        add("Quit World Clock Wallpaper", #selector(quit))
        item.menu = menu
    }

    @discardableResult private func add(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        errorItem.isHidden = citiesError == nil
        errorItem.title = "cities.js has a mistake: \(citiesError ?? "")"
        hiddenItem.state = actions.isHidden() ? .on : .off
        lockItem.state = LockScreen.isOn ? .on : .off
        // Greyed out while the normal wallpaper shows, since both use the same system setting.
        lockItem.action = actions.isHidden() ? nil : #selector(toggleLockScreen)
        switch LoginItem.status {
        case .enabled:
            loginItem.state = .on
            loginItem.title = "Open at login"
        case .requiresApproval:
            loginItem.state = .mixed
            loginItem.title = "Open at login (approve in System Settings…)"
        default:
            loginItem.state = .off
            loginItem.title = "Open at login"
        }
    }

    @objc private func edit() { actions.edit() }
    @objc private func reveal() { actions.reveal() }
    @objc private func reload() { actions.reload() }
    @objc private func toggleHidden() { actions.toggleHidden() }
    @objc private func quit() { actions.quit() }

    @objc private func toggleLockScreen() {
        do { try actions.toggleLockScreen() } catch { show(error, title: "Could not change the lock screen") }
    }

    @objc private func toggleLogin() {
        do {
            switch LoginItem.status {
            case .enabled: try LoginItem.set(false)
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try LoginItem.set(true)
                if LoginItem.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            show(error, title: "Could not change the login setting")
        }
    }

    private func show(_ error: any Error, title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        NSApp.activate()
        alert.runModal()
    }
}
