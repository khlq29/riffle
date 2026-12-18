import AppKit

/// The menu bar. Each command goes to whoever handles it: the viewer window for the photo commands,
/// the app delegate for Open, and AppKit for the rest.
enum MainMenu {
    static func make() -> NSMenu {
        let bar = NSMenu()
        add(appName, to: bar, [
            item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("File", to: bar, [
            item("Open…", #selector(AppDelegate.openDocument(_:)), "o"),
            .separator(),
            item("Show in Finder", #selector(ViewerWindowController.showInFinder(_:)), "r"),
            item("Share…", #selector(ViewerWindowController.sharePhoto(_:))),
            item("Set Desktop Picture", #selector(ViewerWindowController.setDesktopPicture(_:))),
            .separator(),
            item("Move to Trash", #selector(ViewerWindowController.moveToTrash(_:)), "\u{8}"),  // ⌘⌫
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add("Edit", to: bar, [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Copy", #selector(ViewerWindowController.copyPhoto(_:)), "c"),
        ])
        add("View", to: bar, [
            item("Show Thumbnails", #selector(ViewerWindowController.toggleThumbnails(_:)), "t", []),
            sortBy(),
            .separator(),
            item("Zoom In", #selector(ViewerWindowController.zoomIn(_:)), "="),
            hidden(item("Zoom In", #selector(ViewerWindowController.zoomIn(_:)), "+")),  // ⌘+ as well
            item("Zoom Out", #selector(ViewerWindowController.zoomOut(_:)), "-"),
            item("Zoom to Fit", #selector(ViewerWindowController.zoomToFit(_:)), "0"),
            .separator(),
            item("Open Photos in Full Screen", #selector(ViewerWindowController.toggleOpenFullScreen(_:))),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        add("Go", to: bar, [
            item("Next Photo", #selector(ViewerWindowController.nextPhoto(_:)), key(NSRightArrowFunctionKey), []),
            item("Previous Photo", #selector(ViewerWindowController.previousPhoto(_:)), key(NSLeftArrowFunctionKey), []),
            .separator(),
            item("First Photo", #selector(ViewerWindowController.firstPhoto(_:)), key(NSHomeFunctionKey), []),
            item("Last Photo", #selector(ViewerWindowController.lastPhoto(_:)), key(NSEndFunctionKey), []),
        ])
        NSApp.windowsMenu = add("Window", to: bar, [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
        ])
        return bar
    }

    /// View › Sort By: Name, Date Added, Date Modified or Date Created.
    private static func sortBy() -> NSMenuItem {
        let menu = NSMenu(title: "Sort By")
        for order in PhotoList.Order.allCases {
            let entry = item(order.title, #selector(ViewerWindowController.sortPhotos(_:)))
            entry.representedObject = order.rawValue
            menu.addItem(entry)
        }
        let holder = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }

    @discardableResult
    private static func add(_ title: String, to bar: NSMenu, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        for item in items { menu.addItem(item) }
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        bar.addItem(holder)
        return menu
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    /// An item that isn't shown but whose keys still work, for a second shortcut to a command.
    private static func hidden(_ item: NSMenuItem) -> NSMenuItem {
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
        return item
    }

    /// The key equivalent for an arrow, Home or End key.
    private static func key(_ code: Int) -> String { String(Character(Unicode.Scalar(UInt32(code))!)) }
}
