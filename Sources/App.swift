import AppKit
import Carbon.HIToolbox
import ServiceManagement

enum Settings {
    private static let d = UserDefaults.standard
    static var shortcutsOff: Bool { get { d.bool(forKey: "shortcutsOff") } set { d.set(newValue, forKey: "shortcutsOff") } }
    static var keysBelowZero: Bool { get { d.bool(forKey: "keysBelowZero") } set { d.set(newValue, forKey: "keysBelowZero") } }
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
        var lit = 0.0
        override func draw(_ dirty: NSRect) {
            let ink = NSColor.white, pitch = bounds.width / 16
            NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).addClip()
            for i in 0..<16 {
                var r = NSRect(x: Double(i) * pitch, y: 0, width: pitch, height: bounds.height)
                if i > 0 { r.origin.x += 1; r.size.width -= 1 }   // each gap opens a segment, as in macOS
                ink.withAlphaComponent(0.25).setFill(); r.fill()
                r.size.width = min(r.width, max(0, lit * pitch - r.minX))
                ink.setFill(); r.fill()
            }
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
    private var panel: NSPanel?, hide: DispatchWorkItem?, wasBelow = false, leaving = false, symbol = "", stage = NSView()
    private let label = NSTextField(labelWithString: ""), icon = NSImageView(), bar = Bar()

    func show(_ text: String, symbol: String, on screen: NSScreen?) {
        label.stringValue = text
        present(symbol, showsBar: false, on: screen)
    }

    func show(brightness d: Display) {
        // Above zero this is macOS's display. Below zero the sun becomes a moon and a second set of 16 empties as it gets darker.
        let below = d.level < 0, notch = Display.notch(d.level)
        if panel != nil, below != wasBelow {
            let t = CATransition()
            t.type = .fade; t.duration = 0.2
            bar.layer?.add(t, forKey: "swap")
        }
        wasBelow = below
        bar.lit = below ? Display.notchesBelow + notch : notch + 1
        bar.needsDisplay = true
        present(below ? "moon.fill" : "sun.min.fill", showsBar: true, on: d.screen)
    }

    private func present(_ name: String, showsBar: Bool, on screen: NSScreen?) {
        guard let screen else { return }
        let fresh = panel == nil, p = panel ?? makePanel()
        panel = p
        if fresh || name != symbol, let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            // The moon is solid while the sun is mostly dots, so it needs to be smaller to look the same size.
            .withSymbolConfiguration(.init(pointSize: name == "moon.fill" ? 20.5 : 25.5, weight: .medium)) {
            if fresh { icon.image = image } else { icon.setSymbolImage(image, contentTransition: .replace) }
            symbol = name
        }
        bar.isHidden = !showsBar; label.isHidden = showsBar
        if fresh {
            let x = controlCenter.midX(on: screen).map { min(($0 - Self.size.width / 2).rounded(), screen.frame.maxX - Self.size.width) }
            p.setFrameOrigin(NSPoint(x: x ?? screen.frame.maxX - Self.size.width - 13, y: screen.visibleFrame.maxY - Self.size.height + 1))
        }
        p.orderFrontRegardless()
        if fresh || leaving { animate(in: true) }
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            animate(in: false)
            let close = DispatchWorkItem { [weak self] in self?.panel?.close(); self?.panel = nil; self?.leaving = false }
            hide = close
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: close)
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// macOS's motion: springs in from 90% size, hanging from its top edge, and leaves the same way. Fading lags the growth on the way in and leads it on the way out.
    private func animate(in showing: Bool) {
        guard let layer = stage.layer else { return }
        let small = CGAffineTransform(translationX: Self.pill.midX, y: Self.pill.maxY).scaledBy(x: 0.9, y: 0.9).translatedBy(x: -Self.pill.midX, y: -Self.pill.maxY)
        let hidden = CATransform3DMakeAffineTransform(small), now = leaving || !showing ? layer.presentation() : nil
        func spring(_ key: String, _ from: Any, _ to: Any, _ time: Double) {
            let a = CASpringAnimation(perceptualDuration: time, bounce: 0)
            a.keyPath = key; a.fromValue = from; a.toValue = to
            a.duration = a.settlingDuration
            a.fillMode = .both; a.isRemovedOnCompletion = showing
            layer.add(a, forKey: key)
        }
        spring("transform", NSValue(caTransform3D: now?.transform ?? (showing ? hidden : CATransform3DIdentity)), NSValue(caTransform3D: showing ? CATransform3DIdentity : hidden), 0.4)
        spring("opacity", now?.opacity ?? (showing ? 0 : 1), showing ? 1 : 0, showing ? 0.5 : 0.3)
        leaving = !showing
    }

    private func makePanel() -> NSPanel {
        let frame = NSRect(origin: .zero, size: Self.size), pill = Self.pill
        let p = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.isOpaque = false; p.backgroundColor = .clear; p.ignoresMouseEvents = true; p.hasShadow = false
        p.level = NSWindow.Level(2005)   // the level macOS uses for its own
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let content = NSView(frame: NSRect(origin: .zero, size: pill.size)), root = NSView(frame: frame)
        stage = NSView(frame: frame)
        stage.wantsLayer = true
        stage.layer?.anchorPoint = .zero   // so the motion can be measured from the corner
        root.addSubview(stage)
        icon.frame = NSRect(x: 20, y: 17.5, width: 32, height: 32)
        bar.frame = NSRect(x: 62, y: 31, width: 214, height: 4)
        label.font = .systemFont(ofSize: 15, weight: .medium); label.textColor = .white
        icon.contentTintColor = .white
        bar.wantsLayer = true
        label.frame = NSRect(x: 62, y: 23, width: 214, height: 20)
        [icon, bar, label].forEach(content.addSubview)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: pill)
            glass.cornerRadius = pill.height / 2
            if glass.responds(to: NSSelectorFromString("set_variant:")) { glass.setValue(Self.systemGlass, forKey: "_variant") }
            glass.contentView = content
            stage.addSubview(glass)
        } else {
            let blur = NSVisualEffectView(frame: pill)
            blur.appearance = NSAppearance(named: .darkAqua)
            blur.material = .hudWindow; blur.state = .active; blur.wantsLayer = true; blur.layer?.cornerRadius = pill.height / 2
            blur.addSubview(content)
            stage.addSubview(blur)
        }
        p.contentView = root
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
