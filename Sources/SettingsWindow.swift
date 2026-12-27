import SwiftUI
import ServiceManagement

enum SettingsPage: String, CaseIterable {
    case general = "General", displays = "Displays", warmth = "Warmth"

    var identifier: NSToolbarItem.Identifier { .init(rawValue) }

    var symbol: String {
        switch self {
        case .warmth: "sun.horizon"
        case .displays: "display"
        case .general: "gearshape"
        }
    }
}

/// The window owns the settings views. The menu and the views edit the same
/// controllers, so there is no second settings store or background refresh loop.
final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate, ObservableObject {
    @Published var page: SettingsPage = .warmth {
        didSet {
            window?.toolbar?.selectedItemIdentifier = page.identifier
        }
    }
    private(set) var window: NSWindow?
    private var cleanup: (() -> Void)?

    func show(_ selection: SettingsPage?, app: App) {
        if let selection { page = selection }
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size),
                                 styleMask: [.titled, .closable, .miniaturizable],
                                 backing: .buffered, defer: false)
            panel.title = "Dusk Settings"
            let toolbar = NSToolbar(identifier: "DuskSettings")
            toolbar.delegate = self
            toolbar.displayMode = .iconAndLabel
            panel.toolbarStyle = .preference
            panel.toolbar = toolbar
            toolbar.selectedItemIdentifier = page.identifier
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            let host = NSHostingView(rootView: SettingsView(navigation: self, app: app))
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(SettingsView.size)
            panel.center()
            panel.setFrameAutosaveName("DuskPreferences")
            panel.initialFirstResponder = host
            window = panel
            cleanup = { [weak app] in
                app?.warmth.stopPreview()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPage.allCases.map(\.identifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let section = SettingsPage(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = section.rawValue
        item.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: section.rawValue)
        item.target = self
        item.action = #selector(selectPage(_:))
        return item
    }

    @objc private func selectPage(_ sender: NSToolbarItem) {
        if let selected = SettingsPage(rawValue: sender.itemIdentifier.rawValue) { page = selected }
    }

    func refresh() {
        if window != nil {
            objectWillChange.send()
        }
    }
    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    func windowDidResignKey(_ notification: Notification) { cleanup?() }
    func windowWillClose(_ notification: Notification) {
        cleanup?()
        cleanup = nil
        window?.contentView = nil
        window = nil
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let hint: String
    let control: Control
    init(_ title: String, _ hint: String = "", @ViewBuilder control: () -> Control) {
        self.title = title
        self.hint = hint
        self.control = control()
    }
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if !hint.isEmpty { Text(hint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            control.labelsHidden().accessibilityLabel(title)
        }
    }
}

struct SettingsView: View {
    static var size: NSSize {
        NSSize(width: 636, height: min(606, (NSScreen.main?.visibleFrame.height ?? 720) - 120))
    }
    @ObservedObject var navigation: SettingsWindow
    let app: App

    var body: some View {
        Form {
            switch navigation.page {
            case .warmth: WarmthPanel(warmth: app.warmth)
            case .displays: displayPage
            case .general: generalPage
            }
        }
        .formStyle(.grouped)
        .id(navigation.page)
        .onChange(of: navigation.page) { _, _ in
            app.warmth.stopPreview()
        }
    }
}

extension SettingsView {
    private func binding<T>(_ read: @escaping () -> T, _ write: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: read, set: { value in write(value); navigation.refresh() })
    }

    private func preference(_ key: String, update: @escaping () -> Void = {}) -> Binding<Bool> {
        binding({ UserDefaults.standard.bool(forKey: key) }) {
            UserDefaults.standard.set($0, forKey: key)
            update()
        }
    }

    private func option(_ title: String, _ flag: Binding<Bool>) -> some View {
        option(title, "", flag)
    }

    private func option(_ title: String, _ hint: String, _ flag: Binding<Bool>) -> some View {
        SettingRow(title, hint) { Toggle(title, isOn: flag) }
    }

    @ViewBuilder var generalPage: some View {
        let login = SMAppService.mainApp
        Section("Startup") {
            option("Open at login", "Start Dusk in the menu bar when you sign in.", binding({ login.status == .enabled }) { on in
                do { on ? try login.register() : try login.unregister() } catch { NSAlert(error: error).runModal() }
            })
            if login.status == .requiresApproval {
                Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        Section("Keyboard") {
            option("Use brightness keys", "Keep pressing below the minimum to dim further.", binding({ Settings.keysBelowZero }, app.setBrightnessKeys))
            if Settings.keysBelowZero && !AXIsProcessTrusted() {
                Button("Allow Dusk in Accessibility…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }
            option("Global shortcuts", "Use Dusk shortcuts while other apps are active.", binding({ !Settings.shortcutsOff }, app.setShortcuts))
        }
        Section("macOS") {
            option("Night Shift", binding({ Tint.nightShift }) { Tint.nightShift = $0 })
            if Tint.trueToneSupported {
                option("True Tone", binding({ Tint.trueTone }) { Tint.trueTone = $0 })
            }
            option("Automatic dark appearance", "Switch to dark mode below 30 lux. Requires System Events access.", lightFlag(\.autoDark))
        }
    }

    private func lightFlag(_ path: WritableKeyPath<LightSettings, Bool>) -> Binding<Bool> {
        binding({ app.automation.settings[keyPath: path] }) { app.automation.settings[keyPath: path] = $0 }
    }

    @ViewBuilder var displayPage: some View {
        ForEach(app.displays, id: \.id) { screen in
            Section(screen.name) {
                let level = binding({ screen.level }) { value in
                    screen.level = value
                    app.automation.manualStep(screen)
                }
                displaySlider("Brightness", level, Display.darkestLit...screen.maxLevel)
                if screen.contrast != nil {
                    displaySlider("Contrast", binding({ screen.contrast ?? 0 }, screen.setContrast))
                }
                if screen.volume != nil {
                    displaySlider("Volume", binding({ screen.volume ?? 0 }, screen.setVolume))
                }
                HStack {
                    Button(screen.isBlackedOut ? "End BlackOut" : "BlackOut", systemImage: "moon.fill") {
                        screen.toggleBlackOut(); navigation.refresh()
                    }
                    Button(screen.isFaceLit ? "End FaceLight" : "FaceLight", systemImage: "sun.max") {
                        screen.toggleFaceLight(); navigation.refresh()
                    }
                    Spacer()
                    if screen.canBoost {
                        Button(screen.boosting ? "Stop XDR" : "Boost XDR") {
                            if screen.boosting { screen.stopBoost() } else { screen.startBoost() }
                            navigation.refresh()
                        }
                    }
                }
            }
        }
        Section("Below minimum brightness") {
            option("Enhance contrast", preference("subContrast") { app.displays.forEach { $0.applyDim() } })
            option("Use a dark overlay", "Use this if color-table dimming affects your display profile.", preference("overlayOnly") { app.displays.forEach { $0.applyDim() } })
        }
        Section("BlackOut") {
            option("Automatically darken the built-in display", "When a separate external display connects.", lightFlag(\.autoBlack))
            option("Dim the keyboard during BlackOut", preference("dimKeyboard"))
        }
        if app.displays.contains(where: \.canBoost) {
            Section("XDR · Experimental") {
                option("Double-tap brightness up to boost", preference("boostKeys"))
                let key = "boostFraction"
                Picker("Boost limit", selection: binding({ UserDefaults.standard.object(forKey: key) as? Double ?? 1 }) { UserDefaults.standard.set($0, forKey: key) }) {
                    ForEach([0.25,0.5,0.75,1], id: \.self) { Text(percent($0)) }
                }.pickerStyle(.segmented)
            }
        }
    }

    private func displaySlider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double> = 0...1) -> some View {
        HStack {
            Text(name).frame(width: 82, alignment: .leading)
            Slider(value: value, in: range).labelsHidden().accessibilityLabel(name).tint(.secondary)
            Text(percent(value.wrappedValue)).monospacedDigit().frame(width: 55, alignment: .trailing)
        }
    }
}
