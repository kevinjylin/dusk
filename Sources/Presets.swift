import AppKit

/// Corrections are local to a narrow part of the original curve. This keeps a
/// nighttime adjustment from shifting the entire daytime brightness range.
struct LearningCurve: Codable {
    struct Point: Codable {
        var input: Double
        var output: Double
    }
    private(set) var points: [Int: Point] = [:]
    mutating func learn(input: Double, output: Double) {
        guard output > -1 else { return }
        points[Int((input * 20).rounded())] = Point(input: input, output: output)
    }
    func predict(_ x: Double) -> Double {
        let left = points.values.filter { $0.input <= x }.max { $0.input < $1.input }
        let right = points.values.filter { $0.input > x }.min { $0.input < $1.input }
        if let a = left, let b = right, b.input - a.input <= 0.3 {
            return a.output + (b.output - a.output) * (x - a.input) / (b.input - a.input)
        }
        let point = [left, right].compactMap { $0 }.min { abs($0.input - x) < abs($1.input - x) }
        guard let point else { return x }
        let weight = max(0, 1 - abs(x - point.input) / 0.15)
        return x + weight * (point.output - x)
    }
}

struct DisplayPreset: Codable, Identifiable {
    struct Values: Codable {
        let brightness: Double
        let contrast: Double?
        let volume: Double?
        init(_ d: Display) {
            brightness = max(Display.darkestLit, d.withoutEffects.level)
            contrast = d.withoutEffects.contrast
            volume = d.volume
        }

        func restore(_ d: Display) {
            d.endBlackOut()
            d.endFaceLight()
            d.stopBoost()
            d.level = brightness
            if let contrast, d.contrast != nil { d.setContrast(contrast) }
            if let volume, d.volume != nil { d.setVolume(volume) }
        }
    }
    let id: String
    let name: String
    let screens: [String: Values]
    let kelvin: Double

    static func capture(_ displays: [Display]) -> [String: Values] {
        Dictionary(displays.map { ($0.identity, Values($0)) }, uniquingKeysWith: { first, _ in first })
    }
}

final class Presets: ObservableObject {
    private let defaults = UserDefaults.standard
    @Published private(set) var items: [DisplayPreset] {
        didSet { defaults.set(try? JSONEncoder().encode(items), forKey: "displayPresets") }
    }
    private var previous: [String: DisplayPreset.Values] = [:]
    @Published private(set) var active: String?
    private let automation: Automation
    private let warmth: Warmth
    var changed: () -> Void = {}

    init(_ automation: Automation, _ warmth: Warmth) {
        self.automation = automation
        self.warmth = warmth
        items = UserDefaults.standard.data(forKey: "displayPresets").flatMap {
            try? JSONDecoder().decode([DisplayPreset].self, from: $0)
        } ?? []
    }

    func apply(_ preset: DisplayPreset?) {
        let screens = automation.screens()
        if let preset, preset.id != active {
            guard screens.contains(where: { preset.screens[$0.identity] != nil }) else { NSSound.beep(); return }
            if active == nil { automation.beginPreset() }
            previous.merge(DisplayPreset.capture(screens)) { original, _ in original }
            active = preset.id
            for screen in screens {
                (preset.screens[screen.identity] ?? previous[screen.identity])?.restore(screen)
            }
            warmth.usePreset(preset.kelvin)
        } else if active != nil {
            active = nil
            for screen in screens { previous[screen.identity]?.restore(screen) }
            previous.removeAll()
            warmth.usePreset(nil)
            automation.endPreset()
        }
    }

    func menu(in parent: NSMenu, badge: (String) -> String) {
        let menu = parent.branch("Display Presets")
        if active != nil {
            menu.addItem(ActionItem("Resume Previous Settings") { [weak self] in self?.apply(nil) })
        }
        for item in items {
            menu.addItem(ActionItem(item.name, on: item.id == active, shortcut: badge(item.id)) { [weak self] in self?.apply(item) })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Save Current Settings…") { [weak self] in
            guard let self, let name = Self.askName(taken: items.map(\.name)) else { return }
            save(name)
        })
        if !items.isEmpty {
            let remove = menu.branch("Delete Preset")
            for item in items {
                remove.addItem(ActionItem(item.name) { [weak self] in
                    self?.remove(item)
                })
            }
        }
    }

    func remove(_ item: DisplayPreset) {
        if active == item.id { apply(nil) }
        items.removeAll { $0.id == item.id }
        changed()
    }

    func save(_ name: String) {
        items.append(DisplayPreset(id: UUID().uuidString, name: name, screens: DisplayPreset.capture(automation.screens()), kelvin: warmth.kelvin))
        changed()
    }

    static func askName(taken: [String]) -> String? {
        let alert = NSAlert()
        alert.messageText = "Save display preset"
        alert.informativeText = "Saves brightness, contrast, volume and current warmth. Applying a preset temporarily pauses brightness automation."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "Preset name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !taken.contains(where: { $0.lowercased() == name.lowercased() }) { return name }
            alert.informativeText = "Choose a unique name."
        }
        return nil
    }
}
