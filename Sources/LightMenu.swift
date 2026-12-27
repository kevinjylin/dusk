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

/// Whatever holds the brightness settings: the automation itself, or the window's copy of them.
protocol LightEditor: AnyObject {
    var settings: LightSettings { get set }
    var location: [Double]? { get }
}

extension LightEditor {
    private func form(_ title: String, _ fields: [(String, String)], validate: ([String]) -> Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: fields.count * 32))
        var inputs: [NSTextField] = []
        for (i, field) in fields.enumerated() {
            let y = (fields.count - i - 1) * 32
            let label = NSTextField(labelWithString: field.0)
            label.frame = NSRect(x: 0, y: y, width: 240, height: 23)
            let input = NSTextField(string: field.1)
            input.frame = NSRect(x: 241, y: y, width: 106, height: 25)
            view.addSubview(label); view.addSubview(input)
            inputs.last?.nextKeyView = input
            inputs.append(input)
        }
        alert.accessoryView = view
        alert.window.initialFirstResponder = inputs.first
        while alert.runModal() == .alertFirstButtonReturn {
            if validate(inputs.map { $0.stringValue.trimmingCharacters(in: .whitespaces) }) { return }
            alert.informativeText = "Check the format and ranges shown beside each field."
        }
    }

    static func parseRule(_ b: String, _ c: String, relative: Bool) -> LightRule? {
        let range = (relative ? -100.0 : 0.0)...100.0
        guard let value = Double(b), range.contains(value), c.isEmpty || Double(c).map(range.contains) == true else { return nil }
        return LightRule(brightness: value / 100, contrast: Double(c).map { $0 / 100 }, relative: relative)
    }

    func editClock(_ old: ClockPoint?) {
        let m = old?.minute ?? 480
        form("Daily brightness", [
            ("Local time (HH:MM)", String(format: "%02d:%02d", m / 60, m % 60)),
            ("Brightness (0–100)", String(Int(((old?.value.brightness ?? 0.5) * 100).rounded()))),
            ("Contrast (optional, 0–100)", old?.value.contrast.map { String(Int(($0 * 100).rounded())) } ?? ""),
            ("Ramp minutes (0, 5, 30)", String(old?.ramp ?? 5)),
            ("Hold (0 = next, 30, 60, 120, 240)", String(old?.hold ?? 0))
        ]) { fields in
            let bits = fields[0].split(separator: ":", omittingEmptySubsequences: false)
            guard bits.count == 2, let h = Int(bits[0]), let m = Int(bits[1]), (0..<24).contains(h), (0..<60).contains(m),
                  let rule = Self.parseRule(fields[1], fields[2], relative: false),
                  let ramp = Int(fields[3]), [0,5,30].contains(ramp),
                  let hold = Int(fields[4]), [0,30,60,120,240].contains(hold) else { return false }
            let minute = h * 60 + m
            var list = settings.clock.filter { $0.minute != old?.minute }
            guard !list.contains(where: { $0.minute == minute }) else { return false }
            list.append(ClockPoint(minute: minute, value: rule, ramp: ramp, hold: hold))
            settings.clock = list.sorted { $0.minute < $1.minute }
            return true
        }
    }

    func editRule(_ id: String, relative: Bool) {
        let current = settings.rules[id]
        let range = relative ? "−100…100" : "0…100"
        let b = current?.relative == relative ? current?.brightness : nil
        let c = current?.relative == relative ? current?.contrast : nil
        form((relative ? "Offset · " : "Fixed · ") + id, [
            ("Brightness (" + range + ")", String(Int(((b ?? (relative ? 0 : 0.5)) * 100).rounded()))),
            ("Contrast (optional, " + range + ")", c.map { String(Int(($0 * 100).rounded())) } ?? "")
        ]) { fields in
            guard let rule = Self.parseRule(fields[0], fields[1], relative: relative) else { return false }
            settings.rules[id] = rule
            return true
        }
    }

    func select(_ mode: LightMode, setLocation: ([Double]) -> Void) {
        if mode == .location && location == nil {
            coordinates(setLocation)
            guard location != nil else { return }
        }
        if mode == .clock && settings.clock.isEmpty { editClock(nil); guard !settings.clock.isEmpty else { return } }
        settings.mode = mode
    }

    func calibrate(_ lux: Double) {
        let key = Int(lux.rounded())
        form("At \(key) lux", [("Brightness (0–100)", String(Int((settings.sensor(lux) * 100).rounded())))]) { fields in
            guard let n = Int(fields[0]), (0...100).contains(n) else { return false }
            settings.points[key] = n
            return true
        }
    }

    fileprivate func coordinates(_ save: ([Double]) -> Void) {
        let old = location ?? []
        form("Location for brightness and warmth", [("Latitude (−90…90)", old.first.map { String($0) } ?? ""), ("Longitude (−180…180)", old.last.map { String($0) } ?? "")]) { fields in
            guard let lat = Double(fields[0]), let lon = Double(fields[1]), abs(lat) <= 90, abs(lon) <= 180 else { return false }
            save([lat,lon])
            return true
        }
    }
}

extension Automation: LightEditor {
    func menu(in parent: NSMenu, warmth: Warmth) {
        let menu = parent.branch("Automation · " + settings.mode.rawValue)
        if let warning { menu.addItem(.sectionHeader(title: warning)) }
        for mode in LightMode.allCases {
            menu.addItem(ActionItem(mode.rawValue, on: settings.mode == mode) { [self] in
                select(mode, setLocation: warmth.setLocation)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Learn My Brightness Adjustments", on: learning) { [self] in learning.toggle() })
        menu.addItem(ActionItem("Reset Learned Brightness") { [self] in resetLearning() })
        let sync = menu.branch("Sync Source")
        for d in screens() {
            sync.addItem(ActionItem(d.name, on: source === d) { [self] in settings.source = d.identity })
        }
        let clock = menu.branch("Daily Schedule")
        for point in settings.clock {
            let title = String(format: "%02d:%02d", point.minute / 60, point.minute % 60) + " · " + percent(point.value.brightness)
            let entry = clock.branch(title)
            entry.addItem(ActionItem("Edit…") { [self] in editClock(point) })
            entry.addItem(ActionItem("Remove") { [self] in settings.clock.removeAll { $0.minute == point.minute } })
        }
        clock.addItem(ActionItem("Add Time…") { [self] in editClock(nil) })
        menu.addItem(ActionItem("Set Coordinates…") { [self] in coordinates(warmth.setLocation) })
        let sensor = menu.branch("Ambient Light")
        if let lux = Ambient.lux(), lux < 1_000_000 {
            sensor.addItem(.sectionHeader(title: String(format: "%.1f lux", lux)))
            sensor.addItem(ActionItem("Set Brightness Here…") { [self] in
                calibrate(lux)
            })
        } else { sensor.addItem(.sectionHeader(title: "Sensor unavailable")) }
        sensor.addItem(ActionItem("Use 20% Contrast in Sensor Mode", on: settings.sensorContrast) { [self] in settings.sensorContrast.toggle() })
        sensor.addItem(ActionItem("Reset Sensor Curve") { [self] in settings.points = LightSettings.defaultPoints })
        sensor.addItem(ActionItem("Dark Appearance Below 30 Lux", on: settings.autoDark) { [self] in settings.autoDark.toggle() })
        let presets = menu.branch("App Presets")
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let ids = Set(apps.compactMap(\.bundleIdentifier)).union(settings.rules.keys)
        for id in ids.sorted() {
            let app = apps.first { $0.bundleIdentifier == id }
            let rule = settings.rules[id]
            let child = presets.branch((app?.localizedName ?? id) + (rule.map { " · " + ($0.relative ? "Δ " : "") + percent($0.brightness) } ?? ""))
            child.addItem(ActionItem("Fixed…", on: rule?.relative == false) { [self] in editRule(id, relative: false) })
            child.addItem(ActionItem("Offset…", on: rule?.relative == true) { [self] in editRule(id, relative: true) })
            if rule != nil { child.addItem(ActionItem("Remove") { [self] in settings.rules[id] = nil }) }
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Auto BlackOut Built-in Display", on: settings.autoBlack) { [self] in settings.autoBlack.toggle() })
        let defaults = UserDefaults.standard
        menu.addItem(ActionItem("Dim Keyboard During BlackOut", on: defaults.bool(forKey: "dimKeyboard")) {
            defaults.set(!defaults.bool(forKey: "dimKeyboard"), forKey: "dimKeyboard")
        })
        menu.addItem(ActionItem("Enhance Sub-zero Contrast", on: defaults.bool(forKey: "subContrast")) { [self] in
            defaults.set(!defaults.bool(forKey: "subContrast"), forKey: "subContrast")
            screens().forEach { $0.applyDim() }
        })
        if screens().contains(where: \.canBoost) {
            menu.addItem(ActionItem("Double Tap Brightness Up for XDR", on: defaults.bool(forKey: "boostKeys")) {
                defaults.set(!defaults.bool(forKey: "boostKeys"), forKey: "boostKeys")
            })
            let cap = menu.branch("XDR Limit")
            for n in [0.25,0.5,0.75,1] {
                cap.addItem(ActionItem(percent(n), on: (defaults.object(forKey: "boostFraction") as? Double ?? 1) == n) { defaults.set(n, forKey: "boostFraction") })
            }
        }
    }
}
