import AppKit

/// What people would see on their screens, checked on displays that exist only in Fakes.swift.
func checkDisplays() {
    let defaults = UserDefaults.standard
    let keys = ["lightSettings.v1", "displayPresets", "warmthOff", "warmthExceptions", "skipFullscreen", "location", "wake", "adaptiveLearning", "learnedCurves"] + SettingsState.Flag.allCases.map(\.rawValue)
    let originals = keys.map { defaults.object(forKey: $0) }
    defer { for (key, old) in zip(keys, originals) { defaults.set(old, forKey: key) } }
    keys.forEach { defaults.removeObject(forKey: $0) }

    func wait(for done: () -> Bool) {
        let limit = Date() + 3
        while !done(), Date() < limit { RunLoop.main.run(until: Date() + 0.01) }
        precondition(done())
    }
    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.02 }
    let lit = Float(Display.lowestLit)
    func brightness() -> UInt8 { Fake.controls[VCP.brightness.rawValue]! }
    func contrast() -> UInt8 { Fake.controls[VCP.contrast.rawValue]! }

    // Quitting never leaves the screen off or dark, however it was dimmed.
    let builtin = Display(id: Fake.builtin, name: "Built-in", ddc: nil)
    builtin.level = -1
    precondition(Fake.backlight == 0)
    builtin.reset()
    precondition(Fake.backlight == lit && builtin.level == 0)
    builtin.level = -0.5
    precondition(Fake.backlight == lit && Fake.table[0].last! < 0.7)
    builtin.reset()
    precondition(Fake.backlight == lit && Fake.table == [Fake.ramp, Fake.ramp, Fake.ramp])
    builtin.level = 0.4
    builtin.toggleBlackOut()
    precondition(Fake.backlight == 0)
    builtin.reset()
    precondition(close(builtin.level, 0.4))

    // Monitors are slower to reach. Quitting waits until they have been given their own settings back.
    let monitor = Fake.monitor(brightness: 70, contrast: 60)
    precondition(!monitor.isLevelKnown)
    wait { monitor.isLevelKnown && monitor.contrast != nil }
    precondition(close(monitor.level, 0.7))
    monitor.toggleBlackOut()
    wait { brightness() == 0 }
    monitor.reset()
    monitor.finishWriting()
    precondition(brightness() == 70)
    monitor.toggleFaceLight()
    monitor.finishWriting()
    precondition(brightness() == 100 && contrast() == 90)
    monitor.reset()
    monitor.finishWriting()
    precondition(brightness() == 70 && contrast() == 60)

    // Automation that starts before a monitor has said how bright it is still gives back the right level.
    let late = Fake.monitor(brightness: 70, contrast: 60), automation = Automation()
    automation.screens = { [late] }
    var light = LightSettings()
    light.clock = [ClockPoint(minute: 0, value: LightRule(brightness: 0.9), ramp: 0, hold: 0)]
    light.mode = .clock
    automation.settings = light
    wait { late.isLevelKnown && late.contrast != nil }
    automation.tick()
    wait { brightness() == 90 }
    automation.stop()
    late.finishWriting()
    precondition(brightness() == 70)

    // Once a timed hold is over the screen is back at the manual level, and the next ramp starts from there.
    func rule(_ brightness: Double) -> LightRule { LightRule(brightness: brightness) }
    let day = [ClockPoint(minute: 480, value: rule(1), ramp: 0, hold: 60), ClockPoint(minute: 1200, value: rule(0.2), ramp: 30, hold: 0)]
    precondition(ClockPoint.target(day, at: 1169, manual: rule(0.4)) == nil)
    precondition(close(ClockPoint.target(day, at: 1170.1, manual: rule(0.4))!.brightness, 0.4))
    precondition(close(ClockPoint.target(day, at: 1185, manual: rule(0.4))!.brightness, 0.3))
    let short = [ClockPoint(minute: 480, value: rule(1), ramp: 0, hold: 60), ClockPoint(minute: 560, value: rule(0.2), ramp: 30, hold: 0)]
    precondition(ClockPoint.target(short, at: 535, manual: rule(0.4))!.brightness > 0.8)   // the hold was not over yet
    precondition(close(ClockPoint.target(short, at: 545, manual: rule(0.4))!.brightness, 0.6))
    let now = Int(Warmth.minutes())
    light.clock = [ClockPoint(minute: (now + 1320) % 1440, value: rule(1), ramp: 0, hold: 60), ClockPoint(minute: (now + 15) % 1440, value: rule(0.2), ramp: 30, hold: 0)]
        .sorted { $0.minute < $1.minute }
    builtin.level = 0.2
    automation.screens = { [builtin] }
    automation.settings = light
    precondition(close(builtin.level, 0.2))
    automation.settings = LightSettings()

    // Something else puts the calibrated table back: dimming and warmth return at the next check. Another app's colours stay.
    let warmth = Warmth()
    warmth.displays = { [builtin] }
    builtin.level = -0.5
    warmth.usePreset(1900)
    wait { warmth.kelvin == 1900 && Fake.table[2].last! < 0.16 }
    let tinted = Fake.table
    Fake.resetTable()
    warmth.update()
    precondition(Fake.table == tinted)
    let foreign = [Fake.ramp, Fake.ramp.map { $0 * 0.9 }, Fake.ramp]
    Fake.table = foreign
    warmth.update()
    precondition(Fake.table == foreign)
    Fake.table = tinted

    // A preset applied during FaceLight goes back to the brightness from before FaceLight.
    builtin.level = 0.6
    automation.screens = { [builtin] }
    let presets = Presets(automation, warmth)
    presets.save("Test")
    builtin.level = 0.2
    builtin.toggleFaceLight()
    precondition(close(builtin.level, 1))
    presets.apply(presets.items[0])
    precondition(close(builtin.level, 0.6))
    presets.apply(nil)
    precondition(close(builtin.level, 0.2))
    builtin.reset()

    // Fairbanks at midsummer: sunset is at 12:47 AM, so midnight is still daytime for someone who sleeps late.
    let sun = Schedule.sun(latitude: 64.84, longitude: -147.72, dayOfYear: 172, utcOffset: -480)
    let north = Schedule(wake: 720, sunrise: sun.rise, sunset: sun.set)
    precondition(sun.set > 1440 && north.phase(1439) == .day && north.phase(0) == .day && north.phase(100) == .evening)
    for schedule in [north, Schedule(), Schedule(wake: 720, sunrise: 0, sunset: 1440)] {
        let mireds = stride(from: 0.0, through: 1440, by: 1).map { 1e6 / schedule.kelvin($0) }
        precondition(zip(mireds, mireds.dropFirst()).allSatisfy { abs($0 - $1) < 20 } && abs(mireds.first! - mireds.last!) < 1)
    }

    // Full screen with and without a camera housing. The numbers are from a MacBook Air.
    let air = CGRect(x: 0, y: 0, width: 1470, height: 956)
    precondition(Warmth.covers(CGRect(x: 0, y: 32, width: 1470, height: 924), air, housing: 32))
    precondition(Warmth.covers(air, air, housing: 32) && Warmth.covers(air, air, housing: 0))
    precondition(!Warmth.covers(CGRect(x: 0, y: 34, width: 1470, height: 922), air, housing: 32))
    precondition(!Warmth.covers(CGRect(x: 0, y: 24, width: 1470, height: 932), air, housing: 0))
    precondition(!Warmth.covers(CGRect(x: 0, y: 32, width: 735, height: 924), air, housing: 32))
    print("Passed quitting, monitor, automation, colour recovery, FaceLight, far north and full-screen checks")
}
