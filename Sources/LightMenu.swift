import AppKit

extension NSMenu {
    @discardableResult
    func branch(_ title: String) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let child = NSMenu(title: title)
        item.submenu = child
        addItem(item)
        return child
    }
}

extension Automation {
    func select(_ mode: LightMode) {
        settings.mode = mode
    }

    func menu(in parent: NSMenu) {
        let menu = parent.branch("Automation · " + settings.mode.rawValue)
        for mode in LightMode.allCases {
            menu.addItem(ActionItem(mode.rawValue, on: settings.mode == mode) { [self] in
                select(mode)
            })
        }
        let sync = menu.branch("Sync Source")
        for d in screens() {
            sync.addItem(ActionItem(d.name, on: source === d) { [self] in settings.source = d.identity })
        }
    }
}
