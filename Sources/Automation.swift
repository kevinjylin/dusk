import AppKit

struct LightRule: Codable, Equatable {
    var brightness: Double
    var contrast: Double?
    func resolve(_ c: Double?) -> (Double, Double?) {
        let b = brightness
        let adjusted = contrast.flatMap { value in c.map { _ in min(1, max(0, value)) } }
        return (max(Display.darkestLit, min(1, b)), adjusted)
    }
}

enum LightMode: String, Codable, CaseIterable { case manual = "Manual", sync = "Sync" }

struct LightSettings: Codable {
    var mode = LightMode.manual
    var source: String?
}

extension Display {
    var identity: String { CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? String(id) }
}

final class Automation: ObservableObject {
    private static let key = "lightSettings.v1"
    @Published var settings = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(LightSettings.self, from: $0) } ?? LightSettings() {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.key)
            refresh()
        }
    }
    var screens: () -> [Display] = { [] }
    private var timer: Timer?
    private var saved: [ObjectIdentifier: (Double, Double?)] = [:]
    private var manualUntil: [CGDirectDisplayID: TimeInterval] = [:]

    func manualStep(_ display: Display) {
        if settings.mode == .sync { manualUntil[display.id] = ProcessInfo.processInfo.systemUptime + 1 }
    }

    func sourceChanged(_ id: CGDirectDisplayID) {
        guard settings.mode == .sync, source?.id == id else { return }
        tick()
    }
    var source: Display? {
        let list = screens()
        return list.first { $0.identity == settings.source } ?? list.first { CGDisplayIsBuiltin($0.id) != 0 } ?? list.first
    }

    func refresh() {
        timer?.invalidate()
        timer = nil
        topology()
        tick()
        if settings.mode != .manual || !saved.isEmpty {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        }
    }

    func topology() {
        let list = screens()
        saved = saved.filter { key, _ in list.contains { ObjectIdentifier($0) == key } }
    }

    func tick() {
        if settings.mode == .manual && saved.isEmpty {
            timer?.invalidate(); timer = nil
        }
        let reference = settings.mode == .sync ? source : nil
        for d in screens() where !d.isBlackedOut && !d.isFaceLit && d.dim < 1 {
            if reference != nil, let deadline = manualUntil[d.id], deadline > ProcessInfo.processInfo.systemUptime { continue }
            let key = ObjectIdentifier(d)
            var base: LightRule?
            if let ref = reference, ref !== d, !ref.isBlackedOut, !ref.isFaceLit {
                let origin = saved[ObjectIdentifier(ref)] ?? (ref.level, ref.contrast)
                base = LightRule(brightness: max(Display.darkestLit, origin.0), contrast: origin.1)
            }
            var old = saved[key] ?? (d.level, d.contrast)
            if old.1 == nil { old.1 = d.contrast }
            guard let base else {
                if saved.removeValue(forKey: key) != nil { apply(old, to: d) }
                continue
            }
            saved[key] = old
            var result = base.resolve(old.1)
            result.1 = result.1 ?? old.1
            apply(result, to: d)
        }
    }

    private func apply(_ value: (Double, Double?), to d: Display) {
        let level = min(d.maxLevel, value.0)
        if abs(d.level - level) > 0.004 { d.glide(to: level) }
        if let c = value.1, let current = d.contrast, abs(current - c) > 0.004 { d.setContrast(c) }
    }

    func stop() {
        timer?.invalidate()
        for d in screens() {
            if let old = saved[ObjectIdentifier(d)] {
                d.endFaceLight(); d.endBlackOut(); d.level = old.0
                if let c = old.1 { d.setContrast(c) }
            }
        }
    }
}
