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

    /// La force de la lumière en chaque point de la moitié gauche, sans couleur : c'est la part longue à calculer.
    private struct Field: Sendable {
        let half: Int, high: Int
        let core: [Float], near: [Float], far: [Float]
        let center: CGRect
    }

    /// Au point près : une forme en plein mouvement n'a pas besoin de mieux, et au repos les rayons sont entiers.
    private struct Form: Hashable, Sendable {
        let top: Int, bottom: Int
        let scale: Int      // en demi-points
    }

    private struct Tone: Hashable {
        let form: Form
        let color: RGB
    }

    @MainActor private static var fields: [Form: Field] = [:]
    @MainActor private static var pictures: [Tone: Picture] = [:]
    @MainActor private static var order: [Tone] = []

    private static func form(_ top: CGFloat, _ bottom: CGFloat, _ scale: CGFloat) -> Form {
        Form(top: Int(max(1, top).rounded()), bottom: Int(max(1, bottom).rounded()), scale: Int((scale * 2).rounded()))
    }

    @MainActor static func picture(top: CGFloat, bottom: CGFloat, color: RGB, scale: CGFloat) -> Picture? {
        let form = Self.form(top, bottom, scale), tone = Tone(form: form, color: color)
        if let found = pictures[tone] { return found }
        let field = fields[form] ?? measure(form)
        if fields.count > 60 { fields = [:] }
        fields[form] = field
        guard let made = paint(field, color) else { return nil }
        pictures[tone] = made
        order.append(tone)
        // Les couleurs des morceaux passés s'en vont.
        if order.count > 40 { pictures[order.removeFirst()] = nil }
        return made
    }

    /// Au calme, loin du fil des animations : toutes les formes par lesquelles passe l'encoche en s'ouvrant.
    /// La première ouverture est alors aussi fluide que les suivantes.
    @MainActor static func warmUp(scale: CGFloat) async {
        var wanted: [Form] = []
        for (from, to) in [((12.0, 14.0), (10.0, 25.0)), ((6.0, 10.0), (12.0, 14.0)), ((12.0, 14.0), (12.0, 19.0)), ((6.0, 10.0), (10.0, 25.0)), ((12.0, 18.0), (10.0, 24.0))] {
            for step in 0...24 {
                let t = Double(step) / 24
                let made = form(from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t, scale)
                if !wanted.contains(made), fields[made] == nil { wanted.append(made) }
            }
        }
        let list = wanted
        let made = await Task.detached(priority: .utility) { list.map { ($0, measure($0)) } }.value
        for (form, field) in made where fields[form] == nil { fields[form] = field }
    }

    @MainActor static var ready: Int { fields.count }

    private static func smooth(_ from: Float, _ to: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    private struct Piece {
        let from: SIMD2<Float>, along: SIMD2<Float>, shrink: Float
        init(_ from: SIMD2<Float>, _ to: SIMD2<Float>) {
            self.from = from
            along = to - from
            shrink = 1 / max(1e-9, along.x * along.x + along.y * along.y)
        }

        func away(_ x: Float, _ y: Float) -> Float {
            let dx = x - from.x, dy = y - from.y
            let u = min(1, max(0, (dx * along.x + dy * along.y) * shrink))
            let ex = dx - u * along.x, ey = dy - u * along.y
            return ex * ex + ey * ey
        }
    }

    private static func measure(_ form: Form) -> Field {
        let scale = Float(form.scale) / 2, top = Float(form.top), bottom = Float(form.bottom)
        let reach = Float(Self.reach), middle = Float(Self.middle)
        let half = Int(((reach + top + bottom) * scale).rounded(.up)) + 1
        let high = Int(((top + middle + bottom + reach) * scale).rounded(.up))
        let corner = top + middle, floor = corner + bottom
        // Le bord : l'évasement du haut, le côté, l'arrondi, puis le bas.
        let steps = 14
        func line(_ point: (Float) -> SIMD2<Float>) -> [Piece] {
            (0..<steps).map { Piece(point(Float($0) / Float(steps)), point(Float($0 + 1) / Float(steps))) }
        }
        let side = Piece(SIMD2(top, top), SIMD2(top, corner))
        let upper = line { SIMD2(top * (2 * $0 - $0 * $0), top * $0 * $0) } + [side]
        let lower = [side] + line { SIMD2(top + bottom * $0 * $0, corner + bottom * (2 * $0 - $0 * $0)) }
            + [Piece(SIMD2(top + bottom, floor), SIMD2(top + bottom + reach * 4, floor))]

        // Plus le panneau est grand, plus la lumière met de temps à monter le long de ses côtés.
        let first = min(0.44, max(0.05, 0.44 - (bottom - 14) * 0.07)), second = min(0.98, 0.81 + (bottom - 14) * 0.02)
        var core = [Float](repeating: 0, count: half * high), near = core, far = core
        for row in 0..<high {
            let y = (Float(row) + 0.5) / scale
            let rise: Float
            if y < top { rise = first * pow(y / top, 1.6) }
            else if y < corner { rise = first + (second - first) * (y - top) / middle }
            else { rise = second + (1 - second) * smooth(0, bottom * 0.7, y - corner) }
            // Où commence le noir sur cette ligne.
            let edge: Float
            if y < top { let u = (y / top).squareRoot(); edge = top * (2 * u - u * u) }
            else if y < corner { edge = top }
            else if y < floor { let u = 1 - (1 - (y - corner) / bottom).squareRoot(); edge = top + bottom * u * u }
            else { edge = .infinity }
            let pieces = y < corner ? upper : lower
            for column in 0..<half {
                let x = (Float(column) + 0.5) / scale - reach
                var away: Float = 0        // sous le noir, la lumière continue : aucun jour entre les deux
                if x < edge {
                    var best = Float.infinity
                    for piece in pieces { best = min(best, piece.away(x, y)) }
                    away = best.squareRoot()
                    // Le long du côté, une distance toute simple : elle s'étire sans se déformer.
                    if y >= top, y < corner { away += (max(0, top - x) - away) * smooth(0, middle * 0.6, y - top) }
                }
                if away >= reach { continue }
                let end = 1 - smooth(reach * 0.45, reach, away), i = row * half + column
                core[i] = 0.84 * rise * exp(-(away / 1.05) * (away / 1.05))
                near[i] = 0.50 * rise * exp(-away / 3) * end
                far[i] = 0.44 * rise * exp(-away / 8.5) * end
            }
        }
        let wide = Double(half * 2)
        let center = CGRect(x: Double(half - 1) / wide, y: Double(top * scale) / Double(high),
                            width: 2 / wide, height: Double(middle * scale) / Double(high))
        return Field(half: half, high: high, core: core, near: near, far: far, center: center)
    }

    /// La couleur, et le reflet pour la moitié droite. Des nombres simples : le calcul doit tenir dans une image.
    private static func paint(_ field: Field, _ color: RGB) -> Picture? {
        let tube = color.lighter(0.55), skin = color.lighter(0.12)
        let (tr, tg, tb) = (Float(tube.r) * 255, Float(tube.g) * 255, Float(tube.b) * 255)
        let (sr, sg, sb) = (Float(skin.r) * 255, Float(skin.g) * 255, Float(skin.b) * 255)
        let (cr, cg, cb) = (Float(color.r) * 255, Float(color.g) * 255, Float(color.b) * 255)
        @inline(__always) func pack(_ r: Float, _ g: Float, _ b: Float, _ a: Float) -> UInt32 {
            UInt32(min(255, r + 0.5)) | UInt32(min(255, g + 0.5)) << 8 | UInt32(min(255, b + 0.5)) << 16 | UInt32(min(255, a + 0.5)) << 24
        }
        let half = field.half, wide = half * 2, high = field.high
        var line = [UInt32](repeating: 0, count: wide * high), glow = line
        field.core.withUnsafeBufferPointer { core in
            field.near.withUnsafeBufferPointer { near in
                field.far.withUnsafeBufferPointer { far in
                    line.withUnsafeMutableBufferPointer { line in
                        glow.withUnsafeMutableBufferPointer { glow in
                            for y in 0..<high {
                                let from = y * half, start = y * wide, end = start + wide - 1
                                for x in 0..<half {
                                    let a = core[from + x], b = near[from + x] * (1 - a), c = far[from + x]
                                    if a + b + c < 0.0015 { continue }
                                    let first = pack(tr * a + sr * b, tg * a + sg * b, tb * a + sb * b, 255 * (a + b))
                                    let second = pack(cr * c, cg * c, cb * c, 255 * c)
                                    line[start + x] = first
                                    line[end - x] = first
                                    glow[start + x] = second
                                    glow[end - x] = second
                                }
                            }
                        }
                    }
                }
            }
        }
        func image(_ pixels: [UInt32]) -> CGImage? {
            let data = pixels.withUnsafeBytes { Data($0) }
            guard let source = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            return CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wide * 4, space: space,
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
    /// Faux : cachée, elle ne suit plus la musique.
    var awake = true

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func makeNSView(context: Context) -> GlowView { GlowView(meter: meter) }
    func updateNSView(_ view: GlowView, context: Context) {
        view.awake = awake
        view.set(color: tint, shape: shape)
    }
}

final class GlowView: NeonBase {
    private let meter: LevelMeter
    private var link: AnyCancellable?
    var awake = true
    private var breath: Float = 0
    private var lit: Float = -1
    private var last = CACurrentMediaTime()

    init(meter: LevelMeter) {
        self.meter = meter
        super.init(frame: .zero)
        beat()
        link = meter.beat.sink { [weak self] in
            MainActor.assumeIsolated { self?.beat() }
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Monte vite sur les temps forts, redescend lentement : elle respire au lieu de clignoter.
    private func beat() {
        guard awake else { return }
        let now = CACurrentMediaTime(), elapsed = Float(min(0.1, max(0, now - last)))
        last = now
        let low = meter.bars.prefix(2).reduce(0, +) / 2
        let wanted = Float(pow(Double(low), 1.4))
        breath += (wanted - breath) * (1 - exp(-elapsed * (wanted > breath ? 15 : 4.5)))
        // Un écart que l'œil ne voit pas ne réveille pas l'écran.
        guard abs(breath - lit) > 0.006 else { return }
        lit = breath
        Self.still {
            line.opacity = 0.42 + 0.58 * breath
            glow.opacity = 0.28 + 0.72 * breath
        }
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
