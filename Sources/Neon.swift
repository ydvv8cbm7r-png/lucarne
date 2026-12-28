import AppKit
import Combine
import SwiftUI

/// La lumière autour de l'encoche, comme un néon : un trait fin qui rayonne, sans paliers,
/// et qui s'éteint en douceur vers le haut de l'écran au lieu d'y être coupé.
/// Elle est calculée une fois par forme et par couleur. macOS l'étire ensuite à la bonne taille :
/// la faire respirer ne coûte presque rien.
enum NeonArt {
    /// Jusqu'où elle porte autour de la forme, en points.
    static let reach: CGFloat = 22
    /// La partie du dessin étirée en hauteur, le long des côtés.
    private static let middle: CGFloat = 16

    struct Picture {
        let line: CGImage      // le tube et ce qui l'entoure de près
        let glow: CGImage      // la lueur, large
        let center: CGRect     // ce qui s'étire, en parts de l'image, depuis le haut
    }

    /// La force de la lumière en chaque point, sans couleur : c'est la part longue à calculer.
    private struct Field {
        let wide: Int, high: Int
        let core: [Float], near: [Float], far: [Float]
        let center: CGRect
    }

    private struct Form: Hashable {
        let top: Int, bottom: Int, scale: Int      // en demi-points
    }

    private struct Tone: Hashable {
        let form: Form
        let color: RGB
    }

    @MainActor private static var fields: [Form: Field] = [:]
    @MainActor private static var pictures: [Tone: Picture] = [:]

    @MainActor static func picture(top: CGFloat, bottom: CGFloat, color: RGB, scale: CGFloat) -> Picture? {
        let form = Form(top: Int((max(1, top) * 2).rounded()), bottom: Int((max(1, bottom) * 2).rounded()), scale: Int((scale * 2).rounded()))
        let tone = Tone(form: form, color: color)
        if let found = pictures[tone] { return found }
        if fields.count > 80 { fields = [:] }
        let field = fields[form] ?? measure(form)
        fields[form] = field
        guard let made = paint(field, color) else { return nil }
        if pictures.count > 120 { pictures = [:] }
        pictures[tone] = made
        return made
    }

    private static func smooth(_ from: Float, _ to: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    /// La moitié gauche suffit : l'autre est son reflet.
    private static func measure(_ form: Form) -> Field {
        let scale = Float(form.scale) / 2, top = Float(form.top) / 2, bottom = Float(form.bottom) / 2
        let reach = Float(Self.reach), middle = Float(Self.middle)
        let half = Int(((reach + top + bottom) * scale).rounded(.up)) + 1
        let high = Int(((top + middle + bottom + reach) * scale).rounded(.up))
        // Le bord, depuis la pointe évasée en haut jusqu'au début du bord du bas.
        let corner = top + middle, floor = corner + bottom
        var path: [SIMD2<Float>] = []
        let steps = 22
        for i in 0...steps {
            let u = Float(i) / Float(steps)
            path.append(SIMD2(top * (2 * u - u * u), top * u * u))
        }
        for i in 0...steps {
            let u = Float(i) / Float(steps)
            path.append(SIMD2(top + bottom * u * u, corner + bottom * (2 * u - u * u)))
        }
        path.append(SIMD2(top + bottom + reach * 4, floor))
        struct Piece { let from: SIMD2<Float>, along: SIMD2<Float>, shrink: Float }
        var pieces: [Piece] = []
        for (from, to) in zip(path, path.dropFirst()) {
            let along = to - from, size = along.x * along.x + along.y * along.y
            if size > 1e-9 { pieces.append(Piece(from: from, along: along, shrink: 1 / size)) }
        }

        // Plus le panneau est grand, plus la lumière met de temps à monter le long de ses côtés.
        let high1 = min(0.44, max(0.05, 0.44 - (bottom - 14) * 0.07)), high2 = min(0.98, 0.81 + (bottom - 14) * 0.02)
        let wide = half * 2
        var core = [Float](repeating: 0, count: wide * high), near = core, far = core
        pieces.withUnsafeBufferPointer { pieces in
            for row in 0..<high {
                let y = (Float(row) + 0.5) / scale
                let rise: Float
                if y < top { rise = high1 * pow(y / top, 1.6) }
                else if y < corner { rise = high1 + (high2 - high1) * (y - top) / middle }
                else { rise = high2 + (1 - high2) * smooth(0, bottom * 0.7, y - corner) }
                // Où commence le noir sur cette ligne.
                let edge: Float
                if y < top { let u = (y / top).squareRoot(); edge = top * (2 * u - u * u) }
                else if y < corner { edge = top }
                else if y < floor { let u = 1 - (1 - (y - corner) / bottom).squareRoot(); edge = top + bottom * u * u }
                else { edge = .infinity }
                for column in 0..<half {
                    let x = (Float(column) + 0.5) / scale - reach
                    var away: Float = 0        // sous le noir, la lumière continue : aucun jour entre les deux
                    if x < edge {
                        var best = Float.infinity
                        for piece in pieces {
                            let dx = x - piece.from.x, dy = y - piece.from.y
                            let u = min(1, max(0, (dx * piece.along.x + dy * piece.along.y) * piece.shrink))
                            let ex = dx - u * piece.along.x, ey = dy - u * piece.along.y
                            best = min(best, ex * ex + ey * ey)
                        }
                        away = best.squareRoot()
                        // Le long du côté, une distance toute simple : elle s'étire sans se déformer.
                        if y >= top, y < corner {
                            away += (max(0, top - x) - away) * smooth(0, middle * 0.6, y - top)
                        }
                    }
                    if away >= reach { continue }
                    let end = 1 - smooth(reach * 0.45, reach, away)
                    let left = row * wide + column, right = row * wide + wide - 1 - column
                    core[left] = 0.84 * rise * exp(-(away / 1.05) * (away / 1.05))
                    near[left] = 0.50 * rise * exp(-away / 3) * end
                    far[left] = 0.44 * rise * exp(-away / 8.5) * end
                    (core[right], near[right], far[right]) = (core[left], near[left], far[left])
                }
            }
        }
        let center = CGRect(x: Double(half - 1) / Double(wide), y: Double(top * scale) / Double(high),
                            width: 2 / Double(wide), height: Double(middle * scale) / Double(high))
        return Field(wide: wide, high: high, core: core, near: near, far: far, center: center)
    }

    private static func paint(_ field: Field, _ color: RGB) -> Picture? {
        let tube = color.lighter(0.55), skin = color.lighter(0.12)
        var line = [UInt8](repeating: 0, count: field.wide * field.high * 4), glow = line
        func byte(_ value: Double) -> UInt8 { UInt8(min(255, max(0, (value * 255).rounded()))) }
        for i in 0..<field.core.count {
            let a = Double(field.core[i]), b = Double(field.near[i]) * (1 - a), c = Double(field.far[i])
            let k = i * 4
            line[k] = byte(tube.r * a + skin.r * b)
            line[k + 1] = byte(tube.g * a + skin.g * b)
            line[k + 2] = byte(tube.b * a + skin.b * b)
            line[k + 3] = byte(a + b)
            glow[k] = byte(color.r * c)
            glow[k + 1] = byte(color.g * c)
            glow[k + 2] = byte(color.b * c)
            glow[k + 3] = byte(c)
        }
        func image(_ bytes: [UInt8]) -> CGImage? {
            guard let source = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            return CGImage(width: field.wide, height: field.high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: field.wide * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: source, decode: nil,
                           shouldInterpolate: true, intent: .defaultIntent)
        }
        guard let first = image(line), let second = image(glow) else { return nil }
        return Picture(line: first, glow: second, center: field.center)
    }
}

/// Les deux calques du néon, posés autour d'une forme.
@MainActor
class NeonBase: LayerView {
    let line = CALayer()
    let glow = CALayer()
    private(set) var color = RGB(r: 1, g: 1, b: 1)
    private(set) var top: CGFloat = 0
    private(set) var bottom: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        for each in [glow, line] {
            each.magnificationFilter = .linear
            each.minificationFilter = .linear
            layer?.addSublayer(each)
        }
    }

    required init?(coder: NSCoder) { nil }

    func set(color: RGB, shape: NotchShape) {
        guard color != self.color || shape.top != top || shape.bottom != bottom || line.contents == nil else { return }
        // Un autre morceau : la couleur glisse vers la nouvelle.
        let turning = color != self.color && line.contents != nil && window != nil
        (self.color, top, bottom) = (color, shape.top, shape.bottom)
        if turning {
            for each in [glow, line] {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.5
                each.add(fade, forKey: "couleur")
            }
        }
        arrange()
    }

    /// Les mêmes rayons que la forme noire, réduits comme elle si l'encoche est trop basse.
    var radii: (top: CGFloat, bottom: CGFloat) {
        let fit = NotchShape.fit(top: top, bottom: bottom, height: bounds.height)
        return (top * fit, bottom * fit)
    }

    override func arrange() {
        guard bounds.width > 1, bounds.height > 1, top > 0 || bottom > 0 else { return }
        let round = radii, scale = pixels
        guard let art = NeonArt.picture(top: round.top, bottom: round.bottom, color: color, scale: scale) else { return }
        let place = CGRect(x: -NeonArt.reach, y: 0, width: bounds.width + 2 * NeonArt.reach, height: bounds.height + NeonArt.reach)
        Self.still {
            for (each, image) in [(glow, art.glow), (line, art.line)] {
                each.contentsScale = scale
                each.contentsCenter = art.center
                each.contents = image
                each.frame = place
            }
        }
        placed(place)
    }

    func placed(_ place: CGRect) {}
}

// MARK: Avec la musique

/// La lumière de la pochette, qui respire avec les graves.
struct GlowLayer: NSViewRepresentable, Animatable {
    let meter: LevelMeter
    let tint: RGB
    var shape: NotchShape

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func makeNSView(context: Context) -> GlowView { GlowView(meter: meter) }
    func updateNSView(_ view: GlowView, context: Context) { view.set(color: tint, shape: shape) }
}

final class GlowView: NeonBase {
    private let meter: LevelMeter
    private var link: AnyCancellable?
    private var breath: Float = 0
    private var last = CACurrentMediaTime()

    init(meter: LevelMeter) {
        self.meter = meter
        super.init(frame: .zero)
        beat(meter.bars)
        link = meter.$bars.sink { [weak self] found in
            MainActor.assumeIsolated { self?.beat(found) }
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Monte vite sur les temps forts, redescend lentement : elle respire au lieu de clignoter.
    private func beat(_ bars: [Float]) {
        let now = CACurrentMediaTime(), elapsed = Float(min(0.1, max(0, now - last)))
        last = now
        let low = bars.prefix(2).reduce(0, +) / 2
        let wanted = Float(pow(Double(low), 1.4))
        breath += (wanted - breath) * (1 - exp(-elapsed * (wanted > breath ? 15 : 4.5)))
        CATransaction.begin()
        CATransaction.setAnimationDuration(1 / Double(meter.clock.cap ?? 60))
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        line.opacity = 0.42 + 0.58 * breath
        glow.opacity = 0.28 + 0.72 * breath
        CATransaction.commit()
    }
}

// MARK: Pour une alerte

/// Le contour d'une alerte : `lit` dit jusqu'où il est vif, de gauche à droite ; le reste est en veilleuse.
struct NeonLayer: NSViewRepresentable, Animatable {
    let color: RGB
    var shape: NotchShape
    let lit: CGFloat
    /// Le temps mis à y aller, en secondes.
    let pace: Double

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func makeNSView(context: Context) -> NeonView { NeonView(frame: .zero) }

    func updateNSView(_ view: NeonView, context: Context) {
        view.set(color: color, shape: shape)
        view.slide(to: lit, during: pace)
    }
}

final class NeonView: NeonBase {
    /// Ce qui reste de lumière là où le contour n'est pas vif.
    private static let idle: CGFloat = 0.28
    /// Un voile par calque : la lueur s'éteint sur une plus grande longueur que le trait, sinon elle paraît coupée.
    private let veils = [(CAGradientLayer(), CGFloat(20)), (CAGradientLayer(), CGFloat(64))]
    private var lit: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        let full = CGColor(gray: 1, alpha: 1), faint = CGColor(gray: 1, alpha: Self.idle)
        let half = CGColor(gray: 1, alpha: (1 + Self.idle) / 2)
        for (veil, _) in veils {
            veil.startPoint = CGPoint(x: 0, y: 0.5)
            veil.endPoint = CGPoint(x: 1, y: 0.5)
            veil.colors = [full, full, half, faint, faint]
        }
        line.mask = veils[0].0
        glow.mask = veils[1].0
    }

    required init?(coder: NSCoder) { nil }

    /// Le milieu du fondu, dans le calque ; hors du dessin quand tout est vif ou tout en veilleuse.
    private func spot(_ lit: CGFloat, _ soft: CGFloat) -> CGFloat {
        if lit <= 0.001 { return -soft }
        if lit >= 0.999 { return bounds.width + 2 * NeonArt.reach + soft }
        let side = NeonArt.reach + radii.top
        return side + lit * (bounds.width - 2 * radii.top)
    }

    override func placed(_ place: CGRect) {
        for (veil, soft) in veils {
            // Assez long pour couvrir le contour où que soit le fondu.
            let long = 2 * (place.width + 2 * soft)
            Self.still {
                veil.bounds = CGRect(x: 0, y: 0, width: long, height: place.height)
                veil.locations = [0, NSNumber(value: 0.5 - soft / long / 2), 0.5, NSNumber(value: 0.5 + soft / long / 2), 1]
                veil.position = CGPoint(x: spot(lit, soft), y: place.height / 2)
            }
        }
    }

    func slide(to wanted: CGFloat, during pace: Double) {
        guard wanted != lit else { return }
        lit = wanted
        for (veil, soft) in veils {
            let from = veil.presentation()?.position.x ?? veil.position.x, to = spot(wanted, soft)
            Self.still { veil.position.x = to }
            veil.removeAnimation(forKey: "tour")
            guard pace > 0 else { continue }
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = from
            move.toValue = to
            move.duration = pace
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            veil.add(move, forKey: "tour")
        }
    }
}
