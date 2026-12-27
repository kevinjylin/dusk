import SwiftUI
import ServiceManagement

enum SettingsPage: String, CaseIterable {
    case general = "General", displays = "Displays", warmth = "Warmth", automation = "Automation", apps = "App Rules"
    case presets = "Presets", shortcuts = "Shortcuts"

    var identifier: NSToolbarItem.Identifier { .init(rawValue) }

    var symbol: String {
        switch self {
        case .warmth: "sun.horizon"
        case .displays: "display"
        case .automation: "clock.arrow.circlepath"
        case .apps: "square.grid.2x2"
        case .presets: "square.stack"
        case .shortcuts: "keyboard"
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
            fitPage()
        }
    }
    private(set) var window: NSWindow?
    private var cleanup: (() -> Void)?
    private weak var presets: Presets?

    // Keep the toolbar in place as the compact presets page grows.
    private func fitPage() {
        guard let window, let content = window.contentView else { return }
        let count = presets?.items.count ?? 0
        let limit = min(SettingsView.size.height, (window.screen?.visibleFrame.height ?? 740) - 120)
        let height = page == .presets ? min(limit, count == 0 ? 104 : 156 + CGFloat(count) * 56) : limit
        guard abs(content.frame.height - height) > 1 else { return }
        var frame = window.frame
        frame.origin.y += content.frame.height - height
        frame.size.height += height - content.frame.height
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
    }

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
            presets = app.presets
            window = panel
            fitPage()
            cleanup = { [weak app] in
                app?.warmth.stopPreview()
                if app?.shortcuts.recording != nil { app?.shortcuts.cancel() }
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
            if page == .presets { fitPage() }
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
            case .automation: automationPage
            case .apps: AppRulesPanel(automation: app.automation, warmth: app.warmth)
            case .presets: PresetsPanel(presets: app.presets)
            case .shortcuts: ShortcutPanel(shortcuts: app.shortcuts)
            case .general: generalPage
            }
        }
        .formStyle(.grouped)
        .id(navigation.page)
        .onChange(of: navigation.page) { _, _ in
            app.warmth.stopPreview()
            if app.shortcuts.recording != nil { app.shortcuts.cancel() }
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
            Button("Customize Shortcuts…") { navigation.page = .shortcuts }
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

    @ViewBuilder var automationPage: some View {
        let auto = app.automation
        let settings = auto.settings
        if app.presets.active != nil {
            SettingRow("A display preset is active") {
                Button("Resume Automation") { app.presets.apply(nil); navigation.refresh() }
            }
        }
        Section("Brightness mode") {
            Picker("Brightness mode", selection: binding({ auto.settings.mode }) { auto.select($0, warmth: app.warmth) }) {
                ForEach(LightMode.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().pickerStyle(.segmented)
            switch settings.mode {
            case .manual: Text("Adjust each display using the menu bar or your keyboard.")
            case .sync:
                Picker("Follow brightness from", selection: binding({ auto.source?.identity ?? "" }) { auto.settings.source = $0 }) {
                    ForEach(app.displays, id: \.identity) { Text($0.name).tag($0.identity) }
                }
            case .location:
                SettingRow("Follow the sun", "Brightness follows the sun’s height at your location.") {
                    Button("Edit Location…") { navigation.page = .warmth }
                }
            case .sensor: Text("Adjust brightness to match the light around you.")
            case .clock: Text("Follow the daily schedule below.")
            }
            if let warning = auto.warning { Text(warning).foregroundStyle(.secondary) }
        }
        Section("Adaptive learning") {
            option("Learn my brightness adjustments", "Remember corrections for each display in Sync, Sensor and Location modes.", binding({ auto.learning }) { auto.learning = $0 })
            if auto.learning {
                Button("Reset Learned Brightness") { auto.resetLearning() }
            }
        }
        Section("Ambient light") {
            if let lux = Ambient.lux(), lux < 1_000_000 {
                SettingRow(String(format: "%.1f lux", lux), "Current light level") {
                    Button("Set Brightness Here…") { auto.calibrate(lux); navigation.refresh() }
                }
            } else { Text("Ambient sensor unavailable").foregroundStyle(.secondary) }
            option("Use 20% contrast in Sensor mode", lightFlag(\.sensorContrast))
            Button("Reset Sensor Curve") { auto.settings.points = LightSettings.defaultPoints; navigation.refresh() }
        }
        Section("Daily schedule") {
            ForEach(settings.clock, id: \.minute) { point in
                SettingRow(String(format: "%02d:%02d", point.minute / 60, point.minute % 60), percent(point.value.brightness) + " brightness") {
                    HStack {
                        Button("Edit…") { auto.editClock(point); navigation.refresh() }
                        Button("Remove", role: .destructive) {
                            auto.settings.clock.removeAll { $0.minute == point.minute }; navigation.refresh()
                        }
                    }
                }
            }
            Button("Add Time…", systemImage: "plus") { auto.editClock(nil); navigation.refresh() }
        }
    }
}

struct AppRulesPanel: View {
    @ObservedObject var automation: Automation
    @ObservedObject var warmth: Warmth
    @State private var query = ""
    private var rules: [String:LightRule] { automation.settings.rules }
    private var apps: [String:String] {
        var names = warmth.excluded
        for key in rules.keys where names[key] == nil { names[key] = key }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier { names[id] = app.localizedName ?? id }
        }
        return names.filter { query.isEmpty || $0.value.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        let names = apps
        Section {
            TextField("Search", text: $query, prompt: Text("Find an app")).textFieldStyle(.roundedBorder).labelsHidden()
        } footer: {
            Text("Rules apply when the app is in front.")
        }
        Section {
            HStack {
                Text("Application")
                Spacer()
                Text("Pause warmth").frame(width: 106)
                Text("Brightness").frame(width: 104)
            }.font(.callout).foregroundStyle(.secondary)
            if names.isEmpty { Text("No matching applications.") }
            ForEach(names.keys.sorted { names[$0]! < names[$1]! }, id: \.self) { id in
                let name = names[id] ?? id
                let rule = rules[id]
                HStack {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22, height: 22)
                    }
                    Text(name).lineLimit(1).help(id)
                    Spacer()
                    Toggle("Pause warmth for " + name, isOn: Binding(get: { warmth.excluded[id] != nil }, set: { warmth.excluded[id] = $0 ? name : nil }))
                        .labelsHidden().frame(width: 106)
                    Menu(rule.map { ($0.relative ? "Δ " : "") + percent($0.brightness) } ?? "Default") {
                        Button("Fixed…") { automation.editRule(id, relative: false) }
                        Button("Offset…") { automation.editRule(id, relative: true) }
                        if rule != nil {
                            Button("Remove") { automation.settings.rules[id] = nil }
                        }
                    }.frame(width: 104)
                }
            }
        }
    }
}

struct PresetsPanel: View {
    @ObservedObject var presets: Presets
    var body: some View {
        Section {
            SettingRow("Display presets", "Save brightness, contrast, volume and warmth together.") {
                Button("Save Current Settings…") { presets.save() }
            }
        }
        if !presets.items.isEmpty {
            Section("Saved") {
                ForEach(presets.items) { item in
                    SettingRow(item.name, "\(item.screens.count) display\(item.screens.count == 1 ? "" : "s")  ·  \(Int(item.kelvin)) K") {
                        HStack {
                            Button(presets.active == item.id ? "Restore" : "Apply") { presets.apply(item) }
                            Button("Delete", role: .destructive) { presets.remove(item) }
                        }
                    }
                }
            }
        }
    }
}
