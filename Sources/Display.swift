import AppKit

/// One screen. `level` runs from -1 (screen off) through 0 (backlight at minimum) to 1.
final class Display {
    enum Backlight { case native, ddc(DDC), none }

    static let deepestDim = 0.65   // the picture stays readable all the way down; the last step switches the light off instead
    /// One step above off. Coming back from off always lands here, never at normal brightness.
    static let darkestLit = -1 + 1 / notchesBelow
    /// A MacBook's backlight switches off entirely at 0. This is the lowest setting that is still lit, and is what `level` 0 means.
    static let lowestLit = 1.0 / 16

    let id: CGDirectDisplayID
    let name: String
    let backlight: Backlight
    private(set) var contrast: Double?
    private(set) var volume: Double?
    private(set) var dim = 0.0 { didSet { if (dim > 0) != (oldValue > 0) { Self.dimmingChanged() } } }
    static var dimmingChanged: () -> Void = {}
    /// Called on the main thread whenever a built-in backlight changes, whoever changed it.
    static var backlightChanged: (CGDirectDisplayID) -> Void = { _ in }
    static var blackOutChanged: () -> Void = {}
    private(set) var isBlackedOut = false { didSet { Self.blackOutChanged() } }

    private var ddcBrightness = 0.5
    /// A monitor takes a moment to say how bright it is. Until then `level` is a guess, and nothing to go back to later.
    private(set) var isLevelKnown = true
    private var restoreLevel: Double?
    private var colour = ColourTable()
    private var dimRetry: Timer?
    private var warmth: RGB?
    private var movie = false, yieldingColour = false
    private var pauseDim = 0.0
    private var darkroom: ScreenEffect?
    private(set) var usingGammaDim = false
    private var shade: NSWindow?, black: NSWindow?, face: NSWindow?
    private var keyboard: KeyboardLight?
    private static var boosts = 0
    private static var restoreNightShift = false
    private var boost: ScreenEffect?, contrastLayer: ScreenEffect?
    private var boostTimer: Timer?
    private var beforeBoost = 0.0
    private var lastUp = -10.0
    private(set) var boostStatus: String?
    var boosting: Bool { boost != nil }
    var canBoost: Bool { (screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1 }
    private var beforeFace: (level: Double, contrast: Double?)?
    /// The settings FaceLight and XDR Boost go back to when they end.
    var withoutEffects: (level: Double, contrast: Double?) { beforeFace ?? (boosting ? beforeBoost : level, contrast) }

    init(id: CGDirectDisplayID, name: String, ddc: DDC?) {
        self.id = id
        self.name = name
        backlight = DisplayServicesCanChangeBrightness(id) ? .native : ddc.map { .ddc($0) } ?? .none
        if case .ddc(let d) = backlight {
            isLevelKnown = false
            d.read(.brightness) { [weak self] in
                if let v = $0 { self?.ddcBrightness = v }
                self?.isLevelKnown = true
            }
            d.read(.contrast) { [weak self] in self?.contrast = $0 }
            d.read(.volume) { [weak self] in self?.volume = $0 }
        }
        if case .native = backlight {   // the observer is only a tag that says which screen it was; the call arrives on another thread
            _ = DisplayServicesRegisterForBrightnessChangeNotifications(id, UnsafeMutableRawPointer(bitPattern: UInt(id))) { _, tag, _, _, _ in
                let id = CGDirectDisplayID(UInt(bitPattern: tag))
                DispatchQueue.main.async { Display.backlightChanged(id) }
            }
        }
    }

    deinit { if case .native = backlight { _ = DisplayServicesUnregisterForBrightnessChangeNotifications(id, UnsafeMutableRawPointer(bitPattern: UInt(id))) } }

    var screen: NSScreen? { NSScreen.screens.first { $0.displayID == id } }
    var hasDDC: Bool { if case .ddc = backlight { true } else { false } }
    var maxLevel: Double { if case .none = backlight { 0 } else { 1 } }

    /// A MacBook's own brightness value, 0 to 1. nil for other screens.
    private var raw: Double? {
        var v: Float = 0
        guard case .native = backlight, DisplayServicesGetBrightness(id, &v) == 0 else { return nil }
        return Double(v)
    }

    private var hardware: Double {
        switch backlight {
        case .native: return (expected ?? raw).map { max(0, ($0 - Self.lowestLit) / (1 - Self.lowestLit)) } ?? 0
        case .ddc: return ddcBrightness
        case .none: return 0
        }
    }

    private func setHardware(_ v: Double) {
        sent = nil
        switch backlight {
        case .native: _ = DisplayServicesSetBrightness(id, Float(Self.lowestLit + v * (1 - Self.lowestLit)))
        case .ddc(let d): ddcBrightness = v; d.write(.brightness, v)
        case .none: break
        }
    }

    var level: Double {
        get { restoreLevel ?? goal ?? (dim > 0 ? -dim : hardware) }
        set { stopGlide(); endBlackOut(); apply(newValue) }
    }

    private func apply(_ value: Double) {
        if boosting { stopBoost(restore: false) }
        let v = min(maxLevel, max(-1, value))
        if v <= -1, case .native = backlight { _ = DisplayServicesSetBrightness(id, 0) }   // pointer and all, at once
        else if dim == 0 || dim >= 1 || v >= 0 || raw.map({ abs($0 - Self.lowestLit) > 0.005 }) == true { setHardware(max(0, v)) }
        dim = max(0, -v)
        applyDim()
    }

    /// Below zero the backlight belongs at its minimum, but macOS raises it on its own: auto-brightness does so in the
    /// seconds after the lid opens. Left alone, the screen is bright while Dusk still says it is dimmed.
    func holdBacklight() {
        if dim == 0, !isBlackedOut, sent != nil, let raw, raw < Self.lowestLit - 0.005 {   // macOS stepped further than it should have
            sent = nil; _ = DisplayServicesSetBrightness(id, Float(Self.lowestLit)); return
        }
        let held: Double
        if isBlackedOut || dim >= 1 { held = 0 } else if dim > 0 { held = Self.lowestLit } else { return }
        guard let raw, raw > held + 0.005 else { return }
        if !isBlackedOut, NSEvent.pressedMouseButtons & 1 == 1 {   // someone is dragging a macOS slider: follow it
            stopGlide(); dim = 0; applyDim()
        } else { _ = DisplayServicesSetBrightness(id, Float(held)) }
    }

    /// Nobody should open their Mac to a black screen and think it is broken.
    func wake() { stopBoost(); if dim >= 1 { level = Self.darkestLit } else { endBlackOut() }; holdBacklight() }

    // MARK: Keyboard steps

    /// Key presses move in notches: 15 above the lowest lit setting, as macOS has, and 16 more below it.
    static let notchesAbove = 15.0, notchesBelow = 16.0
    static func notch(_ level: Double) -> Double { level * (level < 0 ? notchesBelow : notchesAbove) }
    static func level(notch: Double) -> Double { notch / (notch < 0 ? notchesBelow : notchesAbove) }

    func step(_ direction: Double, fine: Bool = false) {
        let size = fine ? 0.25 : 1.0   // to the nearest notch and then one further, as macOS does
        glide(to: Self.level(notch: ((Self.notch(level) / size).rounded() + direction) * size))
    }

    private var sent: (raw: Double, at: Double)?
    /// Where macOS is heading after a press it was just given. Its own value takes a moment to catch up.
    private var expected: Double? { sent.flatMap { ProcessInfo.processInfo.systemUptime - $0.at < 0.3 ? $0.raw : nil } }

    /// Whether macOS can take this step itself. It goes to the nearest notch and then one further, and its lowest one
    /// switches the backlight off, so that one is never left to it.
    func macOSCanStep(_ direction: Double, fine: Bool) -> Bool {
        guard dim == 0, goal == nil, !isBlackedOut, !isFaceLit, let raw else { return false }
        let size = fine ? 1.0 / 64 : 1.0 / 16, next = (((expected ?? raw) / size).rounded() + direction) * size
        guard next > Self.lowestLit - 0.001 else { return false }
        sent = (min(1, next), ProcessInfo.processInfo.systemUptime)
        return true
    }

    private var goal: Double?, shown = 0.0, glideTimer: Timer?

    /// Eases to a level instead of jumping. The timer exists only while the picture is changing.
    func glide(to value: Double) {
        if goal == nil { shown = level }
        endBlackOut()
        goal = min(maxLevel, max(-1, value))
        if goal! <= -1 || dim >= 1 { let v = goal!; stopGlide(); return apply(v) }   // off and back on are a switch, not a fade
        guard glideTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self, let goal else { return t.invalidate() }
            let from = Self.notch(shown), to = Self.notch(goal)
            if abs(to - from) < 0.03 { stopGlide(); apply(goal) }
            else { shown = Self.level(notch: from + (to - from) * 0.25); apply(shown) }
        }
        RunLoop.main.add(t, forMode: .common)
        glideTimer = t
    }

    private func stopGlide() { glideTimer?.invalidate(); glideTimer = nil; goal = nil }

    func setContrast(_ v: Double) { if case .ddc(let d) = backlight { contrast = min(1, max(0, v)); d.write(.contrast, contrast!) } }
    func setVolume(_ v: Double) { if case .ddc(let d) = backlight { volume = min(1, max(0, v)); d.write(.volume, volume!) } }

    // MARK: Software dimming

    func applyDim() {
        if dim == 0 || dim >= 1 || !UserDefaults.standard.bool(forKey: "subContrast") {
            contrastLayer?.close(); contrastLayer = nil
        } else {
            if contrastLayer == nil {
                let overlay = makeWindow(.clear, level: NSWindow.Level(NSWindow.Level.screenSaver.rawValue - 1))
                contrastLayer = ScreenEffect(overlay, edr: false)
                if contrastLayer == nil { overlay.close() }
            }
            // The recovered strength, curve and width are 0.5, 1 and 1. Dusk uses a smooth middle peak.
            contrastLayer?.update(gain: 1, contrast: 1 + 0.5 * sin(.pi * dim))
        }
        dimRetry?.invalidate()
        if !renderColour() {
            // A key release may be the last display event for the rest of the night.
            // Retry even if the warmth scheduler is disabled.
            dimRetry = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
                _ = self?.renderColour()
            }
        }
    }

    private func updateShade() {
        // If a later dim step failed, account for the gain already applied.
        let amount = max(0, 1 - Double(Float(1 - dim * Self.deepestDim) / colour.gain))
        let alpha = 1 - (1 - amount) * (1 - pauseDim)
        guard alpha > 0 || dim >= 1 else { return close(&shade) }
        let w = shade ?? makeWindow(.black, level: .screenSaver, alpha: 0)
        shade = w
        // Screens whose backlight cannot be switched off get a black picture instead.
        if dim >= 1, case .native = backlight { w.alphaValue = Self.deepestDim } else { w.alphaValue = dim >= 1 ? 1 : alpha }
        // While off, a click brings the picture back, in case the keys are not available.
        if dim >= 1, w.ignoresMouseEvents {
            w.contentView = ClickView { [weak self] in self?.level = Self.darkestLit }
            w.ignoresMouseEvents = false
        } else if dim < 1 { w.ignoresMouseEvents = true }
    }

    // MARK: Colour table

    struct ColourTable {
        typealias Channels = (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])
        var baseline: Channels?
        private(set) var tint: RGB?

        private(set) var gain: Float = 1
        private(set) var movie = false

        // Scale the calibrated endpoints toward black. In Movie mode taper the tint
        // toward zero in shadows, keeping the curve monotonic even in the blue channel.
        static func channel(_ values: [Float], scale: Float, gain: Float, movie: Bool) -> [Float] {
            values.map { x in
                let weight = movie ? x * x : 1
                return x * gain * (1 - (1 - scale) * weight)
            }
        }

        mutating func apply(_ target: RGB?, gain: Float = 1, movie: Bool = false,
                            write: (Channels) -> CGError) -> Bool {
            guard target != tint || gain != self.gain || movie != self.movie else { return true }
            guard let b = baseline else { return false }
            let t = target ?? RGB(r: 1, g: 1, b: 1)
            let table: Channels = (Self.channel(b.r, scale: t.r, gain: gain, movie: movie),
                                   Self.channel(b.g, scale: t.g, gain: gain, movie: movie),
                                   Self.channel(b.b, scale: t.b, gain: gain, movie: movie))
            guard write(table) == .success else { return false }
            tint = target
            self.gain = gain
            self.movie = movie
            if target == nil && gain == 1 { baseline = nil }
            return true
        }

        /// Whether a table read back from the display is the one this state describes.
        func matches(_ live: Channels) -> Bool {
            guard let b = baseline else { return false }
            let t = tint ?? RGB(r: 1, g: 1, b: 1)
            func same(_ old: [Float], _ current: [Float], _ scale: Float) -> Bool {
                let expected = Self.channel(old, scale: scale, gain: gain, movie: movie)
                return expected.count == current.count && zip(expected, current).allSatisfy { abs($0 - $1) < 0.003 }
            }
            return same(b.r, live.r, t.r) && same(b.g, live.g, t.g) && same(b.b, live.b, t.b)
        }
    }

    private func renderColour() -> Bool {
        defer { updateShade() }
        guard !yieldingColour else { usingGammaDim = false; return true }
        let useTable = dim > 0 && dim < 1 && !UserDefaults.standard.bool(forKey: "overlayOnly")
        let gain = useTable ? Float(1 - dim * Self.deepestDim) : 1
        if colour.baseline == nil && (warmth != nil || useTable) {
            colour.baseline = Self.gamma(id)
        }
        let screenID = id
        let ok = colour.apply(warmth, gain: gain, movie: movie) { table in
            CGSetDisplayTransferByTable(screenID, UInt32(table.r.count), table.r, table.g, table.b)
        }
        usingGammaDim = colour.gain < 1
        return ok
    }

    @discardableResult
    static func setTint(_ tint: RGB?, on displays: [Display], movie: Bool = false,
                        darkroom: Bool = false, pauseDim: Double = 0) -> Bool {
        var success = true
        for d in displays {
            d.yieldingColour = false
            d.warmth = tint
            d.movie = movie
            d.pauseDim = pauseDim
            if !darkroom {
                d.darkroom?.close()
                d.darkroom = nil
            } else if d.darkroom == nil {
                let window = d.makeWindow(.clear, level: NSWindow.Level(NSWindow.Level.screenSaver.rawValue - 1))
                d.darkroom = ScreenEffect(window, edr: false)
                if let effect = d.darkroom { effect.setMatrix(ScreenEffect.darkroomMatrix) }
                else { window.close(); success = false }
            }
            if !d.renderColour() { success = false }
        }
        return success
    }

    func forgetTint() {
        yieldingColour = true
        colour = ColourTable()
        warmth = nil
        movie = false
        pauseDim = 0
        darkroom?.close()
        darkroom = nil
        _ = renderColour()
    }

    // Reuse the baseline only when the last write is still installed. A profile
    // change can replace the table independently on any one display.
    func refreshCalibration() {
        guard !yieldingColour, colour.baseline != nil, let live = Self.gamma(id) else { return }
        if !colour.matches(live) { colour = ColourTable(baseline: live) }
    }

    /// macOS can put the calibrated table back some seconds after waking, and so does any app that resets colour when it is
    /// done, without telling anyone. Only that exact table is replaced, so another app's own colours are left alone.
    func recoverColour() {
        guard !yieldingColour, let base = colour.baseline, let live = Self.gamma(id) else { return }
        let clean = ColourTable(baseline: base)
        if clean.matches(live), !colour.matches(live) {
            colour = clean
            _ = renderColour()
        }
    }

    static func gamma(_ id: CGDirectDisplayID) -> (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])? {
        let size = CGDisplayGammaTableCapacity(id)
        guard size > 0 else { return nil }
        var r = [CGGammaValue](repeating: 0, count: Int(size)), g = r, b = r, n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, size, &r, &g, &b, &n) == .success, n > 1, r[Int(n)-1] > 0 else { return nil }
        return (Array(r.prefix(Int(n))), Array(g.prefix(Int(n))), Array(b.prefix(Int(n))))
    }

    // MARK: Extended range

    func boostKey(_ direction: Double, repeated: Bool) -> Bool {
        if boosting {
            if repeated && direction > 0 { return true }
            stopBoost(); return direction > 0
        }
        guard direction > 0, !repeated, canBoost, level >= 0.999,
              UserDefaults.standard.bool(forKey: "boostKeys") else {
            if direction < 0 { lastUp = -10 }
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastUp <= 0.45 { lastUp = -10; startBoost(); return true }
        lastUp = now
        return false
    }

    func startBoost() {
        guard canBoost, !boosting, !isBlackedOut, !isFaceLit, dim == 0 else { return }
        let overlay = makeWindow(.clear, level: .screenSaver)
        guard let effect = ScreenEffect(overlay, edr: true) else { overlay.close(); boostStatus = "EDR unavailable"; return }
        beforeBoost = level
        level = 1
        boost = effect
        if Self.boosts == 0 {
            Self.restoreNightShift = Tint.nightShift
            if Self.restoreNightShift { Tint.nightShift = false }
        }
        Self.boosts += 1
        boostStatus = "Waiting for headroom…"
        let start = ProcessInfo.processInfo.systemUptime
        var active = false
        boostTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self, let screen = self.screen else { timer.invalidate(); self?.stopBoost(); return }
            let headroom = screen.maximumExtendedDynamicRangeColorComponentValue
            if headroom > 1.01 {
                active = true
                let fraction = UserDefaults.standard.object(forKey: "boostFraction") as? Double ?? 1
                self.boost?.update(gain: 1 + (headroom - 1) * fraction)
                self.boostStatus = "XDR · " + percent(fraction)
            } else if active || ProcessInfo.processInfo.systemUptime - start >= 8 {
                self.stopBoost()
                self.boostStatus = "No EDR headroom"
            }
        }
    }

    func stopBoost(restore: Bool = true) {
        guard boosting else { return }
        boostTimer?.invalidate(); boostTimer = nil
        boost?.close(); boost = nil; boostStatus = nil
        Self.boosts -= 1
        if Self.boosts == 0, Self.restoreNightShift {
            Tint.nightShift = true
            Self.restoreNightShift = false
        }
        if restore { level = beforeBoost }
    }

    // MARK: BlackOut and FaceLight

    func toggleBlackOut() { isBlackedOut ? endBlackOut() : beginBlackOut() }

    private func beginBlackOut() {
        stopBoost()
        endFaceLight()
        restoreLevel = level
        stopGlide()
        isBlackedOut = true
        if CGDisplayIsBuiltin(id) != 0, UserDefaults.standard.bool(forKey: "dimKeyboard") { keyboard = KeyboardLight(); keyboard?.dim() }
        let w = makeWindow(.black, level: NSWindow.Level(Int(CGShieldingWindowLevel())))
        w.ignoresMouseEvents = false
        w.contentView = ClickView { [weak self] in self?.endBlackOut() }   // a click always brings the picture back
        black = w
        if case .native = backlight { _ = DisplayServicesSetBrightness(id, 0) } else { setHardware(0) }
    }

    func endBlackOut() {
        guard isBlackedOut else { return }
        isBlackedOut = false
        keyboard?.restore(); keyboard = nil
        close(&black)
        let previous = restoreLevel ?? 0.5
        restoreLevel = nil
        if previous < 0 { setHardware(0) }
        apply(max(Self.darkestLit, previous))
    }

    var isFaceLit: Bool { face != nil }

    func toggleFaceLight() {
        if isFaceLit { return endFaceLight() }
        endBlackOut()
        stopBoost()
        beforeFace = (level, contrast)
        level = 1
        if contrast != nil { setContrast(0.9) }
        face = makeWindow(NSColor(srgbRed: 1, green: 0.93, blue: 0.82, alpha: 1), level: .screenSaver, alpha: 0.8)
    }

    func endFaceLight() {
        guard let old = beforeFace else { return }
        beforeFace = nil
        close(&face)
        level = old.level
        if let c = old.contrast { setContrast(c) }
    }

    // MARK: Lifecycle

    /// Screens can move after sleep or a cable change.
    func reapply() {
        refreshCalibration()
        darkroom?.close(); darkroom = nil
        contrastLayer?.close(); contrastLayer = nil
        if dim > 0 { applyDim() }
        if let frame = screen?.frame { [shade, face, black].forEach { $0?.setFrame(frame, display: true) } }
    }

    func reset() {
        stopBoost()
        contrastLayer?.close(); contrastLayer = nil
        stopGlide()
        endBlackOut()
        endFaceLight()
        if dim >= 1 { setHardware(0) }   // Dusk switched the light off, so it switches it back on
        dim = 0
        dimRetry?.invalidate()
        close(&shade)
        if !yieldingColour { Self.setTint(nil, on: [self]) }
    }

    /// Before quitting: what `reset` sent to a monitor is still on its way.
    func finishWriting() { if case .ddc(let d) = backlight { d.finish() } }

    private func close(_ w: inout NSWindow?) { w?.close(); w = nil }

    private func makeWindow(_ color: NSColor, level: NSWindow.Level, alpha: CGFloat = 1) -> NSWindow {
        let w = NSWindow(contentRect: screen?.frame ?? .zero, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.backgroundColor = color
        w.hasShadow = false
        w.alphaValue = alpha   // before it is shown, so it can never flash
        w.ignoresMouseEvents = true
        w.sharingType = .none
        w.level = level
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.orderFrontRegardless()
        return w
    }

    // MARK: Discovery

    static func discover(reusing old: [Display]) -> [Display] {
        let screens = NSScreen.screens
        let services = screens.contains { !DisplayServicesCanChangeBrightness($0.displayID) } ? DDC.services() : []
        let externals = screens.filter { !DisplayServicesCanChangeBrightness($0.displayID) }
        return screens.map { s in
            let id = s.displayID
            if let known = old.first(where: { $0.id == id }) { return known }
            let info = CoreDisplay_DisplayCreateInfoDictionary(id) as? [String: Any]
            let path = info?["IODisplayLocation"] as? String
            let match = services.first { $0.path == path } ?? (externals.count == 1 && services.count == 1 ? services[0] : nil)
            return Display(id: id, name: s.localizedName, ddc: match.map { DDC(service: $0.service) })
        }
    }
}

final class ClickView: NSView {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { action() }
}

extension NSScreen {
    var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
}
