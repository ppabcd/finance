import AppKit

/// The menu bar menus of a regular Mac app: Finance (Settings, Hide, Quit), File (Import Receipts), Edit (so ⌘C, ⌘V and
/// friends reach text fields) and Window.
enum MainMenu {
    @MainActor
    static func install(target: AppDelegate) {
        let mainMenu = NSMenu()
        mainMenu.addItem(submenuItem(appMenu(target: target)))
        mainMenu.addItem(submenuItem(fileMenu(target: target)))
        mainMenu.addItem(submenuItem(editMenu()))
        let windowMenu = windowMenu()
        mainMenu.addItem(submenuItem(windowMenu))
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @MainActor
    private static func appMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "Finance")
        menu.addItem(withTitle: "About Finance", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",").target = target
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide Finance", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "Quit Finance", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @MainActor
    private static func fileMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(withTitle: "Import Receipts…", action: #selector(AppDelegate.importReceipts(_:)), keyEquivalent: "").target = target
        return menu
    }

    @MainActor
    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
            .keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return menu
    }

    @MainActor
    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return menu
    }

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem()
        item.submenu = menu
        return item
    }
}
