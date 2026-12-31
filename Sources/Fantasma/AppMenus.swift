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

        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        mainMenu.addItem(submenu("View", target: target, [
            ("Find", #selector(AppDelegate.findFromMenu(_:)), "f"),
            nil,
            ("Bigger", #selector(AppDelegate.biggerFromMenu(_:)), "="),
            ("Smaller", #selector(AppDelegate.smallerFromMenu(_:)), "-"),
            ("Actual Size", #selector(AppDelegate.actualSizeFromMenu(_:)), "0"),
            nil,
            ("Clear", #selector(AppDelegate.clearFromMenu(_:)), "k"),
        ]))
        mainMenu.addItem(submenu("Shell", target: target, [
            ("Previous Prompt", #selector(AppDelegate.previousPromptFromMenu(_:)), up),
            ("Next Prompt", #selector(AppDelegate.nextPromptFromMenu(_:)), down),
        ]))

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
        let tileFloatItem = NSMenuItem(title: "Tile Float", action: #selector(AppDelegate.toggleTileFloatFromMenu(_:)), keyEquivalent: "t")
        tileFloatItem.target = target
        tileFloatItem.keyEquivalentModifierMask = [.command, .shift]
        windowMenu.addItem(tileFloatItem)
        windowMenu.addItem(NSMenuItem(
            title: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))
        windowMenu.addItem(.separator())
        let keepVisibleItem = pinItem(target: target, key: "p")
        keepVisibleItem.keyEquivalentModifierMask = [.command, .shift]
        windowMenu.addItem(keepVisibleItem)

        return mainMenu
    }

    /// Items that act on the focused terminal; nil is a separator.
    private static func submenu(
        _ title: String, target: AppDelegate, _ entries: [(title: String, action: Selector, key: String)?]
    ) -> NSMenuItem {
        let menu = NSMenu(title: title)
        for entry in entries {
            guard let entry else {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: entry.title, action: entry.action, keyEquivalent: entry.key)
            item.target = target
            menu.addItem(item)
        }
        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    /// Checked while the float is pinned, see `validateMenuItem`.
    private static func pinItem(target: AppDelegate, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: "Keep Float Visible", action: #selector(AppDelegate.togglePinFromMenu(_:)), keyEquivalent: key)
        item.target = target
        return item
    }

    /// The menu-bar ghost's menu.
    static func status(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Show/Hide Float", action: #selector(AppDelegate.toggleFloatFromMenu(_:)), keyEquivalent: "")
        toggleItem.target = target
        menu.addItem(toggleItem)
        menu.addItem(pinItem(target: target, key: ""))
        let newWindowItem = NSMenuItem(title: "New Tiled Window", action: #selector(AppDelegate.newWindowFromMenu(_:)), keyEquivalent: "")
        newWindowItem.target = target
        menu.addItem(newWindowItem)
        let tileFloatItem = NSMenuItem(title: "Tile Float", action: #selector(AppDelegate.toggleTileFloatFromMenu(_:)), keyEquivalent: "")
        tileFloatItem.target = target
        menu.addItem(tileFloatItem)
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

extension AppDelegate: NSMenuItemValidation {
    private static let terminalActions: Set<Selector> = [
        #selector(findFromMenu(_:)),
        #selector(biggerFromMenu(_:)),
        #selector(smallerFromMenu(_:)),
        #selector(actualSizeFromMenu(_:)),
        #selector(clearFromMenu(_:)),
        #selector(previousPromptFromMenu(_:)),
        #selector(nextPromptFromMenu(_:)),
    ]

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleTileFloatFromMenu(_:)) {
            menuItem.title = TileFloat.menuTitle(for: focusedTileFloatKind)
            return TileFloat.isEnabled(hasFloatSurface: surface != nil, focusedIsNormal: focusedNormalWindow != nil)
        }
        if menuItem.action == #selector(togglePinFromMenu(_:)) {
            menuItem.state = pinned ? .on : .off
            return true
        }
        guard let action = menuItem.action, Self.terminalActions.contains(action) else { return true }
        return focusedSurface != nil
    }

    @objc func findFromMenu(_ sender: Any?) { toggleFindInFocusedTerminal() }
    @objc func biggerFromMenu(_ sender: Any?) { focusedSurface?.applyFontZoom(.increase) }
    @objc func smallerFromMenu(_ sender: Any?) { focusedSurface?.applyFontZoom(.decrease) }
    @objc func actualSizeFromMenu(_ sender: Any?) { focusedSurface?.applyFontZoom(.reset) }
    @objc func clearFromMenu(_ sender: Any?) { focusedSurface?.terminalView.performBindingAction("clear_screen") }
    @objc func previousPromptFromMenu(_ sender: Any?) { focusedSurface?.terminalView.jumpToPrompt(by: -1) }
    @objc func nextPromptFromMenu(_ sender: Any?) { focusedSurface?.terminalView.jumpToPrompt(by: 1) }
}
