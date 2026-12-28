import AppKit

// Exercise colour state without changing any connected display.
let baseline: Display.ColourTable.Channels = ([0, 0.8], [0, 0.6], [0, 0.4])
let warm = RGB(r: 1, g: 0.5, b: 0.25)
var first = Display.ColourTable(baseline: baseline)
var second = Display.ColourTable(baseline: baseline)
var attempts = 0
func write(_ table: Display.ColourTable.Channels) -> CGError {
    attempts += 1
    if attempts <= 2 {
        precondition(table.r == baseline.r && table.g == [0, 0.3] && table.b == [0, 0.1])
    } else {
        precondition(table.r == baseline.r && table.g == baseline.g && table.b == baseline.b)
    }
    return attempts.isMultiple(of: 2) ? .success : .failure
}
precondition(!first.apply(warm, write: write))
precondition(first.tint == nil && first.baseline != nil)
precondition(second.apply(warm) { _ in .success })
precondition(first.apply(warm, write: write))
precondition(first.tint == warm && attempts == 2)
precondition(second.apply(warm) { _ in fatalError("Redundant second display write") })
precondition(!first.apply(nil, write: write))
precondition(first.tint == warm && first.baseline != nil)
precondition(first.apply(nil, write: write))
precondition(first.tint == nil && first.baseline == nil && attempts == 4)
precondition(first.apply(nil) { _ in fatalError("Redundant restore") })
precondition(second.tint == warm && second.baseline != nil)
print("Passed tint failure, restore failure, calibration and display isolation checks")
if CommandLine.arguments.contains("--sensor") { print("Ambient lux:", Ambient.lux() as Any) }

let config = LightSettings()
for (lux, value) in config.points { precondition(config.sensor(Double(lux)) == Double(value) / 100) }
precondition(config.sensor(9999) == 1 && config.sensor(5) == 0.25)
let curve = config.points.sorted { $0.key < $1.key }.map(\.value)
precondition(curve == curve.sorted() && curve.allSatisfy { (0...100).contains($0) })
/// Clock noon is up to a quarter of an hour away from the sun's highest point.
func atSolarNoon(_ latitude: Double, day: Int) -> LightRule {
    let sun = Schedule.sun(latitude: latitude, longitude: 0, dayOfYear: day, utcOffset: 0)
    return LightSettings.solar(latitude, 0, day: day, minute: (sun.rise + sun.set) / 2, offset: 0)
}
let noon = atSolarNoon(0, day: 81)
let midnight = LightSettings.solar(0, 0, day: 81, minute: 0, offset: 0)
precondition(noon.brightness > 0.999 && noon.brightness <= 1 && midnight.brightness == -0.2)
// Every latitude reaches full brightness at its own midsummer noon, and never more.
for (latitude, day) in [(0.0, 81), (23.44, 172), (45, 172), (60, 172), (90, 172), (-45, 355), (-60, 355)] {
    let summer = atSolarNoon(latitude, day: day)
    precondition(summer.brightness > 0.999 && summer.brightness <= 1)
}
precondition(atSolarNoon(45, day: 355).brightness < 0.6)
let points = [
    ClockPoint(minute: 10, value: LightRule(brightness: 1, contrast: 0.8), ramp: 30, hold: 60),
    ClockPoint(minute: 1200, value: LightRule(brightness: 0.2, contrast: 0.4), ramp: 0, hold: 0)
]
precondition(ClockPoint.target([], at: 0) == nil)
let crossing = ClockPoint.target(points, at: 1435)!
precondition(abs(crossing.brightness - 0.6) < 1e-8 && abs(crossing.contrast! - 0.6) < 1e-8)
precondition(ClockPoint.target(points, at: 10) == points[0].value)
precondition(ClockPoint.target(points, at: 70) == nil)
precondition(ClockPoint.target(points, at: 1200) == points[1].value)
precondition(Automation.parseRule("-1", "", relative: false) == nil)
precondition(Automation.parseRule("nan", "", relative: true) == nil)
precondition(Automation.parseRule("0", "101", relative: true) == nil)
let offset = Automation.parseRule("-100", "50", relative: true)!
precondition(offset.resolve(0, 0.8) == (Display.darkestLit, 1))
precondition(offset.resolve(0.8, nil).1 == nil)
var prefs = config
prefs.clock = points; prefs.rules["test"] = offset; prefs.mode = .clock
let decoded = try JSONDecoder().decode(LightSettings.self, from: JSONEncoder().encode(prefs))
precondition(decoded.clock.count == 2 && decoded.rules == prefs.rules && decoded.points == config.points)
var sequence = CommandSequence()
for i in 0..<7 { precondition(!sequence.press(at: Double(i) * 0.1)) }
precondition(!sequence.press(at: 2))
for i in 1...7 { precondition(sequence.press(at: 2 + Double(i) * 0.1) == (i == 7)) }
print("Passed sensor, solar, schedule, preset, persistence and recovery checks")

if CommandLine.arguments.contains("--offscreen") {
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    let menu = NSMenu()
    Automation().menu(in: menu, warmth: Warmth())
    precondition(menu.items.first?.submenu?.items.contains { $0.title == "Daily Schedule" } == true)
    for edr in [false, true] {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 32, height: 32), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let layer = ScreenEffect(window, edr: edr)
        precondition(layer != nil && !window.isVisible)
        layer?.update(gain: 1.1, contrast: 1.5)
        layer?.close()
    }
    print("Offscreen menu and display layers initialized")
}

var combined = Display.ColourTable(baseline: baseline)
precondition(combined.apply(warm, gain: 0.5) {
    precondition($0.r.last == 0.4 && $0.g.last == 0.15 && $0.b.last == 0.05)
    return .success
})
precondition(!combined.apply(nil, gain: 0.5) { _ in .failure })
precondition(combined.tint == warm && combined.gain == 0.5)
precondition(combined.apply(nil, gain: 0.5) {
    precondition($0.g.last == 0.3)
    return .success
})
precondition(combined.baseline != nil)
precondition(combined.apply(nil) {
    precondition($0.g == baseline.g)
    return .success
})
let ramp = (0...256).map { Float($0) / 256 }
let movie = Display.ColourTable.channel(ramp, scale: RGB.kelvin(4500).b, gain: 1, movie: true)
precondition(movie == movie.sorted() && movie[0] == 0 && movie[32] > 0.12 && movie.last! < 0.95)
let matrix = ScreenEffect.darkroomMatrix
precondition(abs(matrix.prefix(5).reduce(0,+)) < 0.0001 && matrix[4] == 1 && matrix[5..<15].allSatisfy { $0 == 0 })
var learned = LearningCurve()
precondition(learned.predict(0.4) == 0.4)
learned.learn(input: 0.4, output: 0.25)
learned.learn(input: 0.4, output: 0.3)
learned.learn(input: 0.6, output: 0.5)
learned.learn(input: 0.8, output: -1)
precondition(learned.points.count == 2 && learned.predict(0.4) == 0.3 && learned.predict(0.9) == 0.9)
precondition(abs(learned.predict(0.5) - 0.4) < 1e-8)
let savedCurve = try JSONDecoder().decode(LearningCurve.self, from: JSONEncoder().encode(learned))
precondition(savedCurve.points.count == 2 && savedCurve.predict(0.4) == 0.3)
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(secondsFromGMT: 0)!
let today = Date(timeIntervalSince1970: 0)
precondition(Warmth.nextSunrise(after: today, calendar: cal) { _ in 420 } == today + 7 * 3600)
precondition(Warmth.nextSunrise(after: today + 8 * 3600, calendar: cal) { $0 == today ? 420 : 419 } == today + 86400 + 419 * 60)
let fixture = #"{"id":"test","name":"Night","screens":{"a":{"brightness":-0.5},"b":{"brightness":0.4,"contrast":0.6,"volume":0.3}},"kelvin":2800}"#
let preset = try JSONDecoder().decode(DisplayPreset.self, from: Data(fixture.utf8))
let copy = try JSONDecoder().decode(DisplayPreset.self, from: JSONEncoder().encode(preset))
precondition(copy.kelvin == 2800 && copy.screens["a"]?.brightness == -0.5 && copy.screens["a"]?.volume == nil && copy.screens["b"]?.volume == 0.3)
print("Passed composed dimming, Movie, Darkroom, adaptive learning, preset and sunrise checks")
NSApplication.shared.setActivationPolicy(.prohibited)
checkDisplays()

if CommandLine.arguments.contains("--offscreen") {
    let warmth = Warmth()
    let defaults = UserDefaults.standard
    let keys = ["shortcuts.v1", "warmthOff", "temp.Daytime", "temp.Evening", "temp.Bedtime", "skipFullscreen", "warmthExceptions",
                "wake", "location", "lightSettings.v1", "adaptiveLearning", "displayPresets", "boostFraction", "settingsPage"] + SettingsState.Flag.allCases.map(\.rawValue)
    let originals = keys.map { defaults.object(forKey: $0) }
    defer { for (key, old) in zip(keys, originals) { defaults.set(old, forKey: key) } }
    keys.forEach { defaults.removeObject(forKey: $0) }
    warmth.set(6000, for: .day)
    warmth.set(3300, for: .evening)
    warmth.set(1600, for: .bedtime)
    precondition(warmth.schedule.temperatures == [.day:6000, .evening:3300, .bedtime:1600])
    warmth.usePreset(3900)
    warmth.togglePreview()
    RunLoop.main.run(until: Date() + 0.12)
    precondition((warmth.preview ?? 0) > 0)
    warmth.stopPreview()
    precondition(warmth.preview == nil && warmth.kelvin == 3900)
    warmth.toggle(.movie)
    precondition(warmth.effect == .movie && warmth.kelvin == 4500)
    warmth.toggle(.darkroom)
    precondition(warmth.effect == .darkroom && warmth.kelvin == 6500)
    warmth.pause(until: Date() + 60)
    precondition(warmth.effect == nil && warmth.suspended && warmth.kelvin == 6500)
    warmth.pause(until: Date() - 1)
    precondition(!warmth.suspended && warmth.kelvin == 3900)
    warmth.usePreset(nil)
    precondition(warmth.editable)
    warmth.enabled = false
    warmth.toggle(.movie)
    precondition(warmth.running && !warmth.enabled)
    warmth.toggle(.movie)
    precondition(!warmth.running)
    warmth.enabled = true
    warmth.pause(until: Date() + 1800)
    let paused = warmth.pausedUntil
    warmth.usePreset(2700)
    warmth.usePreset(4300)
    precondition(warmth.kelvin == 4300)
    warmth.usePreset(nil)
    precondition(warmth.pausedUntil == paused && warmth.kelvin == 6500)
    warmth.pause(until: nil)
    if CommandLine.arguments.contains("--preview") {
        warmth.usePreset(3450)
        warmth.togglePreview()
        RunLoop.main.run(until: Date() + 12.8)
        precondition(warmth.preview == nil && warmth.kelvin == 3450)
        warmth.usePreset(nil)
        print("Passed full 12-second preview and automatic return")
    }
    if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier {
        warmth.excluded = [id: "Fixture"]
        precondition(warmth.exception == "Fixture" && warmth.kelvin == 6500)
        warmth.excluded = [:]
        precondition(warmth.exception == nil)
    }
    checkPanels(warmth)
    checkLink()
    print("Passed phase editing, preview, pause, effects, exceptions and panel checks")
}

// Optional live test. Touch only a neutral main display and restore its exact table
// before evaluating assertions. No brightness, Night Shift or True Tone changes.
if CommandLine.arguments.contains("--gamma") {
    let id = CGMainDisplayID()
    guard Warmth.fluxApp == nil, let base = Display.gamma(id),
          base.r.last == 1, base.g.last == 1, base.b.last == 1 else {
        print("Skipped live gamma test because display is tinted or unavailable")
        exit(0)
    }
    var table = Display.ColourTable(baseline: base)
    func install(_ channels: Display.ColourTable.Channels) -> CGError {
        CGSetDisplayTransferByTable(id, UInt32(channels.r.count), channels.r, channels.g, channels.b)
    }
    let wrote = table.apply(RGB(r: 1, g: 0.997, b: 0.995), gain: 0.99, write: install)
    let during = Display.gamma(id)
    let restored = table.apply(nil, write: install)
    if !restored { _ = install(base) }
    let after = Display.gamma(id)
    print("Live gamma readback", during?.r.last as Any, during?.b.last as Any, "restored", after?.r.last as Any, after?.b.last as Any)
    precondition(wrote && restored && abs((during?.r.last ?? 0) - 0.99) < 0.002 && abs((during?.b.last ?? 0) - 0.98505) < 0.002)
    precondition(after?.r == base.r && after?.g == base.g && after?.b == base.b)
}
