import QuartzCore
import UIKit

final class MetalLayer: CAMetalLayer {
    override init() {
        super.init()
        configureDefaults()
    }

    override init(layer: Any) {
        super.init(layer: layer)
        configureDefaults()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDefaults()
    }

    private func configureDefaults() {
        isOpaque = true
        framebufferOnly = true
        presentsWithTransaction = false
        backgroundColor = UIColor.black.cgColor
    }

    // Workaround for MoltenVK setting drawableSize to 1x1 or invalid zero/NaN during transitions.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            guard newValue.width.isFinite && newValue.height.isFinite else { return }
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    // Ensure EDR/HDR mode changes happen on the main thread.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.sync {
                    super.wantsExtendedDynamicRangeContent = newValue
                }
            }
        }
    }
}
