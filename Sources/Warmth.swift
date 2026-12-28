import AppKit
import Combine

struct RGB: Equatable {
    var r, g, b: Float

    /// The colour a glowing body at this temperature has on a Display P3 screen, relative to 6500 K daylight.
    static func kelvin(_ k: Double) -> RGB {
        func linear(_ t: Double) -> (Double, Double, Double) {
            // Krystek's fit of the Planckian locus, good from 1000 K to 15000 K
            let u = (0.860117757 + 1.54118254e-4 * t + 1.28641212e-7 * t * t) / (1 + 8.42420235e-4 * t + 7.08145163e-7 * t * t)
            let v = (0.317398726 + 4.22806245e-5 * t + 4.20481691e-8 * t * t) / (1 - 2.89741816e-5 * t + 1.61456053e-7 * t * t)
            let d = 2 * u - 8 * v + 4, x = 3 * u / d, y = 2 * v / d, X = x / y, Z = (1 - x - y) / y
            return (2.4934969 * X - 0.9313836 - 0.4027108 * Z, -0.8294890 * X + 1.7626641 + 0.0236247 * Z, 0.0358458 * X - 0.0761724 + 0.9568845 * Z)
        }
        let c = linear(k), w = linear(6500), v = [c.0 / w.0, c.1 / w.1, c.2 / w.2], top = v.max()!
        let e = v.map { Float(pow(max(0, $0 / top), 1 / 2.2)) }
        return RGB(r: e[0], g: e[1], b: e[2])
    }
}

/// When it is day, evening or bedtime, and how warm each should be. All times are minutes after local midnight.
struct Schedule: Codable {
    enum Phase: String, Codable, CaseIterable { case day = "Daytime", evening = "Evening", bedtime = "Bedtime" }

    var temperatures: [Phase: Double] = [.day: 6500, .evening: 3400, .bedtime: 1900]
    var wake = 480.0
    var sunrise = 420.0, sunset = 1080.0
    var bedtime: Double { (wake - 540 + 1440).truncatingRemainder(dividingBy: 1440) }

    private static func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

    /// Daylight fades over the hour around sunrise and sunset. Bedtime fades in over an hour and out over the half hour before waking.
    func weights(_ t: Double) -> (sun: Double, late: Double) {
        let since = (t - bedtime + 60 + 2880).truncatingRemainder(dividingBy: 1440)
        let noon = (sunrise + sunset) / 2, near = noon + (t - noon).remainder(dividingBy: 1440)   // far north, the sun can set after midnight
        return (Self.ramp(near, sunrise - 30, sunrise + 30) * (1 - Self.ramp(near, sunset - 30, sunset + 30)), Self.ramp(since, 0, 60) * (1 - Self.ramp(since, 570, 600)))
    }

    func phase(_ t: Double) -> Phase { let w = weights(t); return w.late > 0.5 ? .bedtime : w.sun > 0.5 ? .day : .evening }

    func kelvin(_ t: Double) -> Double {
        let w = weights(t), m = { (p: Phase) in 1e6 / temperatures[p]! }   // blending 1/K looks even to the eye
        let base = m(.evening) + (m(.day) - m(.evening)) * w.sun
        return 1e6 / (base + (m(.bedtime) - base) * w.late)
    }

    /// NOAA's sunrise equation, accurate to a couple of minutes.
    static func sun(latitude: Double, longitude: Double, dayOfYear: Int, utcOffset: Double) -> (rise: Double, set: Double) {
        let g = 2 * Double.pi / 365 * Double(dayOfYear - 1), rad = Double.pi / 180
        let eq = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g) - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        let c = cos(90.833 * rad) / (cos(latitude * rad) * cos(decl)) - tan(latitude * rad) * tan(decl)
        let half = acos(min(1, max(-1, c))) / rad, noon = 720 - 4 * longitude - eq + utcOffset   // clamped: polar day and night
        return (noon - 4 * half, noon + 4 * half)
    }
}

/// Resolves the schedule and temporary overrides before writing a single tint per display.
final class Warmth: ObservableObject {
    static let range = 1200.0...6500.0
    private static let flux = "org.herf.Flux", d = UserDefaults.standard

    var displays: () -> [Display] = { [] }
    enum Effect: String, Codable { case movie = "Movie", darkroom = "Darkroom" }
    @Published private(set) var effect: Effect?
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var preview: Double?
    @Published private(set) var exception: String?
    @Published private(set) var colourError = false
    private(set) var presetKelvin: Double?
    private var beforePreset: (pause: Date?, effect: Effect?, end: Date?)?
    func usePreset(_ value: Double?) {
        if presetKelvin == nil, value != nil { beforePreset = (pausedUntil, effect, movieEnd) }
        clearOverrides()
        presetKelvin = value
        if value == nil, let previous = beforePreset {
            pausedUntil = previous.pause
            effect = previous.effect
            movieEnd = previous.end
            beforePreset = nil
        }
        update()
    }
    private var movieEnd: Date?
    private var previewTimer: Timer?, deadline: Timer?
    private var observing = false
    private var outputMovie = false, outputDarkroom = false
    private var pauseShade = 0.0
    var excluded: [String: String] {
        get { Self.d.dictionary(forKey: "warmthExceptions") as? [String:String] ?? [:] }
        set { Self.d.set(newValue, forKey: "warmthExceptions"); update() }
    }
    var skipFullscreen: Bool {
        get { Self.d.bool(forKey: "skipFullscreen") }
        set { Self.d.set(newValue, forKey: "skipFullscreen"); update() }
    }
    var dimOnPause: Bool {
        get { Self.d.bool(forKey: "dimOnPause") }
        set { Self.d.set(newValue, forKey: "dimOnPause"); update() }
    }
    var suspended: Bool { pausedUntil != nil || exception != nil }
    var running: Bool { enabled || presetKelvin != nil || effect != nil }
    var editable: Bool { presetKelvin == nil && enabled && !suspended && effect == nil && !fluxIsOpen && preview == nil }
    var location: [Double]? { Self.d.array(forKey: "location") as? [Double] }
    var locationChanged: () -> Void = {}
    func setLocation(_ coordinates: [Double]) {
        Self.d.set(coordinates, forKey: "location")
        held = nil
        update()
        locationChanged()
    }
    private var shown = 6500.0, goal = 6500.0, glide: Timer?, tick: Timer?
    private var retryTimer: Timer?
    private var held: (phase: Schedule.Phase, kelvin: Double)?   // what the slider was left at, until the next phase

    var enabled: Bool {
        get { !Self.d.bool(forKey: "warmthOff") }
        set {
            Self.d.set(!newValue, forKey: "warmthOff")
            if !newValue { clearOverrides() }
            update()
        }
    }
    var wake: Double { get { Self.d.object(forKey: "wake") as? Double ?? 480 } set { Self.d.set(newValue, forKey: "wake"); held = nil; update() } }
    /// Two apps cannot share the colour table, so Dusk stands aside for as long as f.lux is open.
    private(set) var fluxIsOpen = false
    private var appList: NSKeyValueObservation?
    static var fluxApp: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: flux).first { !$0.isTerminated } }

    func start() {
        importFlux()
        observing = true
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, skipFullscreen || !excluded.isEmpty else { return }
                update()
            }
        }
        // The launch and quit notifications skip menu bar apps, which f.lux is. The list of running apps does not.
        appList = NSWorkspace.shared.observe(\.runningApplications) { [weak self] workspace, _ in
            let open = workspace.runningApplications.contains { $0.bundleIdentifier == Self.flux && !$0.isTerminated }
            guard let self, open != fluxIsOpen else { return }
            fluxIsOpen = open
            update(gently: false)   // straight to the right colour, with no flash of daylight in between
        }
        fluxIsOpen = Self.fluxApp != nil
        update()
    }

    /// First run only: carries over the temperatures, wake time and location already set in f.lux.
    private func importFlux() {
        guard Self.d.object(forKey: "temp.Bedtime") == nil else { return }
        func old(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, Self.flux as CFString) }
        for (phase, key) in [(Schedule.Phase.day, "dayColorTemp"), (.evening, "nightColorTemp"), (.bedtime, "lateColorTemp")] {
            Self.d.set((old(key) as? NSNumber)?.doubleValue ?? Schedule().temperatures[phase]!, forKey: "temp." + phase.rawValue)
        }
        if let w = (old("wakeTime") as? NSNumber)?.doubleValue { Self.d.set(w, forKey: "wake") }
        if let l = (old("location") as? String)?.split(separator: ",").compactMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), l.count == 2 { Self.d.set(l, forKey: "location") }
    }

    var schedule: Schedule { schedule(on: Date()) }
    private func schedule(on date: Date) -> Schedule {
        var s = Schedule()
        s.wake = wake
        for p in s.temperatures.keys { if let t = Self.d.object(forKey: "temp." + p.rawValue) as? Double { s.temperatures[p] = min(Self.range.upperBound, max(Self.range.lowerBound, t)) } }
        if let l = Self.d.array(forKey: "location") as? [Double], l.count == 2 {
            let day = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
            let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
            (s.sunrise, s.sunset) = Schedule.sun(latitude: l[0], longitude: l[1], dayOfYear: day, utcOffset: Double(TimeZone.current.secondsFromGMT(for: noon)) / 60)
        }
        return s
    }

    static func minutes(_ date: Date = Date()) -> Double { let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date); return Double(c.hour! * 60 + c.minute!) + Double(c.second!) / 60 }
    var phase: Schedule.Phase { schedule.phase(Self.minutes()) }
    var kelvin: Double { goal }

    func set(_ k: Double, for phase: Schedule.Phase? = nil) {
        let p = phase ?? self.phase
        let value = min(Self.range.upperBound, max(Self.range.lowerBound, k))
        Self.d.set(value, forKey: "temp." + p.rawValue)
        held = phase == nil ? (p, value) : nil
        update(gently: false)
    }

    static func nextSunrise(after now: Date, calendar: Calendar = .current, rise: (Date) -> Double) -> Date {
        let today = calendar.startOfDay(for: now)
        for offset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let minute = Int(rise(day).rounded())
            guard (0..<1440).contains(minute) else { continue }
            let local = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
            if let date = local, date > now { return date }
        }
        return now.addingTimeInterval(86400)
    }

    func pause(until date: Date?) {
        clearOverrides()
        pausedUntil = date
        update()
    }

    func pauseUntilSunrise() {
        pause(until: Self.nextSunrise(after: Date()) { self.schedule(on: $0).sunrise })
    }

    private func clearOverrides() {
        previewTimer?.invalidate()
        previewTimer = nil
        preview = nil
        effect = nil
        movieEnd = nil
        pausedUntil = nil
    }

    func toggle(_ mode: Effect) {
        guard !fluxIsOpen else { return }
        let activate = effect != mode
        clearOverrides()
        if activate {
            effect = mode
            if mode == .movie { movieEnd = Date().addingTimeInterval(9000) }
        }
        update()
    }

    func togglePreview() {
        guard preview == nil else { return stopPreview() }
        guard !fluxIsOpen else { return }
        let start = ProcessInfo.processInfo.systemUptime
        preview = 0
        update(gently: false)
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let progress = (ProcessInfo.processInfo.systemUptime - start) / 12
            guard progress < 1 else { return stopPreview() }
            let minute = progress * 1440
            preview = minute
            shown = schedule.kelvin(minute)
            apply()
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
    }

    func stopPreview() {
        guard preview != nil else { return }
        previewTimer?.invalidate()
        previewTimer = nil
        preview = nil
        update()
    }

    static func fullscreen(_ pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid && window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            return NSScreen.screens.contains { covers(rect, CGDisplayBounds($0.displayID), housing: $0.safeAreaInsets.top) }
        }
        return false
    }

    /// On a Mac with a camera housing, macOS starts a full-screen window below it. The menu bar is a little taller than the
    /// housing, so a window that only fills the space under the menu bar starts lower still.
    static func covers(_ window: CGRect, _ display: CGRect, housing: Double) -> Bool {
        window.minX == display.minX && window.width == display.width && window.maxY == display.maxY
            && (0..<housing + 0.5).contains(window.minY - display.minY)
    }

    private func activeException() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isDusk else { return nil }
        if let id = app.bundleIdentifier, let name = excluded[id] { return name }
        return skipFullscreen && effect == nil && Self.fullscreen(app.processIdentifier) ? "Full Screen" : nil
    }

    private func scheduleTimers() {
        guard observing else { return }
        deadline?.invalidate()
        if let end = pausedUntil ?? movieEnd {
            let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.update() }
            RunLoop.main.add(timer, forMode: .common)
            deadline = timer
        }
        let interval: Double = skipFullscreen ? 2 : 60
        if tick?.timeInterval != interval || !running || fluxIsOpen { tick?.invalidate(); tick = nil }
        if running && !fluxIsOpen && tick == nil {
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.update() }
            timer.tolerance = interval / 5
            RunLoop.main.add(timer, forMode: .common)
            tick = timer
        }
    }

    func update(gently: Bool = true) {
        objectWillChange.send()
        if let end = pausedUntil, end <= Date() { pausedUntil = nil }
        if let end = movieEnd, end <= Date() { movieEnd = nil; effect = nil }
        scheduleTimers()
        guard !fluxIsOpen else { return standAside() }
        displays().forEach { $0.recoverColour() }
        let s = schedule, now = Self.minutes()
        if held?.phase != s.phase(now) { held = nil }
        let reason = running && (skipFullscreen || !excluded.isEmpty) ? activeException() : nil
        if exception != reason { exception = reason }
        let active = running && !suspended && preview == nil
        outputMovie = active && effect == .movie
        outputDarkroom = active && effect == .darkroom
        pauseShade = (!running || suspended) && dimOnPause && preview == nil ? 0.35 : 0
        if let preview { goal = s.kelvin(preview) }
        else if !active || outputDarkroom { goal = 6500 }
        else if outputMovie { goal = 4500 }
        else { goal = presetKelvin ?? held?.kelvin ?? s.kelvin(now) }
        if !gently || preview != nil || outputDarkroom || outputMovie {
            stopGlide(); shown = goal; return apply()
        }
        if abs(1e6 / goal - 1e6 / shown) <= 0.05 {
            stopGlide(); shown = goal; return apply()
        }
        guard glide == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { return t.invalidate() }
            let from = 1e6 / shown, to = 1e6 / goal
            if abs(to - from) < 0.5 { shown = goal; stopGlide() } else { shown = 1e6 / (from + (to - from) * 0.12) }
            apply()
        }
        RunLoop.main.add(t, forMode: .common); glide = t
    }

    func reapply() { if observing { update(gently: false) } }

    private func apply(attempt: Int = 0) {
        retryTimer?.invalidate()
        retryTimer = nil
        guard !fluxIsOpen else { return }
        let target: RGB? = shown < 6495 ? .kelvin(shown) : nil
        let ok = Display.setTint(target, on: displays(), movie: outputMovie, darkroom: outputDarkroom, pauseDim: pauseShade)
        let failed = !ok
        if colourError != failed { colourError = failed }
        guard !ok,
              glide == nil, attempt < 2 else { return }
        // A new slider value or a handoff to f.lux supersedes this retry.
        let timer = Timer(timeInterval: attempt == 0 ? 0.25 : 1, repeats: false) { [weak self] _ in
            self?.apply(attempt: attempt + 1)
        }
        retryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func stopGlide() { glide?.invalidate(); glide = nil }
    private func standAside() {
        clearOverrides()
        exception = nil
        deadline?.invalidate()
        retryTimer?.invalidate()
        retryTimer = nil
        stopGlide()
        tick?.invalidate()
        tick = nil
        shown = 6500
        goal = 6500
        displays().forEach { $0.forgetTint() }
    }
}
