import AppKit
import AudioToolbox
import Carbon.HIToolbox

/// Global shortcuts through Carbon: no permission prompt, and nothing runs until one is pressed.
final class HotKeys {
    struct Key { let code: Int, mods: Int, repeats: Bool, action: () -> Void }
    private var keys: [UInt32: Key] = [:]
    private var refs: [EventHotKeyRef] = []
    private var timer: Timer?
    private(set) var failures = 0

    init() {
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<HotKeys>.fromOpaque(context!).takeUnretainedValue().handle(id.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func set(_ list: [Key]) {
        timer?.invalidate()
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; keys = [:]; failures = 0
        for (i, key) in list.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4455534B, id: UInt32(i))
            if RegisterEventHotKey(UInt32(key.code), UInt32(key.mods), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref); keys[UInt32(i)] = key
            } else { failures += 1 }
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

/// Takes over the brightness keys so one app owns the whole range. Sharing them with macOS does not work: it fades
/// gradually, so mid-hold readings are stale and it ends up switching the backlight off. Needs Accessibility permission.
/// Subscribes to media-key events only, never to ordinary typing.
final class BrightnessKeys {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Returns true when the press was handled here and macOS should not see it.
    var handler: (_ direction: Double, _ fine: Bool) -> Bool = { _, _ in false }
    enum VolumeKey { case up, down, mute }
    /// macOS keeps one pop-up and swaps its contents. Dusk can only do the same if it shows both brightness and volume.
    var volume: (_ key: VolumeKey, _ fine: Bool) -> Bool = { _, _ in false }
    private var lastStep = 0.0
    private var swallowing = false, lastCode = -1   // a key's release must go wherever its press went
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
        guard let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8 else { return false }
        let code = (e.data1 >> 16) & 0xFFFF, down = (e.data1 >> 8) & 0xFF == 0x0A
        let volumeKeys = [0: VolumeKey.up, 1: .down, 7: .mute]
        guard code == 2 || code == 3 || volumeKeys[code] != nil else { return false }   // brightness up, brightness down
        if code != lastCode { swallowing = false; lastCode = code }
        guard down else { return swallowing }
        let mods = e.modifierFlags.intersection([.option, .shift, .control, .command]), now = ProcessInfo.processInfo.systemUptime
        guard mods.isEmpty || mods == [.option, .shift] else { swallowing = false; return false }   // e.g. option opens Display settings
        if e.data1 & 1 == 1, swallowing, now - lastStep < 0.055 { return true }   // held: keep an even, controllable pace
        lastStep = now
        if let key = volumeKeys[code] {
            if key == .mute, e.data1 & 1 == 1 { return swallowing }   // holding mute must not flicker it
            swallowing = volume(key, !mods.isEmpty)
        } else { swallowing = handler(code == 2 ? 1 : -1, !mods.isEmpty) }
        return swallowing
    }
}

/// The Mac's own speakers. Volume on anything else keeps going through macOS, which knows about each kind of device.
struct Speaker {
    private let id: AudioObjectID

    static var builtIn: Speaker? {
        // Someone who has macOS play a sound with each press keeps macOS's version.
        guard !UserDefaults.standard.bool(forKey: "com.apple.sound.beep.feedback") else { return nil }
        guard let id: AudioObjectID = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0),
              let kind: UInt32 = get(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, 0), kind == kAudioDeviceTransportTypeBuiltIn,
              settable(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume), settable(id, kAudioDevicePropertyMute) else { return nil }
        return Speaker(id: id)
    }

    var volume: Double {
        get { Double(Self.get(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, Float32(0)) ?? 0) }
        nonmutating set { Self.set(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(min(1, max(0, newValue)))) }
    }
    var muted: Bool {
        get { Self.get(id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, UInt32(0)) == 1 }
        nonmutating set { Self.set(id, kAudioDevicePropertyMute, UInt32(newValue ? 1 : 0)) }
    }

    private static func address(_ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        .init(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ empty: T) -> T? {
        var a = address(what, scope), value = empty, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func set<T: BitwiseCopyable>(_ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ value: T) {
        var a = address(what, kAudioObjectPropertyScopeOutput), v = value
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }
    private static func settable(_ id: AudioObjectID, _ what: AudioObjectPropertySelector) -> Bool {
        var a = address(what, kAudioObjectPropertyScopeOutput), yes: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &a, &yes) == noErr && yes.boolValue
    }
}
