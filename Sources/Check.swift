import AppKit

/// `Dusk --check`: exercises the real hardware paths for a moment, then puts everything back.
func runChecks() -> Int32 {
    var failed: Int32 = 0
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print(ok ? "ok  " : "FAIL", name, detail)
        if !ok { failed += 1 }
    }
    func settle(_ s: Double = 0.4) { RunLoop.main.run(until: Date() + s) }
    func windows() -> Int {
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }.count
    }

    check("DDC set packet", DDCPacket.set(0x10, 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
    check("DDC get packet", DDCPacket.get(0x10) == [0x82, 0x01, 0x10, 0xFD])
    var reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x32]
    reply.append(reply.reduce(0x50, ^))
    let parsed = DDCPacket.parse(reply, 0x10)
    check("DDC reply", parsed?.current == 50 && parsed?.max == 100)
    reply[9] = 0x33
    check("DDC corrupt reply rejected", DDCPacket.parse(reply, 0x10) == nil)

    // Colour, measured from f.lux on a MacBook Air at 1900 K
    let c = RGB.kelvin(1900)
    check("1900 K matches f.lux", abs(c.g - 0.577) < 0.015 && abs(c.b - 0.228) < 0.015, "\(c.g) \(c.b)")
    check("6500 K is neutral", RGB.kelvin(6500) == RGB(r: 1, g: 1, b: 1))
    // Greenwich, 21 June: 04:43 and 21:21 BST
    let sun = Schedule.sun(latitude: 51.48, longitude: 0, dayOfYear: 172, utcOffset: 60)
    check("sunrise and sunset", abs(sun.rise - 283) < 4 && abs(sun.set - 1281) < 4, "\(Int(sun.rise)) \(Int(sun.set))")
    let s = Schedule(temperatures: [.day: 6500, .evening: 3400, .bedtime: 1900], wake: 480, sunrise: 410, sunset: 1005)
    check("schedule", [(720, 6500), (1140, 3400), (1410, 1900), (120, 1900), (485, 6500)].allSatisfy { abs(s.kelvin($0.0) - $0.1) < 1 } && s.phase(1410) == .bedtime && s.phase(1140) == .evening)
    let day = stride(from: 0.0, through: 1440, by: 1).map { 1e6 / s.kelvin($0) }
    check("no sudden colour jumps", zip(day, day.dropFirst()).allSatisfy { abs($0 - $1) < 20 } && abs(day.first! - day.last!) < 1)

    for d in Display.discover(reusing: []) {
        print("--", d.name, d.backlight, "level", percent(d.level))
        if Warmth.fluxApp != nil { d.forgetTint() }
        let start = d.level
        guard case .native = d.backlight else { continue }
        d.level = 0.1; settle()
        check("backlight set", abs(d.level - 0.1) < 0.02, percent(d.level))
        func raw() -> Float { var v: Float = -1; _ = DisplayServicesGetBrightness(d.id, &v); return v }
        d.level = 0; settle(); check("backlight still lit at 0%", raw() > 0.05, "\(raw())")
        d.level = -15.0 / 16; settle(); check("backlight still lit one step above black", raw() > 0.05, "\(raw())")
        d.level = -1; check("backlight off at the bottom, at once", raw() == 0); settle()
        d.step(1); check("one step up is lit at once, still sub-zero", raw() > 0.05 && abs(d.dim - 15.0 / 16) < 0.001, percent(d.level)); settle()
        d.level = -0.25; d.toggleBlackOut(); settle(); d.step(1); settle(); check("a key press leaves BlackOut lit", raw() > 0.05 && !d.isBlackedOut, percent(d.level))
        d.level = -1; settle(); d.wake(); settle(1.8); check("waking never leaves it off", d.level == Display.darkestLit && raw() > 0.05)
        d.level = 0; d.step(-1); settle()
        check("steps below zero", abs(d.dim - 1.0 / 16) < 0.001, percent(d.level))
        d.step(1); settle(); check("steps back to zero, still lit", d.dim == 0 && d.level < 0.001 && raw() > 0.05, percent(d.level))

        // What auto-brightness does after the lid opens: raises the backlight without asking.
        Display.backlightChanged = { if $0 == d.id { d.holdBacklight() } }
        func outside(_ v: Float) { _ = DisplayServicesSetBrightness(d.id, v); settle() }
        d.level = -0.25; settle(); outside(0.2); check("sub-zero survives auto-brightness", abs(raw() - 0.0625) < 0.005 && d.level == -0.25, "\(raw())")
        d.level = -1; settle(); outside(0.2); check("off survives auto-brightness", raw() == 0, "\(raw())")
        d.level = -0.25; settle(); d.toggleBlackOut(); outside(0.2); check("BlackOut survives auto-brightness", raw() == 0 && d.isBlackedOut, "\(raw())"); d.toggleBlackOut()
        Display.backlightChanged = { _ in }
        d.level = -0.25; settle(); outside(0.2); d.step(1); settle(); check("a key press also corrects it", abs(raw() - 0.0625) < 0.005 && abs(d.dim - 3.0 / 16) < 0.001, "\(raw())")
        d.level = 0; settle(); outside(0.2); check("above zero, macOS is left alone", abs(raw() - 0.2) < 0.005, "\(raw())")

        if Warmth.fluxApp == nil {
            let before = Display.gamma(d.id)?.b.last ?? 0
            Display.setTint(.kelvin(1900), on: [d]); settle(0.1)
            let during = Display.gamma(d.id)?.b.last ?? 0
            Display.setTint(nil, on: [d]); settle(0.1)
            check("warmth reaches the screen and is removed", during < 0.3 && abs((Display.gamma(d.id)?.b.last ?? 0) - 1) < 0.02, "\(before) > \(during)")
        } else { print("skip warmth on screen: f.lux owns the colour table") }

        let none = windows()
        let red = Display.gamma(d.id)?.r.last ?? 0
        d.level = -0.5; settle(5)
        if d.usingGammaDim {
            let expected = red * Float(1 - 0.5 * Display.deepestDim)
            check("table dim holds for 5s", abs((Display.gamma(d.id)?.r.last ?? 0) - expected) < 0.01 && d.level == -0.5)
        } else {
            check("fallback overlay holds for 5s", windows() >= none + 1 && d.level == -0.5)
        }
        d.level = 0.1; settle(0.2)
        check("dimming removed", windows() == none && !d.usingGammaDim && abs((Display.gamma(d.id)?.r.last ?? 0) - red) < 0.01)

        d.toggleBlackOut(); settle(0.5); check("BlackOut on, backlight off", raw() == 0 && d.isBlackedOut && windows() == none + 1)
        d.toggleBlackOut(); settle(0.5); check("BlackOut restores", windows() == none && abs(d.level - 0.1) < 0.02, percent(d.level))
        if CommandLine.arguments.contains("--bright") {   // FaceLight means full brightness, so it is only tested on request
        d.toggleFaceLight(); settle(0.5); check("FaceLight on", d.level > 0.98 && windows() == none + 1)
        d.toggleFaceLight(); settle(0.5); check("FaceLight restores", windows() == none && abs(d.level - 0.1) < 0.02, percent(d.level))
        }
        d.level = start; settle(0.5); check("original brightness back", abs(d.level - start) < 0.02, percent(d.level))
    }

    let night = Tint.nightShift
    Tint.nightShift = !night; settle(); check("Night Shift toggles", Tint.nightShift != night)
    Tint.nightShift = night; settle(); check("Night Shift restored", Tint.nightShift == night, "\(night)")
    if Tint.trueToneSupported {
        let tone = Tint.trueTone
        Tint.trueTone = !tone; settle(); check("True Tone toggles", Tint.trueTone != tone)
        Tint.trueTone = tone; settle(); check("True Tone restored", Tint.trueTone == tone, "\(tone)")
    }
    print(failed == 0 ? "all passed" : "\(failed) failed")
    return failed
}
