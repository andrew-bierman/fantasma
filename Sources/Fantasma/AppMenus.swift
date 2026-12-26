import AppKit

@MainActor
enum AppMenus {
    /// The menu bar only exists while Fantasma runs with the regular
    /// activation policy (a normal window is focused); the float returns to
    /// accessory, which hides it again.
    static func main(target: AppDelegate) -> NSMenu {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(
            title: "About Fantasma",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: ",")
        settingsItem.target = target
        appMenu.addItem(settingsItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = target
        appMenu.addItem(updatesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(
            title: "Quit Fantasma",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(NSMenuItem(
            title: "Undo",
            action: Selector(("undo:")),
            keyEquivalent: "z"
        ))
        let redoItem = NSMenuItem(
            title: "Redo",
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(
            title: "Cut",
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        ))
        editMenu.addItem(NSMenuItem(
            title: "Copy",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        ))
        editMenu.addItem(NSMenuItem(
            title: "Paste",
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        ))
        editMenu.addItem(NSMenuItem(
            title: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        ))

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        let newWindowItem = NSMenuItem(title: "New Tiled Window", action: #selector(AppDelegate.newWindowFromMenu(_:)), keyEquivalent: "n")
        newWindowItem.target = target
        windowMenu.addItem(newWindowItem)
        windowMenu.addItem(NSMenuItem(
            title: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        windowMenu.addItem(NSMenuItem(
            title: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))

        return mainMenu
    }

    /// The menu-bar ghost's menu.
    static func status(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Show/Hide Float", action: #selector(AppDelegate.toggleFloatFromMenu(_:)), keyEquivalent: "")
        toggleItem.target = target
        menu.addItem(toggleItem)
        let newWindowItem = NSMenuItem(title: "New Tiled Window", action: #selector(AppDelegate.newWindowFromMenu(_:)), keyEquivalent: "")
        newWindowItem.target = target
        menu.addItem(newWindowItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: "")
        settingsItem.target = target
        menu.addItem(settingsItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = target
        menu.addItem(updatesItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Fantasma", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quitItem.target = NSApp
        menu.addItem(quitItem)
        return menu
    }
}
