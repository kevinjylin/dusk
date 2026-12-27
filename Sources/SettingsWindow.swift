import SwiftUI
import Combine
import ServiceManagement
import Carbon.HIToolbox

enum SettingsPage: String, Codable, CaseIterable {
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

/// `Dusk --settings`: only the window, for as long as it is open. SettingsLink.swift explains why.
final class SettingsApp: NSObject, NSApplicationDelegate {
    private var window: SettingsWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        // Anything a framework prints goes to the log, not into the messages.
        let output = FileHandle(fileDescriptor: dup(STDOUT_FILENO))
        output.survivesClosing()
        dup2(STDERR_FILENO, STDOUT_FILENO)
        _ = MessageReader<SettingsUpdate>(.standardInput, closed: { exit(0) }) { [self] update in   // Dusk itself has quit
            if let window { window.model.receive(update) } else {
                window = SettingsWindow(SettingsModel(update.state) { output.send($0) })
            }
            if update.show { window?.show(update.page) }
        }
    }
}

/// The window's copy of the state. Its own changes show at once, without waiting for the answer.
final class SettingsModel: ObservableObject, LightEditor {
    @Published private(set) var state: SettingsState
    private let output: (SettingsRequest) -> Void
    private var sent = 0
    private var monitor: Any?, resign: NSObjectProtocol?

    init(_ state: SettingsState, output: @escaping (SettingsRequest) -> Void) {
        self.state = state
        self.output = output
    }

    func receive(_ update: SettingsUpdate) {
        guard update.answered == sent else { return }   // from before the last change, which would undo it for a moment
        state = update.state
        if state.recording == nil { stopListening() }
    }

    func send(_ command: SettingsCommand) {
        sent += 1
        output(SettingsRequest(number: sent, command: command))
    }

    func bind<T>(_ path: WritableKeyPath<SettingsState, T>, _ command: @escaping (T) -> SettingsCommand) -> Binding<T> {
        Binding(get: { self.state[keyPath: path] }, set: { self.state[keyPath: path] = $0; self.send(command($0)) })
    }

    func bind(_ flag: SettingsState.Flag) -> Binding<Bool> {
        Binding(get: { self.state.flags.contains(flag) }, set: { on in
            if on { self.state.flags.insert(flag) } else { self.state.flags.remove(flag) }
            self.send(.flag(flag, on))
        })
    }

    func bind(_ screen: SettingsState.Screen, _ path: WritableKeyPath<SettingsState.Screen, Double>,
              _ command: @escaping (CGDirectDisplayID, Double) -> SettingsCommand) -> Binding<Double> {
        Binding(get: { (self.state.screens.first { $0.id == screen.id } ?? screen)[keyPath: path] }, set: { value in
            if let i = self.state.screens.firstIndex(where: { $0.id == screen.id }) { self.state.screens[i][keyPath: path] = value }
            self.send(command(screen.id, value))
        })
    }

    func warm(_ phase: Schedule.Phase, _ kelvin: Double) {
        state.warmth.schedule.temperatures[phase] = kelvin
        send(.temperature(phase, kelvin))
    }

    func follow(_ identity: String) {
        state.source = identity
        settings.source = identity
    }

    func exclude(_ id: String, _ name: String?) {
        state.warmth.excluded[id] = name
        send(.exclude(id, name))
    }

    var settings: LightSettings {
        get { state.light }
        set { state.light = newValue; send(.light(newValue)) }
    }
    var location: [Double]? { state.warmth.location }
    func setLocation(_ coordinates: [Double]) {
        state.warmth.location = coordinates
        send(.location(coordinates))
    }

    // MARK: Recording a shortcut. The keys arrive here; Dusk itself lets go of its shortcuts meanwhile.

    func record(_ id: String) {
        stopListening()
        send(.record(id))
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.stopRecording() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == kVK_Escape { stopRecording() }
            else if let new = Chord.captured(event) { stopListening(); send(.assign(id, new)) }
            else { NSSound.beep() }
            return nil
        }
    }

    func stopRecording() {
        guard monitor != nil else { return }
        stopListening()
        send(.record(nil))
    }

    private func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate, ObservableObject {
    @Published var page = UserDefaults.standard.string(forKey: "settingsPage").flatMap(SettingsPage.init) ?? .warmth {
        didSet {
            UserDefaults.standard.set(page.rawValue, forKey: "settingsPage")
            window?.toolbar?.selectedItemIdentifier = page.identifier
            fitPage()
        }
    }
    private(set) var window: NSWindow?
    private var presets: AnyCancellable?
    let model: SettingsModel

    init(_ model: SettingsModel) {
        self.model = model
        super.init()
    }

    // Keep the toolbar in place as the compact presets page grows.
    private func fitPage() {
        guard let window, let content = window.contentView else { return }
        let count = model.state.presets.count
        let limit = min(SettingsView.size.height, (window.screen?.visibleFrame.height ?? 740) - 120)
        let height = page == .presets ? min(limit, count == 0 ? 104 : 156 + CGFloat(count) * 56) : limit
        guard abs(content.frame.height - height) > 1 else { return }
        var frame = window.frame
        frame.origin.y += content.frame.height - height
        frame.size.height += height - content.frame.height
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
    }

    func show(_ selection: SettingsPage?) {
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
            let host = NSHostingView(rootView: SettingsView(navigation: self, model: model))
            host.sizingOptions = []
            panel.contentView = host
            panel.setContentSize(SettingsView.size)
            panel.center()
            panel.setFrameAutosaveName("DuskPreferences")
            panel.initialFirstResponder = host
            window = panel
            fitPage()
            presets = model.$state.map(\.presets.count).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
                if self?.page == .presets { self?.fitPage() }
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

    func windowDidBecomeKey(_ notification: Notification) { model.send(.refresh) }
    func windowDidResignKey(_ notification: Notification) { settle() }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    /// Nothing temporary outlasts looking at it.
    func settle() {
        model.send(.stopPreview)
        model.stopRecording()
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
    @ObservedObject var model: SettingsModel
    private var state: SettingsState { model.state }

    var body: some View {
        Form {
            switch navigation.page {
            case .warmth: WarmthPanel(model: model)
            case .displays: displayPage
            case .automation: automationPage
            case .apps: AppRulesPanel(model: model)
            case .presets: PresetsPanel(model: model)
            case .shortcuts: ShortcutPanel(model: model)
            case .general: generalPage
            }
        }
        .formStyle(.grouped)
        .id(navigation.page)
        .onChange(of: navigation.page) { _, _ in navigation.settle() }
    }
}

extension SettingsView {
    /// For what macOS itself keeps, which this copy can read and change as well as the other.
    private func system(_ read: @escaping () -> Bool, _ write: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: read, set: { write($0); model.objectWillChange.send() })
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
            option("Open at login", "Start Dusk in the menu bar when you sign in.", system({ login.status == .enabled }) { on in
                do { on ? try login.register() : try login.unregister() } catch { NSAlert(error: error).runModal() }
            })
            if login.status == .requiresApproval {
                Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        Section("Keyboard") {
            option("Use brightness keys", "Keep pressing below the minimum to dim further.", model.bind(\.brightnessKeys, SettingsCommand.brightnessKeys))
            if state.brightnessKeys && !state.accessibility {
                Button("Allow Dusk in Accessibility…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }
            option("Global shortcuts", "Use Dusk shortcuts while other apps are active.", model.bind(\.shortcutsOn, SettingsCommand.shortcutsOn))
            Button("Customize Shortcuts…") { navigation.page = .shortcuts }
        }
        Section("macOS") {
            option("Night Shift", system({ Tint.nightShift }) { Tint.nightShift = $0 })
            if Tint.trueToneSupported {
                option("True Tone", system({ Tint.trueTone }) { Tint.trueTone = $0 })
            }
            option("Automatic dark appearance", "Switch to dark mode below 30 lux. Requires System Events access.", lightFlag(\.autoDark))
        }
    }

    private func lightFlag(_ path: WritableKeyPath<LightSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings[keyPath: path] }, set: { model.settings[keyPath: path] = $0 })
    }

    @ViewBuilder var displayPage: some View {
        ForEach(state.screens) { screen in
            Section(screen.name) {
                displaySlider("Brightness", model.bind(screen, \.level, SettingsCommand.brightness), Display.darkestLit...screen.maxLevel)
                if screen.contrast != nil {
                    displaySlider("Contrast", model.bind(screen, \.contrast.orZero, SettingsCommand.contrast))
                }
                if screen.volume != nil {
                    displaySlider("Volume", model.bind(screen, \.volume.orZero, SettingsCommand.volume))
                }
                HStack {
                    Button(screen.isBlackedOut ? "End BlackOut" : "BlackOut", systemImage: "moon.fill") {
                        model.send(.blackOut(screen.id))
                    }
                    Button(screen.isFaceLit ? "End FaceLight" : "FaceLight", systemImage: "sun.max") {
                        model.send(.faceLight(screen.id))
                    }
                    Spacer()
                    if screen.canBoost {
                        Button(screen.boosting ? "Stop XDR" : "Boost XDR") { model.send(.boost(screen.id)) }
                    }
                }
            }
        }
        Section("Below minimum brightness") {
            option("Enhance contrast", model.bind(.subContrast))
            option("Use a dark overlay", "Use this if color-table dimming affects your display profile.", model.bind(.overlayOnly))
        }
        Section("BlackOut") {
            option("Automatically darken the built-in display", "When a separate external display connects.", lightFlag(\.autoBlack))
            option("Dim the keyboard during BlackOut", model.bind(.dimKeyboard))
        }
        if state.screens.contains(where: \.canBoost) {
            Section("XDR · Experimental") {
                option("Double-tap brightness up to boost", model.bind(.boostKeys))
                Picker("Boost limit", selection: model.bind(\.boostLimit, SettingsCommand.boostLimit)) {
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
        let settings = state.light
        if state.activePreset != nil {
            SettingRow("A display preset is active") {
                Button("Resume Automation") { model.send(.applyPreset(nil)) }
            }
        }
        Section("Brightness mode") {
            Picker("Brightness mode", selection: Binding(get: { model.settings.mode }, set: { model.select($0, setLocation: model.setLocation) })) {
                ForEach(LightMode.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().pickerStyle(.segmented)
            switch settings.mode {
            case .manual: Text("Adjust each display using the menu bar or your keyboard.")
            case .sync:
                Picker("Follow brightness from", selection: Binding(get: { state.source }, set: { model.follow($0) })) {
                    ForEach(state.screens, id: \.identity) { Text($0.name).tag($0.identity) }
                }
            case .location:
                SettingRow("Follow the sun", "Brightness follows the sun’s height at your location.") {
                    Button("Edit Location…") { navigation.page = .warmth }
                }
            case .sensor: Text("Adjust brightness to match the light around you.")
            case .clock: Text("Follow the daily schedule below.")
            }
            if let warning = state.lightWarning { Text(warning).foregroundStyle(.secondary) }
        }
        Section("Adaptive learning") {
            option("Learn my brightness adjustments", "Remember corrections for each display in Sync, Sensor and Location modes.", model.bind(\.learning, SettingsCommand.learning))
            if state.learning {
                Button("Reset Learned Brightness") { model.send(.resetLearning) }
            }
        }
        Section("Ambient light") {
            if let lux = Ambient.lux(), lux < 1_000_000 {
                SettingRow(String(format: "%.1f lux", lux), "Current light level") {
                    Button("Set Brightness Here…") { model.calibrate(lux) }
                }
            } else { Text("Ambient sensor unavailable").foregroundStyle(.secondary) }
            option("Use 20% contrast in Sensor mode", lightFlag(\.sensorContrast))
            Button("Reset Sensor Curve") { model.settings.points = LightSettings.defaultPoints }
        }
        Section("Daily schedule") {
            ForEach(settings.clock, id: \.minute) { point in
                SettingRow(String(format: "%02d:%02d", point.minute / 60, point.minute % 60), percent(point.value.brightness) + " brightness") {
                    HStack {
                        Button("Edit…") { model.editClock(point) }
                        Button("Remove", role: .destructive) {
                            model.settings.clock.removeAll { $0.minute == point.minute }
                        }
                    }
                }
            }
            Button("Add Time…", systemImage: "plus") { model.editClock(nil) }
        }
    }
}

struct AppRulesPanel: View {
    @ObservedObject var model: SettingsModel
    @State private var query = ""
    private var rules: [String:LightRule] { model.settings.rules }
    private var apps: [String:String] {
        var names = model.state.warmth.excluded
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
                    Toggle("Pause warmth for " + name, isOn: Binding(get: { model.state.warmth.excluded[id] != nil }, set: { model.exclude(id, $0 ? name : nil) }))
                        .labelsHidden().frame(width: 106)
                    Menu(rule.map { ($0.relative ? "Δ " : "") + percent($0.brightness) } ?? "Default") {
                        Button("Fixed…") { model.editRule(id, relative: false) }
                        Button("Offset…") { model.editRule(id, relative: true) }
                        if rule != nil {
                            Button("Remove") { model.settings.rules[id] = nil }
                        }
                    }.frame(width: 104)
                }
            }
        }
    }
}

struct PresetsPanel: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        let items = model.state.presets
        Section {
            SettingRow("Display presets", "Save brightness, contrast, volume and warmth together.") {
                Button("Save Current Settings…") {
                    if let name = Presets.askName(taken: items.map(\.name)) { model.send(.savePreset(name)) }
                }
            }
        }
        if !items.isEmpty {
            Section("Saved") {
                ForEach(items) { item in
                    SettingRow(item.name, "\(item.screens) display\(item.screens == 1 ? "" : "s")  ·  \(Int(item.kelvin)) K") {
                        HStack {
                            Button(model.state.activePreset == item.id ? "Restore" : "Apply") { model.send(.applyPreset(item.id)) }
                            Button("Delete", role: .destructive) { model.send(.removePreset(item.id)) }
                        }
                    }
                }
            }
        }
    }
}

private extension Optional where Wrapped == Double {
    var orZero: Double { get { self ?? 0 } set { self = newValue } }
}
