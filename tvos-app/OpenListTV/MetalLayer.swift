import QuartzCore
import UIKit

final class MetalLayer: CAMetalLayer {
    // Workaround for MoltenVK setting drawableSize to 1x1 during presentation.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }
}
