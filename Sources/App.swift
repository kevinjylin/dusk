import AppKit
import Carbon.HIToolbox
import ServiceManagement

enum Settings {
    private static let d = UserDefaults.standard
    static var shortcutsOff: Bool { get { d.bool(forKey: "shortcutsOff") } set { d.set(newValue, forKey: "shortcutsOff") } }
    static var keysBelowZero: Bool { get { d.bool(forKey: "keysBelowZero") } set { d.set(newValue, forKey: "keysBelowZero") } }
    static var volumeOff: Bool { get { d.bool(forKey: "volumeOff") } set { d.set(newValue, forKey: "volumeOff") } }
}

enum Tint {
    private static let blue = CBBlueLightClient(), tone = CBTrueToneClient()
    static var nightShift: Bool {
        get { var s = [UInt8](repeating: 0, count: 64); return blue.getBlueLightStatus(&s) && s[1] != 0 }
        set { blue.setEnabled(newValue) }
    }
    static var trueToneSupported: Bool { tone.supported() }
    static var trueTone: Bool { get { tone.enabled() } set { tone.setEnabled(newValue) } }
}

func percent(_ level: Double) -> String { "\(Int((level * 100).rounded()))%".replacingOccurrences(of: "-", with: "−") }

final class SliderRow: NSView {
    private let label = NSTextField(labelWithString: ""), slider = NSSlider(), icon = NSImageView()
    private let change: (Double) -> Void, text: (Double) -> String, symbol: (Double) -> String

    init(title: String, value: Double, range: ClosedRange<Double>, symbol: @escaping (Double) -> String, text: @escaping (Double) -> String = percent, change: @escaping (Double) -> Void) {
        self.change = change; self.text = text; self.symbol = symbol
        super.init(frame: NSRect(x: 0, y: 0, width: 270, height: 28))
        icon.frame = NSRect(x: 14, y: 5, width: 18, height: 18)
        icon.contentTintColor = .secondaryLabelColor
        slider.frame = NSRect(x: 38, y: 4, width: 178, height: 20)
        slider.minValue = range.lowerBound; slider.maxValue = range.upperBound; slider.doubleValue = value
        slider.isContinuous = true
        slider.target = self; slider.action = #selector(moved)
        slider.setAccessibilityLabel(title)
        label.frame = NSRect(x: 218, y: 6, width: 42, height: 16)
        label.alignment = .right
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        refresh()
        [icon, slider, label].forEach(addSubview)
    }
    required init?(coder: NSCoder) { nil }

    @objc private func moved() {
        if slider.minValue < 0, abs(slider.doubleValue) < 0.35 { slider.doubleValue = 0 }
        refresh()
        change(slider.doubleValue)
    }

    private func refresh() {
        label.stringValue = text(slider.doubleValue)
        icon.image = NSImage(systemSymbolName: symbol(slider.doubleValue), accessibilityDescription: nil)
    }
}

/// On-screen readout drawn to match the one macOS shows. Built on demand and released again, so it costs nothing at rest.
final class HUD {
    /// macOS's bar: 16 segments, one per key press. White in Light Mode too, like everything on this glass.
    private final class Bar: NSView {
        private let track = CALayer(), fill = CALayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            let path = CGMutablePath(), pitch = bounds.width / 16
            for i in 0..<16 {
                let gap = i > 0 ? 1.0 : 0   // each gap opens a segment, as in macOS
                path.addRect(CGRect(x: Double(i) * pitch + gap, y: 0, width: pitch - gap, height: bounds.height))
            }
            let mask = CAShapeLayer(), group = CALayer()
            mask.path = path
            group.frame = bounds; group.cornerRadius = 2; group.masksToBounds = true
            track.frame = bounds; track.backgroundColor = CGColor(gray: 1, alpha: 0.25); track.mask = mask
            let fillMask = CAShapeLayer()
            fillMask.path = path
            let lit = CALayer()
            lit.frame = bounds; lit.mask = fillMask
            fill.anchorPoint = .zero; fill.backgroundColor = .white
            fill.bounds = CGRect(x: 0, y: 0, width: 0, height: bounds.height)
            lit.addSublayer(fill)
            [track, lit].forEach(group.addSublayer)
            layer?.addSublayer(group)
        }
        required init?(coder: NSCoder) { nil }

        /// Slides to a new length the way macOS does: SwiftUI's interactive spring.
        func set(_ segments: Double, animated: Bool) {
            let width = min(16, max(0, segments)) * bounds.width / 16, from = (fill.presentation() ?? fill).bounds.width
            CATransaction.begin(); CATransaction.setDisableActions(true)
            fill.bounds.size.width = width
            CATransaction.commit()
            guard animated, abs(from - width) > 0.01 else { return fill.removeAllAnimations() }
            let a = CASpringAnimation(keyPath: "bounds.size.width"), pace = 2 * Double.pi / 0.15
            a.mass = 1; a.stiffness = pace * pace; a.damping = 2 * 0.86 * pace
            a.fromValue = from; a.toValue = width
            a.duration = a.settlingDuration
            fill.add(a, forKey: "length")
        }
    }

    /// A spring with no overshoot, SwiftUI's `smooth`. Knows its own position and speed, so it can be turned around mid-way.
    private struct Smooth {
        var from = 0.0, to = 0.0, speed = 0.0, time = 0.5, start = 0.0
        func at(_ now: Double) -> (value: Double, speed: Double) {
            let t = max(0, now - start), w = 2 * Double.pi / time, x = from - to, k = speed + w * x, e = exp(-w * t)
            return (to + (x + k * t) * e, (speed - w * k * t) * e)
        }
        mutating func aim(_ target: Double, over seconds: Double) {
            let now = CACurrentMediaTime(), here = at(now)
            self = Smooth(from: here.value, to: target, speed: here.speed, time: seconds, start: now)
        }
        var length: Double { time * 1.8 }
    }

    /// Plays a spring's path on a layer. Everything in the pop-up moves this way.
    private static func play(_ spring: Smooth, on layer: CALayer?, _ key: String, _ value: (Double) -> Any) {
        let length = spring.length, frames = Int(length * 60) + 1, a = CAKeyframeAnimation(keyPath: key)
        a.values = (0...frames).map { value(min(1, max(0, spring.at(spring.start + Double($0) / Double(frames) * length).value))) }
        a.duration = length
        a.fillMode = .both; a.isRemovedOnCompletion = spring.to == 1
        layer?.add(a, forKey: key)
    }

    /// A symbol with its bar, or with a line of text.
    private final class Face: NSView {
        let kind: String
        private let icon = NSImageView(), bar = Bar(frame: NSRect(x: 62, y: 31, width: 214, height: 4)), label = NSTextField(labelWithString: "")
        private var symbol = "", fade = Smooth()

        init(kind: String, frame: NSRect) {
            self.kind = kind
            super.init(frame: frame)
            wantsLayer = true
            icon.contentTintColor = .white; icon.imageScaling = .scaleNone
            label.frame = NSRect(x: 62, y: 23, width: 214, height: 20)
            label.font = .systemFont(ofSize: 15, weight: .medium); label.textColor = .white
            [icon, bar, label].forEach(addSubview)
        }
        required init?(coder: NSCoder) { nil }

        /// macOS keeps the speaker itself still while its waves come and go, so these are not centred like the rest.
        private static let nudge = ["speaker.slash.fill": NSPoint(x: -6.75, y: -1.5), "speaker.wave.1.fill": NSPoint(x: -5.25, y: -0.5), "speaker.wave.2.fill": NSPoint(x: -1.75, y: -0.5), "speaker.wave.3.fill": NSPoint(x: 1.25, y: -0.5)]

        func set(symbol name: String, segments: Double?, text: String, animated: Bool) {
            if name != symbol, let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                // The moon is solid while the sun is mostly dots, so it needs to be smaller to look the same size.
                .withSymbolConfiguration(.init(pointSize: name == "moon.fill" ? 20.5 : 25.5, weight: .medium)) {
                if animated { icon.setSymbolImage(image, contentTransition: .replace) } else { icon.image = image }
                let by = Self.nudge[name] ?? .zero
                icon.frame = NSRect(x: -4 + by.x, y: 17.5 + by.y, width: 80, height: 32)
                symbol = name
            }
            if let segments { bar.set(segments, animated: animated) }
            bar.isHidden = segments == nil; label.isHidden = segments != nil
            label.stringValue = text
        }

        func fade(in showing: Bool) {
            fade = showing ? Smooth() : Smooth(from: 1, to: 1)
            fade.aim(showing ? 1 : 0, over: 0.15)
            HUD.play(fade, on: layer, "opacity") { $0 }
            if !showing { DispatchQueue.main.asyncAfter(deadline: .now() + fade.length) { [weak self] in self?.removeFromSuperview() } }
        }
    }

    /// The glass. There is only ever one, and its contents change, as in macOS.
    private final class Pill: NSView {
        private let holder: NSView
        private var face: Face?, spring = Smooth(), full: [String: Double] = [:]

        override init(frame: NSRect) {
            holder = NSView(frame: NSRect(origin: .zero, size: frame.size))
            super.init(frame: frame)
            wantsLayer = true
            holder.wantsLayer = true
            if #available(macOS 26, *) {
                let glass = NSGlassEffectView(frame: bounds)
                glass.cornerRadius = frame.height / 2
                if glass.responds(to: NSSelectorFromString("set_variant:")) { glass.setValue(HUD.systemGlass, forKey: "_variant") }
                glass.contentView = holder
                addSubview(glass)
            } else {
                let blur = NSVisualEffectView(frame: bounds)
                blur.appearance = NSAppearance(named: .darkAqua)
                blur.material = .hudWindow; blur.state = .active; blur.wantsLayer = true; blur.layer?.cornerRadius = frame.height / 2
                blur.addSubview(holder)
                addSubview(blur)
            }
        }
        required init?(coder: NSCoder) { nil }

        func set(kind: String, symbol: String, segments: Double?, text: String) {
            if let face, face.kind == kind { return face.set(symbol: symbol, segments: segments, text: text, animated: true) }
            let new = Face(kind: kind, frame: holder.bounds)
            new.set(symbol: symbol, segments: segments, text: text, animated: false)
            holder.addSubview(new)
            if let old = face {
                // The outgoing bar and symbol set off towards the new value while they fade.
                if let segments, kind != "moon", old.kind == "sun" || old.kind == "volume" { old.set(symbol: HUD.symbol(old.kind, segments), segments: segments, text: "", animated: true) }
                old.fade(in: false); new.fade(in: true)
            }
            face = new
        }

        private func find(in l: CALayer?, where test: (CALayer) -> Bool) -> CALayer? {
            guard let l else { return nil }
            if test(l) { return l }
            for s in l.sublayers ?? [] { if let hit = find(in: s, where: test) { return hit } }
            return nil
        }
        private var glassLayer: CALayer? { find(in: layer) { ($0.filters as? [NSObject])?.contains { $0.value(forKey: "name") as? String == "glassBackground" } == true } }
        /// The bright line around the edge.
        private var rimLayer: CALayer? { find(in: layer) { $0.name == "@2" && String(describing: type(of: $0)) == "CASDFLayer" } }

        /// The system builds the glass a moment after its view appears. Until then there is nothing to animate, so nothing is shown.
        func whenBuilt(tries: Int = 12, _ go: @escaping () -> Void) {
            layoutSubtreeIfNeeded(); displayIfNeeded()
            guard #available(macOS 26, *), glassLayer == nil, tries > 0 else { layer?.opacity = 1; return go() }
            layer?.opacity = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.004) { [weak self] in self?.whenBuilt(tries: tries - 1, go) }
        }

        /// How macOS "materializes" glass: the lens opens and the blur and shade build up, rather than a finished picture fading in.
        private static let lens: [(key: String, flat: Double, curve: (Double) -> Double)] = {
            let even: (Double) -> Double = { $0 }
            let eager: (Double) -> Double = { $0 * (1.2 - 0.2 * $0) }
            return [("inputBlurRadius", 0, { $0 * (1.15 - 0.15 * $0) }), ("inputInnerRefractionAmount", 0, eager), ("inputInnerRefractionHeight", 0, even),
                    ("inputShadowAmount", 0, eager), ("inputShadowHeight", 0, eager), ("inputRefractionDistance0", 0, even),
                    ("inputBlurOpacity0", 0, even), ("inputBlurOpacity1", 0, { $0 * (0.2 + 0.8 * $0) }), ("inputBlurOpacity2", 0, { $0 * (0.2 + 0.8 * $0) }), ("inputBlurOpacity3", 0, { $0 * (0.4 + 0.6 * $0) }),
                    ("inputFaceOpacity", 0, even), ("inputFaceColorMatrixBlack", 0, even), ("inputFaceColorMatrixWhite", 1, even),
                    ("inputKeyFillHighlightHeight", 0, even), ("inputKeyFillHighlightEffectOffset", 0, even),
                    ("inputBleedColorMatrixBlack", 0, even), ("inputBleedColorMatrixSaturation", 1, even), ("inputBleedDistance0", 0, even),
                    ("inputSDRGradientDistance0", 0, even), ("inputSDRGradientDistance1", 0, even), ("inputShadowColorMatrixSaturation", 1, even)]
        }()

        /// Appears or leaves. Everything follows one spring, as in macOS.
        func show(_ visible: Bool, then done: (() -> Void)? = nil) {
            if visible, spring.to == 1 { return }   // already there or on its way
            spring.aim(visible ? 1 : 0, over: 0.5)
            func play(_ layer: CALayer?, _ key: String, _ value: (Double) -> Any) { HUD.play(spring, on: layer, key, value) }
            if let glass = glassLayer {
                play(holder.layer, "opacity") { $0 }
                for part in Self.lens {
                    let at = "filters.glassBackground.\(part.key)"
                    if full[part.key] == nil { full[part.key] = glass.value(forKeyPath: at) as? Double }
                    guard let rest = full[part.key], rest != part.flat else { continue }
                    play(glass, at) { part.flat + part.curve($0) * (rest - part.flat) }
                }
                let rim = rimLayer
                play(rim, "opacity") { $0 }
                for (key, rest) in [("diffuseAmountScale", 0.15), ("diffuseHeightScale", 8), ("diffuseSpreadScale", 0.65)] { play(rim, "effect.\(key)") { $0 * rest } }
            } else { play(layer, "opacity") { $0 } }
            // Grows from 90%, hanging from the top edge of macOS's window, 10 points above the glass.
            let hook = CGPoint(x: bounds.midX, y: bounds.height + 10)
            play(layer, "sublayerTransform") {
                let z = 0.9 + 0.1 * $0
                return NSValue(caTransform3D: CATransform3DMakeAffineTransform(CGAffineTransform(translationX: hook.x, y: hook.y).scaledBy(x: z, y: z).translatedBy(x: -hook.x, y: -hook.y)))
            }
            // Keep the glass visible for one response, then cut it off on that frame.
            // Closing the panel on the main thread can take a few more frames.
            layer?.isHidden = !visible
            guard let done else { layer?.removeAnimation(forKey: "dismiss"); return }
            let hold = CABasicAnimation(keyPath: "hidden")
            hold.fromValue = false; hold.toValue = false; hold.duration = spring.time
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                if self?.spring.to == 0 { done() }   // a new press may have reversed the spring
            }
            layer?.add(hold, forKey: "dismiss")
            CATransaction.commit()
        }
    }
    /// Glass only gets its bright edge in an active window, which a pop-up never is, so this one says it is.
    private final class Panel: NSPanel {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc(_hasActiveAppearance) func hasActiveAppearance() -> Bool { true }
        @objc(_hasKeyAppearance) func hasKeyAppearancePrivate() -> Bool { true }
        @objc(hasKeyAppearance) func hasKeyAppearance() -> Bool { true }
        @objc(_hasActiveControls) func hasActiveControls() -> Bool { true }
        @objc(_hasActiveAppearanceIgnoringKeyFocus) func hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    }
    /// macOS centres its pop-up under the Control Center icon, which moves as the clock beside it gets wider or narrower.
    /// Needs the same Accessibility permission as the brightness keys. nil without it.
    private struct ControlCenter {
        private var item: AXUIElement?

        private static func read(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
        }
        private static func children(_ e: AXUIElement) -> [AXUIElement] { read(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        private static func span(_ e: AXUIElement) -> ClosedRange<Double>? {
            var at = CGPoint.zero, size = CGSize.zero
            guard let p = read(e, kAXPositionAttribute), let s = read(e, kAXSizeAttribute),
                  AXValueGetValue(p as! AXValue, .cgPoint, &at), AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 0 else { return nil }
            return at.x...(at.x + size.width)
        }
        private static func find() -> AXUIElement? {
            for owner in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {   // newer and older versions of macOS
                guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first else { continue }
                let root = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root, 0.1)   // the pop-up must not wait for a busy menu bar
                guard let bar = read(root, kAXExtrasMenuBarAttribute) else { continue }
                for child in children(bar as! AXUIElement) {
                    if let e = ([child] + children(child)).first(where: { read($0, kAXIdentifierAttribute) as? String == "com.apple.menuextra.controlcenter" }) { return e }
                }
            }
            return nil
        }

        mutating func midX(on screen: NSScreen) -> Double? {
            guard AXIsProcessTrusted() else { return nil }
            var place = item.flatMap(Self.span)
            if place == nil { item = Self.find(); place = item.flatMap(Self.span) }
            guard let place, screen.frame.minX...screen.frame.maxX ~= place.lowerBound else { return nil }
            return (place.lowerBound + place.upperBound) / 2
        }
    }
    private var controlCenter = ControlCenter()
    // Window and pill sit exactly where macOS puts its own.
    private static let size = NSSize(width: 367, height: 154), pill = NSRect(x: 30, y: 78, width: 307, height: 66)
    private static let systemGlass = 9   // the glass style macOS uses for this pop-up
    private var panel: NSPanel?, pill: Pill?, hide: Timer?

    func show(_ text: String, symbol: String, on screen: NSScreen?) {
        present("text " + text, symbol, nil, text: text, on: screen)
    }

    func show(brightness d: Display) {
        // Above zero this is macOS's display. Below zero the sun becomes a moon and a second set of 16 empties as it gets darker.
        let notch = Display.notch(d.level)
        if d.level < 0 { present("moon", "moon.fill", Display.notchesBelow + notch, on: d.screen) }
        else { present("sun", Self.symbol("sun", notch + 1), notch + 1, on: d.screen) }
    }

    func show(volume: Double, on screen: NSScreen?) {
        present("volume", Self.symbol("volume", volume * 16), volume * 16, on: screen)
    }

    /// The same shapes macOS picks. They change at each third of the bar.
    private static func symbol(_ kind: String, _ segments: Double) -> String {
        switch kind {
        case "sun": segments / 16 > 1.0 / 3 ? "sun.max.fill" : "sun.min.fill"
        case "volume": segments <= 0 ? "speaker.slash.fill" : "speaker.wave.\(segments / 16 > 2.0 / 3 ? 3 : segments / 16 > 1.0 / 3 ? 2 : 1).fill"
        default: "moon.fill"
        }
    }

    private func present(_ kind: String, _ symbol: String, _ segments: Double?, text: String = "", on screen: NSScreen?) {
        guard let screen else { return }
        let start = DispatchTime.now() + 0.067
        let p = panel ?? makePanel()
        if panel == nil {
            let x = controlCenter.midX(on: screen).map { min(($0 - Self.size.width / 2).rounded(), screen.frame.maxX - Self.size.width) }
            p.setFrameOrigin(NSPoint(x: x ?? screen.frame.maxX - Self.size.width - 13, y: screen.visibleFrame.maxY - Self.size.height + 1))
            panel = p
        }
        p.orderFrontRegardless()
        if let pill {
            pill.set(kind: kind, symbol: symbol, segments: segments, text: text)
            if hide != nil { reveal(pill) }   // otherwise still waiting for the first frame
        } else {
            let new = Pill(frame: Self.pill)
            pill = new
            new.set(kind: kind, symbol: symbol, segments: segments, text: text)
            new.layer?.opacity = 0
            p.contentView?.addSubview(new)
            // Match the first frame of a new system banner. Further presses update it immediately.
            DispatchQueue.main.asyncAfter(deadline: start) { [weak self] in
                new.whenBuilt { self?.reveal(new) }
            }
        }
    }

    private func reveal(_ pill: Pill) {
        pill.show(true)
        hide?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            self?.pill?.show(false) { [weak self] in
                self?.panel?.close()
                self?.panel = nil; self?.pill = nil; self?.hide = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hide = timer
    }

    private func makePanel() -> NSPanel {
        let frame = NSRect(origin: .zero, size: Self.size)
        let p = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none   // the pill handles both directions, including the last frame
        p.isOpaque = false; p.backgroundColor = .clear; p.ignoresMouseEvents = true; p.hasShadow = false
        p.level = NSWindow.Level(2005)   // the level macOS uses for its own
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.contentView = NSView(frame: frame)
        p.contentView?.wantsLayer = true
        return p
    }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool = false, shortcut: String = "", _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
        if !shortcut.isEmpty { badge = NSMenuItemBadge(string: shortcut) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let hotKeys = HotKeys(), brightnessKeys = BrightnessKeys(), hud = HUD(), warmth = Warmth()
    private(set) var displays: [Display] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        updateIcon()
        Display.dimmingChanged = { [weak self] in self?.updateIcon() }
        Display.backlightChanged = { [weak self] id in self?.displays.first { $0.id == id }?.holdBacklight() }
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        warmth.displays = { [weak self] in self?.displays ?? [] }
        displaysChanged()
        warmth.start()
        let center = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(reapply), name: NSScreen.colorSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(woke), name: NSWorkspace.screensDidWakeNotification, object: nil)

        // macOS posts this when an Accessibility switch changes; the new state is readable a moment later.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.syncBrightnessKeys(announce: true) }
        }
        brightnessKeys.handler = { [weak self] direction, fine in
            guard let self, let d = target else { return false }
            d.step(direction, fine: fine)
            hud.show(brightness: d)
            return true
        }
        brightnessKeys.volume = { [weak self] key, fine in
            guard let self, !Settings.volumeOff, let speaker = Speaker.builtIn else { return false }   // headphones and others stay with macOS
            switch key {
            case .mute: speaker.muted.toggle()
            case .up, .down:
                let size = fine ? 0.25 : 1.0, now = speaker.volume * 16 / size
                speaker.muted = false
                speaker.volume = (key == .up ? (now + 0.01).rounded(.down) + 1 : (now - 0.01).rounded(.up) - 1) * size / 16
            }
            hud.show(volume: speaker.muted ? 0 : speaker.volume, on: NSScreen.main ?? NSScreen.screens.first)
            return true
        }
        syncBrightnessKeys()
    }

    private func updateIcon() {
        let dimming = displays.contains { $0.dim > 0 }, image = NSImage(named: dimming ? "menu-dim" : "menu")
        image?.isTemplate = true
        image?.size = NSSize(width: 18, height: 18)
        image?.accessibilityDescription = dimming ? "Dusk, sub-zero dimming on" : "Dusk"
        status.button?.image = image
    }

    private func syncBrightnessKeys(announce: Bool = false) {
        let was = brightnessKeys.isRunning
        if Settings.keysBelowZero, AXIsProcessTrusted() { brightnessKeys.start() } else { brightnessKeys.stop() }
        if announce, brightnessKeys.isRunning, !was { hud.show("Brightness keys ready", symbol: "checkmark.circle.fill", on: NSScreen.main) }
    }

    func applicationWillTerminate(_ note: Notification) { displays.forEach { $0.reset() } }

    /// Shortcuts act on whichever screen the pointer is on.
    private var target: Display? {
        let p = NSEvent.mouseLocation
        let id = NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }?.displayID
        return displays.first { $0.id == id } ?? displays.first
    }

    @objc private func displaysChanged() {
        let next = Display.discover(reusing: displays)
        displays.filter { d in !next.contains { $0 === d } }.forEach { $0.reset() }
        displays = next
        reapply()
        registerShortcuts()
    }

    @objc private func reapply() { displays.forEach { $0.reapply() }; warmth.reapply() }
    @objc private func woke() { displays.forEach { $0.wake() }; reapply(); warmth.update() }

    // MARK: Shortcuts (same combinations Lunar uses)

    private func step(_ direction: Double, fine: Bool = false) {
        guard let d = target else { return }
        d.step(direction, fine: fine)
        hud.show(brightness: d)
    }

    private func registerShortcuts() {
        guard !Settings.shortcutsOff else { return hotKeys.set([]) }
        let cmd = cmdKey, ctrlCmd = cmdKey | controlKey, optCmd = cmdKey | optionKey
        func key(_ code: Int, _ mods: Int, repeats: Bool = false, _ run: @escaping () -> Void) -> HotKeys.Key { .init(code: code, mods: mods, repeats: repeats, action: run) }
        var keys = [
            key(kVK_F1, cmd, repeats: true) { [weak self] in self?.step(-1) },
            key(kVK_F2, cmd, repeats: true) { [weak self] in self?.step(1) },
            key(kVK_F1, optCmd, repeats: true) { [weak self] in self?.step(-1, fine: true) },
            key(kVK_F2, optCmd, repeats: true) { [weak self] in self?.step(1, fine: true) },
            key(kVK_ANSI_5, ctrlCmd) { [weak self] in self?.target?.toggleFaceLight() },
            key(kVK_ANSI_6, ctrlCmd) { [weak self] in self?.target?.toggleBlackOut() },
            key(kVK_ANSI_7, ctrlCmd) { [weak self] in Tint.nightShift.toggle(); self?.hud.show("Night Shift " + (Tint.nightShift ? "on" : "off"), symbol: "lightbulb.fill", on: self?.target?.screen) },
            key(kVK_ANSI_8, ctrlCmd) { [weak self] in Tint.trueTone.toggle(); self?.hud.show("True Tone " + (Tint.trueTone ? "on" : "off"), symbol: "circle.lefthalf.filled", on: self?.target?.screen) },
        ]
        for (code, value) in zip([kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4], [0, 0.25, 0.5, 0.75, 1]) {
            keys.append(key(code, ctrlCmd) { [weak self] in self?.setLevel(value) })
        }
        if displays.contains(where: \.hasDDC) {   // only claim these when a monitor can use them
            func nudge(_ name: String, _ get: @escaping (Display) -> Double?, _ set: @escaping (Display, Double) -> Void, _ delta: Double) -> () -> Void {
                { [weak self] in
                    guard let self, let d = target, let v = get(d) else { return }
                    set(d, v + delta)
                    hud.show("\(name) \(percent(get(d) ?? 0))", symbol: name == "Volume" ? "speaker.wave.2.fill" : "circle.lefthalf.filled", on: d.screen)
                }
            }
            keys += [
                key(kVK_F11, cmd, repeats: true, nudge("Volume", { $0.volume }, { $0.setVolume($1) }, -1.0 / 16)),
                key(kVK_F12, cmd, repeats: true, nudge("Volume", { $0.volume }, { $0.setVolume($1) }, 1.0 / 16)),
                key(kVK_F1, cmd | shiftKey, repeats: true, nudge("Contrast", { $0.contrast }, { $0.setContrast($1) }, -1.0 / 16)),
                key(kVK_F2, cmd | shiftKey, repeats: true, nudge("Contrast", { $0.contrast }, { $0.setContrast($1) }, 1.0 / 16)),
            ]
        }
        hotKeys.set(keys)
    }

    private func setLevel(_ v: Double) {
        guard let d = target else { return }
        d.glide(to: v)
        hud.show(brightness: d)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        syncBrightnessKeys()
        menu.removeAllItems()
        if Settings.keysBelowZero, !brightnessKeys.isRunning {
            menu.addItem(ActionItem("⚠︎ Allow Brightness Keys in Settings…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            })
            menu.addItem(.separator())
        }
        func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ symbol: @escaping (Double) -> String, _ text: @escaping (Double) -> String = percent, _ change: @escaping (Double) -> Void) {
            let item = NSMenuItem()
            item.view = SliderRow(title: title, value: value, range: range, symbol: symbol, text: text, change: change)
            menu.addItem(item)
        }
        for d in displays {
            menu.addItem(.sectionHeader(title: d.name))
            slider("\(d.name) brightness", Display.notch(d.level), -Display.notchesBelow...Display.notch(d.maxLevel), { $0 < 0 ? "moon.fill" : "sun.max" }, { $0 <= -Display.notchesBelow ? "Off" : percent(Display.level(notch: $0)) }) { d.level = Display.level(notch: $0) }
            if let c = d.contrast { slider("\(d.name) contrast", c, 0...1, { _ in "circle.lefthalf.filled" }) { d.setContrast($0) } }
            if let v = d.volume { slider("\(d.name) volume", v, 0...1, { _ in "speaker.wave.2" }) { d.setVolume($0) } }
            menu.addItem(ActionItem("BlackOut", on: d.isBlackedOut, shortcut: "⌃⌘6") { d.toggleBlackOut() })
            menu.addItem(ActionItem("FaceLight", on: d.isFaceLit, shortcut: "⌃⌘5") { d.toggleFaceLight() })
            menu.addItem(.separator())
        }
        menu.addItem(.sectionHeader(title: "Warmth · \(warmth.phase.rawValue)"))
        if warmth.fluxIsOpen, let flux = Warmth.fluxApp {
            menu.addItem(ActionItem("Switch From f.lux to Dusk") { flux.terminate() })   // Dusk takes over as soon as it quits
        } else {
            if warmth.enabled, warmth.pausedUntil == nil {
                slider("Warmth", warmth.kelvin, Warmth.range, { $0 < 3000 ? "flame" : $0 < 5500 ? "sunset" : "sun.max" }, { "\(Int(($0 / 50).rounded()) * 50)K" }) { [weak self] in self?.warmth.set($0) }
            }
            menu.addItem(ActionItem("Warm in the Evening", on: warmth.enabled) { [weak self] in self?.warmth.enabled.toggle() })
            if warmth.enabled { menu.addItem(ActionItem("Pause for an Hour", on: warmth.pausedUntil != nil) { [weak self] in self?.warmth.togglePause() }) }
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Night Shift", on: Tint.nightShift, shortcut: "⌃⌘7") { Tint.nightShift.toggle() })
        if Tint.trueToneSupported { menu.addItem(ActionItem("True Tone", on: Tint.trueTone, shortcut: "⌃⌘8") { Tint.trueTone.toggle() }) }
        menu.addItem(.separator())

        let options = NSMenu()
        let login = SMAppService.mainApp
        options.addItem(ActionItem("Open at Login", on: login.status == .enabled) {
            do { login.status == .enabled ? try login.unregister() : try login.register() } catch { NSAlert(error: error).runModal() }
        })
        options.addItem(ActionItem("Global Shortcuts", on: !Settings.shortcutsOff) { [weak self] in Settings.shortcutsOff.toggle(); self?.registerShortcuts() })
        options.addItem(ActionItem("Dusk Handles Brightness Keys", on: Settings.keysBelowZero) { [weak self] in
            Settings.keysBelowZero.toggle()
            if Settings.keysBelowZero { AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
            self?.syncBrightnessKeys()
        })
        if Settings.keysBelowZero { options.addItem(ActionItem("Show Volume in the Same Pop-Up", on: !Settings.volumeOff) { Settings.volumeOff.toggle() }) }
        let wake = NSMenu(), wakeItem = NSMenuItem(title: "Wake Time", action: nil, keyEquivalent: "")
        for half in 8...24 {
            let m = Double(half * 30), h = half / 2
            wake.addItem(ActionItem("\((h + 11) % 12 + 1):\(half % 2 == 0 ? "00" : "30") \(h < 12 ? "AM" : "PM")", on: warmth.wake == m) { [weak self] in self?.warmth.wake = m })
        }
        wakeItem.submenu = wake
        options.addItem(wakeItem)
        let item = NSMenuItem(title: "Options", action: nil, keyEquivalent: "")
        item.submenu = options
        menu.addItem(item)
        menu.addItem(ActionItem("Quit Dusk") { NSApp.terminate(nil) })
    }
}
