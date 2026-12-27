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

    func select(_ mode: LightMode, warmth: Warmth) {
        if mode == .location && UserDefaults.standard.array(forKey: "location") == nil {
            coordinates(warmth)
            guard UserDefaults.standard.array(forKey: "location") != nil else { return }
        }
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

    func menu(in parent: NSMenu, warmth: Warmth) {
        let menu = parent.branch("Automation · " + settings.mode.rawValue)
        if let warning { menu.addItem(.sectionHeader(title: warning)) }
        for mode in LightMode.allCases {
            menu.addItem(ActionItem(mode.rawValue, on: settings.mode == mode) { [self] in
                select(mode, warmth: warmth)
            })
        }
        let sync = menu.branch("Sync Source")
        for d in screens() {
            sync.addItem(ActionItem(d.name, on: source === d) { [self] in settings.source = d.identity })
        }
        menu.addItem(ActionItem("Set Coordinates…") { [self] in coordinates(warmth) })
        let sensor = menu.branch("Ambient Light")
        if let lux = Ambient.lux(), lux < 1_000_000 {
            sensor.addItem(.sectionHeader(title: String(format: "%.1f lux", lux)))
            sensor.addItem(ActionItem("Set Brightness Here…") { [self] in
                calibrate(lux)
            })
        } else { sensor.addItem(.sectionHeader(title: "Sensor unavailable")) }
        sensor.addItem(ActionItem("Use 20% Contrast in Sensor Mode", on: settings.sensorContrast) { [self] in settings.sensorContrast.toggle() })
        sensor.addItem(ActionItem("Reset Sensor Curve") { [self] in settings.points = LightSettings.defaultPoints })
    }

    private func coordinates(_ warmth: Warmth) {
        let d = UserDefaults.standard
        let old = d.array(forKey: "location") as? [Double] ?? []
        form("Location for brightness and warmth", [("Latitude (−90…90)", old.first.map { String($0) } ?? ""), ("Longitude (−180…180)", old.last.map { String($0) } ?? "")]) { fields in
            guard let lat = Double(fields[0]), let lon = Double(fields[1]), abs(lat) <= 90, abs(lon) <= 180 else { return false }
            warmth.setLocation([lat,lon])
            return true
        }
    }
}
