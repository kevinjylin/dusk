import AppKit
import Metal

/// A display-local backdrop lets dimming and contrast coexist with a separate warmth owner.
final class ScreenEffect {
    private let backdrop: CALayer
    private let filter: NSObject
    private let window: NSWindow
    private var metal: CAMetalLayer?

    init?(_ window: NSWindow, edr: Bool) {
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
        if edr {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            let layer = CAMetalLayer()
            layer.device = device
            layer.pixelFormat = .rgba16Float
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
            layer.wantsExtendedDynamicRangeContent = true
            layer.isOpaque = false
            layer.frame = view.bounds
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            root.addSublayer(layer)
            guard let drawable = layer.nextDrawable(), let buffer = device.makeCommandQueue()?.makeCommandBuffer() else { return nil }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            encoder.endEncoding()
            buffer.present(drawable)
            buffer.commit()
            metal = layer
        }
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

    // Invert luminance before dropping green and blue so text in either colour stays legible.
    static let darkroomMatrix: [Float] = [-0.213,-0.715,-0.072,0,1, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,1,0]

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

final class KeyboardLight {
    private let client = KeyboardBrightnessClient()
    private var saved: [UInt64: Float] = [:]

    func dim() {
        for number in client.copyKeyboardBacklightIDs() ?? [] {
            let id = number.uint64Value
            guard client.isKeyboardBuilt(in: id) else { continue }
            let old = client.brightness(forKeyboard: id)
            if old > 0, old <= 1, client.setBrightness(0, forKeyboard: id) { saved[id] = old }
        }
    }
    func restore() {
        for (id, value) in saved where client.brightness(forKeyboard: id) == 0 {
            _ = client.setBrightness(value, forKeyboard: id)
        }
        saved.removeAll()
    }
}
