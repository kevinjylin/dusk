import AppKit

/// Displays that exist only here. The system calls below are linked in place of macOS's own, so `Display` and `DDC` run
/// unchanged while no real backlight, colour table or monitor can be reached.
enum Fake {
    static let builtin: CGDirectDisplayID = 0xD05C0001, monitor: CGDirectDisplayID = 0xD05C0002, plain: CGDirectDisplayID = 0xD05C0003
    static let ramp: [Float] = (0..<256).map { Float($0) / 255 }

    private static let lock = NSLock()
    private static var _backlight: Float = 0.5
    private static var _table = [ramp, ramp, ramp]
    private static var _controls: [UInt8: UInt8] = [:]
    private static var asked: UInt8 = 0
    private static func locked<T>(_ run: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return run() }

    /// The built-in display's backlight, 0 to 1.
    static var backlight: Float { get { locked { _backlight } } set { locked { _backlight = newValue } } }
    /// The colour table now installed, on whichever fake display wrote it last.
    static var table: [[Float]] { get { locked { _table } } set { locked { _table = newValue } } }
    static func resetTable() { table = [ramp, ramp, ramp] }
    /// What the monitor is set to, out of 100, by control.
    static var controls: [UInt8: UInt8] { get { locked { _controls } } set { locked { _controls = newValue } } }

    static func monitor(brightness: UInt8, contrast: UInt8) -> Display {
        controls = [VCP.brightness.rawValue: brightness, VCP.contrast.rawValue: contrast]
        return Display(id: monitor, name: "Monitor", ddc: DDC(service: "fake" as CFString))
    }

    fileprivate static func receive(_ packet: [UInt8]) {
        locked { if packet[1] == 0x03 { _controls[packet[2]] = packet[4] } else { asked = packet[2] } }
    }
    fileprivate static func reply() -> [UInt8]? {
        locked {
            guard let value = _controls[asked] else { return nil }
            let body: [UInt8] = [0x6E, 0x88, 0x02, 0x00, asked, 0x00, 0x00, 100, 0x00, value]
            return body + [body.reduce(0x50, ^)]
        }
    }

    /// macOS's own version, for the optional test that uses a real display.
    fileprivate static func real<T>(_ name: String, _: T.Type) -> T {
        unsafeBitCast(dlsym(dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY), name)!, to: T.self)
    }
    fileprivate static func owns(_ id: CGDirectDisplayID) -> Bool { id >> 16 == 0xD05C }
}

@_cdecl("DisplayServicesCanChangeBrightness") func fakeCanChange(_ id: CGDirectDisplayID) -> Bool { id == Fake.builtin }
@_cdecl("DisplayServicesGetBrightness") func fakeGet(_ id: CGDirectDisplayID, _ out: UnsafeMutablePointer<Float>) -> Int32 {
    guard id == Fake.builtin else { return -1 }
    out.pointee = Fake.backlight
    return 0
}
@_cdecl("DisplayServicesSetBrightness") func fakeSet(_ id: CGDirectDisplayID, _ value: Float) -> Int32 {
    guard id == Fake.builtin else { return -1 }
    Fake.backlight = value
    return 0
}
@_cdecl("DisplayServicesRegisterForBrightnessChangeNotifications") func fakeRegister(_ id: CGDirectDisplayID, _ tag: UnsafeRawPointer?, _ call: UnsafeRawPointer?) -> Int32 { 0 }
@_cdecl("DisplayServicesUnregisterForBrightnessChangeNotifications") func fakeUnregister(_ id: CGDirectDisplayID, _ tag: UnsafeRawPointer?) -> Int32 { 0 }

@_cdecl("IOAVServiceWriteI2C") func fakeWrite(_ service: AnyObject, _ chip: UInt32, _ address: UInt32, _ bytes: UnsafePointer<UInt8>, _ count: UInt32) -> Int32 {
    Fake.receive(Array(UnsafeBufferPointer(start: bytes, count: Int(count))))
    return 0
}
@_cdecl("IOAVServiceReadI2C") func fakeRead(_ service: AnyObject, _ chip: UInt32, _ offset: UInt32, _ out: UnsafeMutablePointer<UInt8>, _ count: UInt32) -> Int32 {
    guard let reply = Fake.reply(), reply.count == Int(count) else { return -1 }
    out.update(from: reply, count: reply.count)
    return 0
}

private typealias Values = UnsafePointer<Float>
private typealias Room = UnsafeMutablePointer<Float>
@_cdecl("CGDisplayGammaTableCapacity") func fakeCapacity(_ id: CGDirectDisplayID) -> UInt32 {
    if Fake.owns(id) { return UInt32(Fake.ramp.count) }
    return Fake.real("CGDisplayGammaTableCapacity", (@convention(c) (UInt32) -> UInt32).self)(id)
}
@_cdecl("CGSetDisplayTransferByTable") func fakeSetTable(_ id: CGDirectDisplayID, _ count: UInt32, _ r: UnsafePointer<Float>, _ g: UnsafePointer<Float>, _ b: UnsafePointer<Float>) -> Int32 {
    guard Fake.owns(id) else {
        return Fake.real("CGSetDisplayTransferByTable", (@convention(c) (UInt32, UInt32, Values, Values, Values) -> Int32).self)(id, count, r, g, b)
    }
    Fake.table = [r, g, b].map { Array(UnsafeBufferPointer(start: $0, count: Int(count))) }
    return 0
}
@_cdecl("CGGetDisplayTransferByTable") func fakeGetTable(_ id: CGDirectDisplayID, _ capacity: UInt32, _ r: UnsafeMutablePointer<Float>, _ g: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, _ count: UnsafeMutablePointer<UInt32>) -> Int32 {
    guard Fake.owns(id) else {
        return Fake.real("CGGetDisplayTransferByTable", (@convention(c) (UInt32, UInt32, Room, Room, Room, UnsafeMutablePointer<UInt32>) -> Int32).self)(id, capacity, r, g, b, count)
    }
    for (channel, out) in zip(Fake.table, [r, g, b]) { out.update(from: channel, count: channel.count) }
    count.pointee = UInt32(Fake.ramp.count)
    return 0
}
