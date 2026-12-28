import Foundation
import IOKit

/// DDC/CI (VESA standard) over the Apple Silicon display I2C channel.
enum VCP: UInt8 { case brightness = 0x10, contrast = 0x12, volume = 0x62 }

enum DDCPacket {
    static func set(_ code: UInt8, _ value: UInt16) -> [UInt8] {
        let body: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)]
        return body + [body.reduce(0x6E ^ 0x51, ^)]
    }
    static func get(_ code: UInt8) -> [UInt8] {
        let body: [UInt8] = [0x82, 0x01, code]
        // Apple Silicon omits the 0x51 source address from the checksum of read requests.
        return body + [body.reduce(0x6E, ^)]
    }
    static func parse(_ r: [UInt8], _ code: UInt8) -> (current: UInt16, max: UInt16)? {
        guard r.count == 11, r[..<10].reduce(0x50, ^) == r[10], r[2] == 0x02, r[3] == 0, r[4] == code else { return nil }
        let max = UInt16(r[6]) << 8 | UInt16(r[7])
        return max > 0 ? (UInt16(r[8]) << 8 | UInt16(r[9]), max) : nil
    }
}

final class DDC {
    private let service: CFTypeRef
    private let queue = DispatchQueue(label: "dusk.ddc", qos: .userInitiated)
    // Only touched on `queue`.
    private var maxima: [UInt8: UInt16] = [:]
    // Guarded by `lock`: the newest unsent value per control, so a slider drag never builds a backlog.
    private var pending: [UInt8: Double] = [:]
    private var flushing = false
    private let lock = NSLock()

    init(service: CFTypeRef) { self.service = service }

    func read(_ code: VCP, _ done: @escaping (Double?) -> Void) {
        queue.async { [self] in
            var result: Double?
            for _ in 0..<4 where result == nil {
                var request = DDCPacket.get(code.rawValue), reply = [UInt8](repeating: 0, count: 11)
                usleep(10_000)
                guard IOAVServiceWriteI2C(service, 0x37, 0x51, &request, UInt32(request.count)) == 0 else { continue }
                usleep(50_000)
                guard IOAVServiceReadI2C(service, 0x37, 0, &reply, 11) == 0,
                      let v = DDCPacket.parse(reply, code.rawValue) else { continue }
                maxima[code.rawValue] = v.max
                result = min(1, Double(v.current) / Double(v.max))
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    func write(_ code: VCP, _ fraction: Double) {
        lock.lock(); defer { lock.unlock() }
        pending[code.rawValue] = fraction
        guard !flushing else { return }
        flushing = true
        queue.async { [self] in flush() }
    }

    /// Waits for writes still on their way, but not for long: a monitor may never answer.
    func finish() {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        _ = done.wait(timeout: .now() + 1)
    }

    private func flush() {
        while true {
            lock.lock()
            guard let (code, fraction) = pending.popFirst() else { flushing = false; lock.unlock(); return }
            lock.unlock()
            let raw = UInt16((fraction * Double(maxima[code] ?? 100)).rounded())
            var packet = DDCPacket.set(code, raw)
            var delivered = false
            for _ in 0..<2 {   // monitors routinely drop a single write
                usleep(10_000)
                if IOAVServiceWriteI2C(service, 0x37, 0x51, &packet, UInt32(packet.count)) == 0 {
                    delivered = true
                }
            }
            if !delivered { NSLog("Dusk: both DDC writes failed for control 0x%02x", Int(code)) }
        }
    }

    /// Finds external I2C channels, keyed by the registry path of the framebuffer that owns each one.
    static func services() -> [(path: String, service: CFTypeRef)] {
        var iterator = io_iterator_t(), found: [(String, CFTypeRef)] = [], path = ""
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == 0 else { return [] }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var raw = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &raw)
            let name = String(cString: raw)
            if name == "AppleCLCD2" || name == "IOMobileFramebufferShim" {
                path = IORegistryEntryCopyPath(entry, kIOServicePlane)?.takeRetainedValue() as String? ?? ""
            } else if name == "DCPAVServiceProxy",
                      IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?.takeRetainedValue() as? String == "External",
                      let s = IOAVServiceCreateWithService(nil, entry) {
                found.append((path, s))
            }
        }
        return found
    }
}
