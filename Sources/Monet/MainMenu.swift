import AppKit

/// The menu bar. Without an Edit menu, ⌘C and ⌘V don't work in text fields.
@MainActor
enum MainMenu {
    static func build(for delegate: AppDelegate) -> NSMenu {
        let main = NSMenu()

        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            item.tag = tag
            return item
        }

        _ = menu("Monet", [
            item("About Monet", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(AppDelegate.openSettings), ",", target: delegate),
            .separator(),
            item("Hide Monet", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit Monet", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = menu("Dictation", [
            item("Start or Stop Dictation", #selector(AppDelegate.toggleDictation), "d", target: delegate),
            item("Recover Last Recording", #selector(AppDelegate.recover), target: delegate),
            .separator(),
            item("Start or Stop Meeting", #selector(AppDelegate.toggleMeeting), "r", target: delegate),
        ])
        _ = menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        _ = menu("View", AppPage.allCases.enumerated().map { index, page in
            item(page.title, #selector(AppDelegate.openPage(_:)), "\(index + 1)", target: delegate, tag: index)
        })
        let window = menu("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Monet", #selector(AppDelegate.showWindow), "0", target: delegate),
        ])
        NSApp.windowsMenu = window
        return main
    }
}
