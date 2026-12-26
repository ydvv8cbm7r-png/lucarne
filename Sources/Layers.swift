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
    private var shown: CGImage?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(disc)
    }

    required init?(coder: NSCoder) { nil }

    func set(image: CGImage?, platter: Platter, moving: Bool, rate: Int?) {
        if image !== shown {
            // La nouvelle pochette se fond dans l'ancienne, sans arrêter le disque.
            if let old = shown, let new = image, window != nil {
                let fade = CABasicAnimation(keyPath: "contents")
                fade.fromValue = old
                fade.toValue = new
                fade.duration = 0.35
                disc.add(fade, forKey: "pochette")
            }
            shown = image
            Self.still { disc.contents = image }
        }
        guard platter != self.platter || moving != self.moving || rate != self.rate || (moving && disc.animation(forKey: "tours") == nil && disc.animation(forKey: "élan") == nil) else { return }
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
        disc.removeAnimation(forKey: "élan")
        disc.removeAnimation(forKey: "tours")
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

/// Le dessin du disque : assez simple pour être fait loin du fil des animations.
enum DiscArt {
    enum Kind: CaseIterable, Hashable {
        case vinyl, vinylSmall, picture, pictureSmall
        init(size: CGFloat, picture: Bool) { self = picture ? (size < 40 ? .pictureSmall : .picture) : (size < 40 ? .vinylSmall : .vinyl) }
        var whole: Bool { self == .picture || self == .pictureSmall }
        /// Taille du dessin, et points d'image par point.
        var size: CGFloat { self == .vinylSmall || self == .pictureSmall ? 22 : 110 }
        static let scale: CGFloat = 3
    }

    static func draw(_ kind: Kind, cover: CGImage?, tint: RGB) -> CGImage? {
        let size = kind.size, side = Int(size * Kind.scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let pen = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        pen.scaleBy(x: Kind.scale, y: Kind.scale)
        pen.interpolationQuality = .high
        func circle(_ part: CGFloat) -> CGRect { CGRect(x: size * (1 - part) / 2, y: size * (1 - part) / 2, width: size * part, height: size * part) }
        func gray(_ white: CGFloat, _ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: white, green: white, blue: white, alpha: alpha) }
        func fill(_ part: CGFloat, _ color: CGColor) { pen.setFillColor(color); pen.fillEllipse(in: circle(part)) }
        func ring(_ part: CGFloat, _ color: CGColor, _ width: CGFloat) {
            pen.setStrokeColor(color); pen.setLineWidth(width)
            pen.strokeEllipse(in: circle(part).insetBy(dx: width / 2, dy: width / 2))
        }
        func label(_ part: CGFloat) {
            let box = circle(part)
            pen.saveGState()
            pen.addEllipse(in: box); pen.clip()
            if let cover = cover {
                let fit = box.width / CGFloat(min(cover.width, cover.height))
                let wide = CGFloat(cover.width) * fit, tall = CGFloat(cover.height) * fit
                pen.draw(cover, in: CGRect(x: box.midX - wide / 2, y: box.midY - tall / 2, width: wide, height: tall))
            } else {
                let light = tint.lighter(0.25)
                if let fade = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: light.r, green: light.g, blue: light.b, alpha: 1),
                                                                     CGColor(srgbRed: tint.r, green: tint.g, blue: tint.b, alpha: 1)] as CFArray, locations: nil) {
                    pen.drawLinearGradient(fade, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
                }
            }
            pen.restoreGState()
        }
        if kind.whole {
            label(1)
            ring(1, gray(0, 0.75), max(1, size * 0.045))
            for part in [0.84, 0.7, 0.56] { ring(part, gray(0, 0.24), 0.5) }
            fill(0.2, gray(0, 0.5))
        } else {
            fill(1, gray(0.06))
            for part in [0.92, 0.83, 0.74, 0.66] { ring(part, gray(1, 0.12), 0.5) }
            label(0.58)
            ring(1, gray(1, 0.22), 0.5)
        }
        let hole = max(2, size * 0.075) / size
        fill(hole, gray(0))
        ring(hole, gray(1, 0.65), 0.5)
        return pen.makeImage()
    }
}

/// Les disques sans pochette, dessinés une fois par couleur.
@MainActor
enum DiscPress {
    private static var made: [String: CGImage] = [:]

    static func plain(_ kind: DiscArt.Kind, tint: RGB) -> CGImage? {
        let key = "\(kind) \(tint)"
        if let found = made[key] { return found }
        if made.count > 16 { made = [:] }
        let image = DiscArt.draw(kind, cover: nil, tint: tint)
        made[key] = image
        return image
    }
}

// MARK: La pochette en grand

/// La pochette remplit la carte et glisse lentement de haut en bas : on finit par la voir en entier.
struct DriftLayer: NSViewRepresentable {
    let image: CGImage?
    let moving: Bool

    func makeNSView(context: Context) -> DriftView { DriftView(frame: .zero) }
    func updateNSView(_ view: DriftView, context: Context) { view.set(image: image, moving: moving) }
}

final class DriftView: LayerView {
    private let sheet = CALayer()
    private var shown: CGImage?
    private var moving = true
    private var placed = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.masksToBounds = true
        sheet.contentsGravity = .resizeAspectFill
        sheet.minificationFilter = .trilinear
        sheet.masksToBounds = true
        layer?.addSublayer(sheet)
    }

    required init?(coder: NSCoder) { nil }

    func set(image: CGImage?, moving: Bool) {
        if image !== shown {
            if let old = shown, let new = image, window != nil {
                let fade = CABasicAnimation(keyPath: "contents")
                fade.fromValue = old
                fade.toValue = new
                fade.duration = 0.5
                sheet.add(fade, forKey: "pochette")
            }
            shown = image
            Self.still { sheet.contents = image }
        }
        guard moving != self.moving else { return }
        self.moving = moving
        moving ? resume() : hold()
    }

    override func arrange() {
        guard bounds.size != placed, bounds.width > 1, bounds.height > 1 else { return }
        placed = bounds.size
        // Un peu plus grande que la carte, même quand elle est presque carrée : il reste de quoi glisser.
        let side = max(bounds.width, bounds.height) * 1.08
        Self.still {
            sheet.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            sheet.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        drift()
    }

    /// Une vue retirée de l'écran perd ses animations.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { drift() }
    }

    private func drift() {
        guard window != nil, placed.width > 1 else { return }
        sheet.speed = 1; sheet.timeOffset = 0; sheet.beginTime = 0
        sheet.removeAnimation(forKey: "glisse")
        let room = (sheet.bounds.height - placed.height) / 2 * 0.82
        guard room > 1 else { return }
        let slide = CABasicAnimation(keyPath: "position.y")
        slide.fromValue = placed.height / 2 + room * 0.35
        slide.toValue = placed.height / 2 - room
        slide.duration = 16
        slide.autoreverses = true
        slide.repeatCount = .infinity
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        slide.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        sheet.add(slide, forKey: "glisse")
        if !moving { hold() }
    }

    private func hold() {
        let now = sheet.convertTime(CACurrentMediaTime(), from: nil)
        sheet.speed = 0
        sheet.timeOffset = now
    }

    private func resume() {
        let stopped = sheet.timeOffset
        sheet.speed = 1; sheet.timeOffset = 0; sheet.beginTime = 0
        sheet.beginTime = sheet.convertTime(CACurrentMediaTime(), from: nil) - stopped
    }
}
