import AppKit

/// A display-local backdrop lets dimming and contrast coexist with a separate warmth owner.
final class ScreenEffect {
    private let backdrop: CALayer
    private let filter: NSObject
    private let window: NSWindow

    init?(_ window: NSWindow) {
        guard let kind = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              let matrix = CAFilter.filter(withType: "colorMatrix") as? NSObject,
              let view = window.contentView else { return nil }
        self.window = window
        filter = matrix
        backdrop = kind.init()
        window.isOpaque = false
        window.backgroundColor = .clear
        view.wantsLayer = true
        guard let root = view.layer else { return nil }
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        backdrop.setValue(true, forKey: "windowServerAware")
        root.addSublayer(backdrop)
        update(gain: 1)
    }

    func update(gain: Double, contrast: Double = 1) {
        let v = Float(gain * contrast), b = Float(gain * (1 - contrast) / 2)
        setMatrix([v,0,0,0,b, 0,v,0,0,b, 0,0,v,0,b, 0,0,0,1,0])
    }

    func setMatrix(_ matrix: [Float]) {
        let value = matrix.withUnsafeBytes { NSValue(bytes: $0.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}") }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        filter.setValue(value, forKey: "inputColorMatrix")
        backdrop.filters = [filter]
        CATransaction.commit()
    }
    func close() { window.close() }
}

struct CommandSequence {
    private var count = 0
    private var last = -10.0
    mutating func press(at time: Double) -> Bool {
        count = time - last <= 0.75 ? count + 1 : 1
        last = time
        if count < 8 { return false }
        count = 0
        return true
    }
}
