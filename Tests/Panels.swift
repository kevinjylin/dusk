import SwiftUI
import Carbon.HIToolbox

func checkPanels(_ warmth: Warmth) {
    let book = Shortcuts()
    let a = Shortcuts.Entry(id: "a", title: "Darker", standard: .none, repeats: false) {}
    let b = Shortcuts.Entry(id: "b", title: "Brighter", standard: .none, repeats: false) {}
    book.configure([a,b])
    let combination = Chord(code: kVK_ANSI_K, mods: cmdKey | optionKey | controlKey, key: "K")
    book.assign(combination, to: a)
    book.assign(combination, to: b)
    precondition(book.chord(a).title == "⌃⌥⌘K" && book.chord(b).code == -1 && book.message.contains("Already"))
    book.assign(.none, to: a)
    book.reset()
    func render<V: View>(_ view: V, file: String) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let size = SettingsView.size
        precondition(size.width > 300 && size.height > 300)
        host.frame = CGRect(origin: .zero, size: size)
        let panel = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        RunLoop.main.run(until: Date() + 0.2)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/" + file + ".png"))
        precondition(!panel.isVisible)
        panel.close()
    }
    let app = App()
    app.shortcuts.configure([a,b])
    let model = SettingsModel(app.settingsState) { _ in }
    let navigation = SettingsWindow(model)
    let toolbar = NSToolbar(identifier: "test")
    precondition(navigation.toolbarSelectableItemIdentifiers(toolbar) == SettingsPage.allCases.map(\.identifier))
    for page in SettingsPage.allCases {
        let item = navigation.toolbar(toolbar, itemForItemIdentifier: page.identifier, willBeInsertedIntoToolbar: true)!
        precondition(item.image != nil && item.label == page.rawValue)
        precondition(NSApp.sendAction(item.action!, to: item.target, from: item))
        precondition(navigation.page == page)
        let view = SettingsView(navigation: navigation, model: model)
        render(view, file: "test-" + page.rawValue.lowercased())
        render(view.environment(\.colorScheme, .dark), file: "test-dark-" + page.rawValue.lowercased())
    }
    print("Passed native toolbar navigation and rendered seven settings sections in light and dark appearance")
}
