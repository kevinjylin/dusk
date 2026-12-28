import AppKit

enum Ambient {
    private static let bezel = dlopen("/System/Library/PrivateFrameworks/BezelServices.framework/BezelServices", RTLD_LAZY)
    static func lux() -> Double? {
        guard let bezel, let symbol = dlsym(bezel, "ALCALSCopyALSServiceClient") else { return nil }
        let copy = unsafeBitCast(symbol, to: (@convention(c) () -> Unmanaged<CFTypeRef>?).self)
        guard let client = copy()?.takeRetainedValue(),
              let event = IOHIDServiceClientCopyEvent(client, 12, 0, 0) else { return nil }
        let value = IOHIDEventGetFloatValue(event, 12 << 16)
        return value.isFinite && value >= 0 ? value : nil
    }
}

struct LightRule: Codable, Equatable {
    var brightness: Double
    var contrast: Double?
    var relative = false
    func resolve(_ base: Double, _ c: Double?) -> (Double, Double?) {
        let b = brightness + (relative ? base : 0)
        let adjusted = contrast.flatMap { value in c.map { min(1, max(0, value + (relative ? $0 : 0))) } }
        return (max(Display.darkestLit, min(1, b)), adjusted)
    }
}

struct ClockPoint: Codable {
    var minute: Int
    var value: LightRule
    var ramp: Int
    var hold: Int
    // Entries are sorted and unique. A ramp ends at the entry, including across midnight. It starts from what is on screen:
    // the entry before, or `manual` once that one's hold is over.
    static func target(_ points: [Self], at minute: Double, manual: LightRule? = nil) -> LightRule? {
        guard let last = points.last else { return nil }
        let previous = points.last { Double($0.minute) <= minute } ?? last
        let next = points.first { Double($0.minute) > minute } ?? points[0]
        let elapsed = (minute - Double(previous.minute) + 1440).truncatingRemainder(dividingBy: 1440)
        let remaining = 1440 - (minute - Double(next.minute) + 1440).truncatingRemainder(dividingBy: 1440)
        let duration = min(Double(next.ramp), elapsed + remaining)
        if remaining < duration {
            let t = 1 - remaining / duration, before = elapsed + remaining - duration
            let start = previous.hold == 0 || before <= Double(previous.hold) ? previous.value : manual ?? previous.value
            func blend(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
            let c = start.contrast.flatMap { a in next.value.contrast.map { blend(a, $0) } }
            return LightRule(brightness: blend(start.brightness, next.value.brightness), contrast: c)
        }
        return previous.hold == 0 || elapsed < Double(previous.hold) ? previous.value : nil
    }
}

enum LightMode: String, Codable, CaseIterable { case manual = "Manual", sync = "Sync", sensor = "Sensor", location = "Location", clock = "Clock" }

struct LightSettings: Codable {
    var mode = LightMode.manual
    var source: String?
    var clock: [ClockPoint] = []
    var rules: [String: LightRule] = [:]
    var autoBlack = false
    var autoDark = false
    var sensorContrast = false
    /// Lux to brightness percent. Round numbers, steeper in dim light because the eye responds to ratios.
    static let defaultPoints = [0:20,10:30,50:40,100:50,250:60,500:80,1000:100]
    var points = Self.defaultPoints
    func sensor(_ lux: Double) -> Double {
        let keys = points.keys.sorted()
        guard let first = keys.first, let last = keys.last else { return 0.5 }
        let a = keys.last { Double($0) <= lux } ?? first
        let b = keys.first { Double($0) >= lux } ?? last
        let t = a == b ? 0 : (lux - Double(a)) / Double(b - a)
        return (Double(points[a]!) + t * Double(points[b]! - points[a]!)) / 100
    }

    /// The highest the sun gets all year at this latitude, in degrees. Inside the tropics it passes straight overhead.
    static func highestSun(_ latitude: Double) -> Double { min(90, 90 - abs(latitude) + 23.44) }

    static func solar(_ latitude: Double, _ longitude: Double, day: Int, minute: Double, offset: Double) -> LightRule {
        let rad = Double.pi / 180
        let sun = Schedule.sun(latitude: latitude, longitude: longitude, dayOfYear: day, utcOffset: offset)
        let hour = (minute - (sun.rise + sun.set) / 2) * rad / 4
        let decl = 23.44 * rad * sin(2 * .pi * (Double(day) - 81) / 365)
        let sine = sin(latitude * rad) * sin(decl) + cos(latitude * rad) * cos(decl) * cos(hour)
        let elevation = asin(min(1, max(-1, sine))) / rad
        let fraction = max(0, elevation + 18)   // 18 degrees below the horizon is full night
        return LightRule(brightness: min(1, -0.2 + 1.2 * fraction / (highestSun(latitude) + 18)), contrast: min(1, fraction / 38))
    }
}

extension Display {
    var identity: String { CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? String(id) }
}

final class Automation: ObservableObject {
    private static let key = "lightSettings.v1"
    @Published var settings = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(LightSettings.self, from: $0) } ?? LightSettings() {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.key)
            if oldValue.autoBlack != settings.autoBlack { topology(force: true) }
            refresh()
        }
    }
    var location: [Double]? { UserDefaults.standard.array(forKey: "location") as? [Double] }
    var screens: () -> [Display] = { [] }
    private var timer: Timer?
    private var samples: [Double] = []
    private var saved: [ObjectIdentifier: (Double, Double?)] = [:]
    private weak var automaticBlack: Display?
    private var connected = Set<CGDirectDisplayID>()
    private var lastApp: String?
    private var manualUntil: [CGDirectDisplayID: TimeInterval] = [:]

    var learning: Bool {
        get { UserDefaults.standard.bool(forKey: "adaptiveLearning") }
        set { UserDefaults.standard.set(newValue, forKey: "adaptiveLearning"); tick() }
    }
    private var curves = UserDefaults.standard.data(forKey: "learnedCurves").flatMap {
        try? JSONDecoder().decode([String: LearningCurve].self, from: $0)
    } ?? [:]
    private var pendingSave: Timer?
    private var presetActive = false
    private func curveID(_ d: Display) -> String { settings.mode.rawValue + "." + d.identity }
    func resetLearning() {
        curves.removeAll()
        saveLearning()
        tick()
    }
    private func saveLearning() {
        pendingSave?.invalidate()
        pendingSave = nil
        UserDefaults.standard.set(try? JSONEncoder().encode(curves), forKey: "learnedCurves")
    }

    func beginPreset() { presetActive = true; manualUntil.removeAll() }
    func endPreset() { presetActive = false; refresh() }

    func manualStep(_ display: Display) {
        guard !presetActive else { return }
        if learning, display.level > -1, !display.isFaceLit, !display.boosting,
           (front?.bundleIdentifier ?? lastApp).flatMap({ settings.rules[$0] }) == nil {
            var input: Double?
            switch settings.mode {
            case .sync:
                if let ref = source, ref !== display, !ref.isBlackedOut, !ref.isFaceLit { input = max(Display.darkestLit, ref.level) }
            case .sensor, .location: input = target()?.brightness
            default: break
            }
            if let input {
                curves[curveID(display), default: LearningCurve()].learn(input: input, output: display.level)
                pendingSave?.invalidate()
                pendingSave = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in self?.saveLearning() }
            }
        }
        if settings.mode == .sync { manualUntil[display.id] = ProcessInfo.processInfo.systemUptime + 1 }
    }

    func sourceChanged(_ id: CGDirectDisplayID) {
        guard settings.mode == .sync, source?.id == id, !settings.autoDark else { return }
        tick()
    }
    private var darkBefore: Bool?
    private var lastDark: Bool?
    private(set) var warning: String?
    var front: NSRunningApplication? {
        let app = NSWorkspace.shared.frontmostApplication
        return app?.isDusk == true ? nil : app
    }
    var source: Display? {
        let list = screens()
        return list.first { $0.identity == settings.source } ?? list.first { CGDisplayIsBuiltin($0.id) != 0 } ?? list.first
    }

    func refresh() {
        timer?.invalidate()
        timer = nil
        samples.removeAll()
        if !settings.autoDark { restoreAppearance() }
        topology(force: automaticBlack == nil && connected.isEmpty)
        tick()
        if settings.mode != .manual || !settings.rules.isEmpty || settings.autoDark || !saved.isEmpty {
            let seconds: Double = settings.mode == .clock && settings.rules.isEmpty && !settings.autoDark ? 5 : 1
            timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in self?.tick() }
        }
    }

    func topology(force: Bool = false) {
        let list = screens(), ids = Set(list.map(\.id))
        saved = saved.filter { key, _ in list.contains { ObjectIdentifier($0) == key } }
        let external = list.contains { CGDisplayIsBuiltin($0.id) == 0 && CGDisplayIsInMirrorSet($0.id) == 0 && !$0.isBlackedOut && $0.dim < 1 }
        if !settings.autoBlack || !external {
            automaticBlack?.endBlackOut()
            automaticBlack = nil
        } else if force || ids != connected, let built = list.first(where: { CGDisplayIsBuiltin($0.id) != 0 }), !built.isBlackedOut, !built.isFaceLit {
            built.toggleBlackOut()
            automaticBlack = built
        }
        connected = ids
    }

    private func target(_ manual: LightRule? = nil) -> LightRule? {
        switch settings.mode {
        case .manual, .sync: return nil
        case .clock: return ClockPoint.target(settings.clock, at: Warmth.minutes(), manual: manual)
        case .sensor:
            guard !samples.isEmpty else { return nil }
            return LightRule(brightness: settings.sensor(samples.reduce(0,+) / Double(samples.count)), contrast: settings.sensorContrast ? 0.2 : nil)
        case .location:
            guard let l = location, l.count == 2 else { return nil }
            return LightSettings.solar(l[0], l[1], day: Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1, minute: Warmth.minutes(), offset: Double(TimeZone.current.secondsFromGMT()) / 60)
        }
    }

    func tick() {
        if settings.mode == .manual && settings.rules.isEmpty && !settings.autoDark && saved.isEmpty {
            timer?.invalidate(); timer = nil
        }
        warning = nil
        if settings.mode == .sensor || settings.autoDark {
            if let lux = Ambient.lux() {
                samples.append(lux)
                if samples.count > 15 { samples.removeFirst() }
                if settings.autoDark { updateAppearance(samples.reduce(0,+) / Double(samples.count)) }
            } else { samples.removeAll(); warning = "Ambient sensor unavailable" }
        }
        if let id = front?.bundleIdentifier { lastApp = id }
        let rule = lastApp.flatMap { settings.rules[$0] }
        if settings.mode == .sensor && samples.isEmpty { return }
        guard !presetActive else { return }
        let reference = settings.mode == .sync ? source : nil
        for d in screens() where d.isLevelKnown && !d.isBlackedOut && !d.isFaceLit && d.dim < 1 && !d.boosting {
            if reference != nil, let deadline = manualUntil[d.id], deadline > ProcessInfo.processInfo.systemUptime { continue }
            let key = ObjectIdentifier(d)
            var old = saved[key] ?? (d.level, d.contrast)
            if old.1 == nil { old.1 = d.contrast }
            var base = target(LightRule(brightness: old.0, contrast: old.1))
            if let ref = reference, ref !== d, !ref.isBlackedOut, !ref.isFaceLit {
                // A preset may already have changed the source. Apply its offset only once.
                let origin = saved[ObjectIdentifier(ref)] ?? (ref.level, ref.contrast)
                base = LightRule(brightness: max(Display.darkestLit, origin.0), contrast: origin.1)
            }
            if learning, var mapped = base, let curve = curves[curveID(d)] {
                mapped.brightness = curve.predict(mapped.brightness)
                base = mapped
            }
            guard base != nil || rule != nil else {
                if saved.removeValue(forKey: key) != nil { apply(old, to: d) }
                continue
            }
            saved[key] = old
            let underlying = base?.resolve(old.0, old.1) ?? old
            var result = rule?.resolve(underlying.0, underlying.1) ?? underlying
            result.1 = result.1 ?? underlying.1 ?? old.1
            apply(result, to: d)
        }
    }

    private func apply(_ value: (Double, Double?), to d: Display) {
        let level = min(d.maxLevel, value.0)
        if abs(d.level - level) > 0.004 { d.glide(to: level) }
        if let c = value.1, let current = d.contrast, abs(current - c) > 0.004 { d.setContrast(c) }
    }

    private func appearance(_ set: Bool? = nil) -> Bool? {
        let command = set.map { "set dark mode to " + ($0 ? "true" : "false") } ?? "get dark mode"
        var error: NSDictionary?
        let result = NSAppleScript(source: "tell application \"System Events\" to tell appearance preferences to \(command)")?.executeAndReturnError(&error)
        return error == nil ? result?.booleanValue : nil
    }
    private func updateAppearance(_ lux: Double) {
        let dark = lux < 30
        guard lastDark != dark else { return }
        if darkBefore == nil { darkBefore = appearance() }
        guard darkBefore != nil, appearance(dark) != nil else { warning = "Allow System Events in Automation"; return }
        lastDark = dark
    }
    private func restoreAppearance() {
        if let old = darkBefore, appearance() == lastDark { _ = appearance(old) }
        darkBefore = nil; lastDark = nil
    }
    func stop() {
        if pendingSave != nil { saveLearning() }
        timer?.invalidate()
        restoreAppearance()
        for d in screens() {
            if let old = saved[ObjectIdentifier(d)] {
                d.stopBoost(); d.endFaceLight(); d.endBlackOut(); d.level = old.0
                if let c = old.1 { d.setContrast(c) }
            }
        }
    }
}
