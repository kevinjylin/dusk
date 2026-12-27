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
var prefs = config
prefs.mode = .sensor
let decoded = try JSONDecoder().decode(LightSettings.self, from: JSONEncoder().encode(prefs))
precondition(decoded.mode == .sensor && decoded.points == config.points)
print("Passed sensor and persistence checks")

if CommandLine.arguments.contains("--offscreen") {
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    let menu = NSMenu()
    Automation().menu(in: menu)
    precondition(menu.items.first?.submenu?.items.contains { $0.title == "Sync Source" } == true)
    print("Offscreen menu initialized")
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
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(secondsFromGMT: 0)!
let today = Date(timeIntervalSince1970: 0)
precondition(Warmth.nextSunrise(after: today, calendar: cal) { _ in 420 } == today + 7 * 3600)
precondition(Warmth.nextSunrise(after: today + 8 * 3600, calendar: cal) { $0 == today ? 420 : 419 } == today + 86400 + 419 * 60)
print("Passed composed dimming and sunrise checks")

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
