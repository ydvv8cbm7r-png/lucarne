import AppKit
import Combine
import SwiftUI

// Ce qui bouge sans arrêt (barres, disque, lueur) est confié au moteur graphique de macOS :
// il anime des calques déjà dessinés, au lieu de tout redessiner dans l'app à chaque image.

/// Une vue de calques, posée du haut vers le bas comme SwiftUI, et transparente aux clics.
@MainActor
class LayerView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        arrange()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        arrange()
    }

    var pixels: CGFloat { window?.backingScaleFactor ?? 2 }

    func arrange() {}

    /// Sans l'animation que macOS ajoute à tout changement de calque.
    static func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

// MARK: Les barres

/// Les barres du spectre. `mirrored` : les graves au milieu, les aigus vers les bords.
struct BarsLayer: NSViewRepresentable {
    let meter: LevelMeter
    let tint: RGB
    let width: CGFloat
    let spacing: CGFloat
    let mirrored: Bool

    func makeNSView(context: Context) -> BarsView { BarsView(meter: meter) }

    func updateNSView(_ view: BarsView, context: Context) {
        view.set(tint: tint, width: width, spacing: spacing, mirrored: mirrored)
    }
}

final class BarsView: LayerView {
    private let meter: LevelMeter
    private var bars: [CAGradientLayer] = []
    private var link: AnyCancellable?
    private var tint = RGB(r: 1, g: 1, b: 1)
    private var wide: CGFloat = 2, gap: CGFloat = 2
    private var mirrored = false
    private var levels: [Float] = []

    init(meter: LevelMeter) {
        self.meter = meter
        super.init(frame: .zero)
        levels = meter.bars
        link = meter.$bars.sink { [weak self] found in
            MainActor.assumeIsolated { self?.move(found) }
        }
    }

    required init?(coder: NSCoder) { nil }

    func set(tint: RGB, width: CGFloat, spacing: CGFloat, mirrored: Bool) {
        (self.tint, wide, gap, self.mirrored) = (tint, width, spacing, mirrored)
        arrange()
    }

    private var shown: [Float] { mirrored ? levels.reversed() + levels.dropFirst() : levels }

    override func arrange() {
        Self.still {
            let count = shown.count
            while bars.count < count {
                let made = CAGradientLayer()
                made.startPoint = CGPoint(x: 0.5, y: 0)
                made.endPoint = CGPoint(x: 0.5, y: 1)
                layer?.addSublayer(made)
                bars.append(made)
            }
            while bars.count > count { bars.removeLast().removeFromSuperlayer() }
            let light = tint.lighter(0.4)
            let colors = [CGColor(srgbRed: light.r, green: light.g, blue: light.b, alpha: 1),
                          CGColor(srgbRed: tint.r, green: tint.g, blue: tint.b, alpha: 1)]
            for (index, bar) in bars.enumerated() {
                bar.colors = colors
                bar.cornerRadius = wide / 2
                bar.contentsScale = pixels
                bar.position = CGPoint(x: CGFloat(index) * (wide + gap) + wide / 2, y: bounds.midY)
            }
            stretch()
        }
    }

    private func stretch() {
        for (bar, level) in zip(bars, shown) {
            bar.bounds = CGRect(x: 0, y: 0, width: wide, height: max(wide, bounds.height * CGFloat(min(1, max(0, level)))))
        }
    }

    private func move(_ found: [Float]) {
        levels = found
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        // À cadence réduite, macOS fait glisser les barres d'une valeur à l'autre : elles restent fluides.
        CATransaction.begin()
        if let cap = meter.clock.cap {
            CATransaction.setAnimationDuration(1 / Double(cap))
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        } else {
            CATransaction.setDisableActions(true)
        }
        stretch()
        CATransaction.commit()
    }
}

// MARK: La lueur

/// Le bord de l'encoche, éclairé au rythme des graves.
struct GlowLayer: NSViewRepresentable, Animatable {
    let meter: LevelMeter
    let tint: RGB
    var shape: NotchShape

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func makeNSView(context: Context) -> GlowView { GlowView(meter: meter) }
    func updateNSView(_ view: GlowView, context: Context) { view.set(tint: tint, shape: shape) }
}

final class GlowView: LayerView {
    private let meter: LevelMeter
    private var link: AnyCancellable?
    // Quatre traits de plus en plus larges et pâles : une lueur, sans flou, qui coûte cher.
    private let strokes = [20, 12, 6, 3].map { (width: Int) -> CAShapeLayer in
        let made = CAShapeLayer()
        made.lineWidth = CGFloat(width)
        made.fillColor = nil
        made.opacity = 0
        return made
    }
    private var tint = RGB(r: 1, g: 1, b: 1)
    private var shape = NotchShape(top: 0, bottom: 0, closed: false)

    init(meter: LevelMeter) {
        self.meter = meter
        super.init(frame: .zero)
        strokes.forEach { layer?.addSublayer($0) }
        link = meter.$bars.sink { [weak self] found in
            MainActor.assumeIsolated { self?.beat(found) }
        }
    }

    required init?(coder: NSCoder) { nil }

    func set(tint: RGB, shape: NotchShape) {
        self.tint = tint
        self.shape = NotchShape(top: shape.top, bottom: shape.bottom, closed: false)
        arrange()
    }

    override func arrange() {
        let path = shape.path(in: bounds).cgPath, color = tint.lighter(0.1)
        Self.still {
            for stroke in strokes {
                stroke.frame = bounds
                stroke.path = path
                stroke.contentsScale = pixels
                stroke.strokeColor = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
            }
        }
        beat(meter.bars)
    }

    private func beat(_ bars: [Float]) {
        let low = bars.prefix(2).reduce(0, +) / 2
        let force = Float(pow(Double(low), 1.5))     // les temps forts se détachent du reste
        CATransaction.begin()
        CATransaction.setAnimationDuration(1 / Double(meter.clock.cap ?? 60))
        for (stroke, wanted) in zip(strokes, [0.14 * force, 0.03 + 0.18 * force, 0.07 + 0.22 * force, 0.2 + 0.55 * force]) {
            stroke.opacity = wanted
        }
        CATransaction.commit()
    }
}

// MARK: Le disque

/// Une image ronde qui tourne comme la platine le demande, élan et freinage compris.
struct DiscLayer: NSViewRepresentable {
    let image: CGImage?
    let platter: Platter
    let moving: Bool
    let rate: Int?

    func makeNSView(context: Context) -> DiscView { DiscView(frame: .zero) }

    func updateNSView(_ view: DiscView, context: Context) {
        view.set(image: image, platter: platter, moving: moving, rate: rate)
    }
}

final class DiscView: LayerView {
    private let disc = CALayer()
    private var platter = Platter()
    private var moving = false
    private var rate: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(disc)
    }

    required init?(coder: NSCoder) { nil }

    func set(image: CGImage?, platter: Platter, moving: Bool, rate: Int?) {
        Self.still { disc.contents = image }
        guard platter != self.platter || moving != self.moving || rate != self.rate || (moving && disc.animationKeys() == nil) else { return }
        (self.platter, self.moving, self.rate) = (platter, moving, rate)
        turn()
    }

    override func arrange() {
        Self.still {
            disc.bounds = bounds
            disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
            disc.contentsGravity = .resizeAspect
        }
    }

    /// Une vue retirée de l'écran perd ses animations.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { turn() }
    }

    private func turn() {
        disc.removeAllAnimations()
        let now = Date().timeIntervalSinceReferenceDate
        func radians(_ time: Double) -> Double { platter.angle(at: time) * .pi / 180 }
        Self.still { disc.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(radians(now + (platter.spinning ? 0 : 3))))) }
        guard moving, window != nil else { return }
        // Le départ (ou l'arrêt) avec son élan, puis des tours réguliers, sans fin.
        let launch = 2.5
        let ease = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        ease.values = (0...50).map { radians(now + launch * Double($0) / 50) }
        ease.duration = launch
        ease.calculationMode = .linear
        pace(ease)
        disc.add(ease, forKey: "élan")
        guard platter.spinning else { return }
        let from = radians(now + launch)
        let steady = CABasicAnimation(keyPath: "transform.rotation.z")
        steady.fromValue = from
        steady.toValue = from + 2 * Double.pi
        steady.duration = 360 / Platter.speed
        steady.repeatCount = .infinity
        steady.beginTime = disc.convertTime(CACurrentMediaTime(), from: nil) + launch
        pace(steady)
        disc.add(steady, forKey: "tours")
    }

    private func pace(_ animation: CAAnimation) {
        guard let rate = rate else { return }
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(rate, 24)), maximum: Float(max(rate, 30)), preferred: Float(max(rate, 24)))
    }
}

/// Le dessin du disque, fait une fois par pochette.
@MainActor
final class DiscPress {
    static let shared = DiscPress()
    private var made: [String: CGImage] = [:]
    private var order: [String] = []

    func image(_ key: String, _ draw: () -> some View) -> CGImage? {
        if let found = made[key] { return found }
        let press = ImageRenderer(content: draw())
        press.scale = 3
        guard let image = press.cgImage else { return nil }
        made[key] = image
        order.append(key)
        if order.count > 12 { made[order.removeFirst()] = nil }
        return image
    }
}
