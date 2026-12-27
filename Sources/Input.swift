import AppKit
import Carbon.HIToolbox

/// Global shortcuts through Carbon: no permission prompt, and nothing runs until one is pressed.
final class HotKeys {
    struct Key { let code: Int, mods: Int, repeats: Bool, action: () -> Void }
    private var keys: [UInt32: Key] = [:]
    private var refs: [EventHotKeyRef] = []
    private var timer: Timer?
    private var handler: EventHandlerRef?
    private(set) var failedIndices = Set<Int>()

    init() {
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<HotKeys>.fromOpaque(context!).takeUnretainedValue().handle(id.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        timer?.invalidate()
        refs.forEach { UnregisterEventHotKey($0) }
        if let handler { RemoveEventHandler(handler) }
    }

    func set(_ list: [Key]) {
        timer?.invalidate()
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; keys = [:]; failedIndices.removeAll()
        for (i, key) in list.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4455534B, id: UInt32(i))
            if RegisterEventHotKey(UInt32(key.code), UInt32(key.mods), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref); keys[UInt32(i)] = key
            } else { failedIndices.insert(i) }
        }
    }

    private func handle(_ id: UInt32, pressed: Bool) {
        timer?.invalidate(); timer = nil
        guard pressed, let key = keys[id] else { return }
        key.action()
        guard key.repeats else { return }
        var left = 80   // backstop in case the release event never arrives
        let t = Timer(fire: Date() + 0.35, interval: 0.06, repeats: true) { t in
            key.action(); left -= 1
            if left == 0 { t.invalidate() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

/// Receives the brightness keys before macOS does. What macOS can show is sent on to it, so its own pop-up appears; the
/// rest stays here. Needs Accessibility permission. Subscribes to media-key events only, never to ordinary typing.
final class BrightnessKeys {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var brightness: (_ direction: Double, _ fine: Bool, _ repeated: Bool) -> Void = { _, _, _ in }
    /// Volume always stays with macOS. This only says that its pop-up is about to appear.
    var volume: () -> Void = {}
    private var lastStep = 0.0
    private var ours = false   // a key's release must go wherever its press went
    private static let mark: Int64 = 0x4455534B
    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << 14, callback: { _, type, event, context in
            let me = Unmanaged<BrightnessKeys>.fromOpaque(context!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if type.rawValue == 14, me.consumes(event) { return nil }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil; source = nil
    }

    private func consumes(_ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != Self.mark, let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8 else { return false }
        let code = (e.data1 >> 16) & 0xFFFF, down = (e.data1 >> 8) & 0xFF == 0x0A, held = e.data1 & 1 == 1
        let mods = e.modifierFlags.intersection([.option, .shift, .control, .command]), plain = mods.isEmpty || mods == [.option, .shift]   // e.g. option opens Settings
        if [0, 1, 7].contains(code) {   // volume up, volume down, mute
            if down, plain { volume() }
            return false
        }
        guard code == 2 || code == 3 else { return false }   // brightness up, brightness down
        guard down else { return ours }
        ours = plain
        guard plain else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if held, now - lastStep < 0.055 { return true }   // keep an even, controllable pace
        lastStep = now
        brightness(code == 2 ? 1 : -1, !mods.isEmpty, held)
        return true
    }

    /// Presses a brightness key for macOS. Always a single press, never a held one, so every step is one Dusk has counted.
    func pressForMacOS(_ direction: Double, fine: Bool) {
        for state in [0xA, 0xB] {
            let flags = NSEvent.ModifierFlags(rawValue: UInt(state << 8)).union(fine ? [.option, .shift] : [])
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: (direction > 0 ? 2 : 3) << 16 | state << 8, data2: -1)?.cgEvent
            e?.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            e?.post(tap: .cghidEventTap)
        }
    }
}
