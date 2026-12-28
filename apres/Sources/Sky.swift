import AppKit

/// Quand rien ne joue, l'écran d'ambiance montre un paysage à l'heure qu'il est : aube, plein jour, couchant, nuit.
/// Tout est dessiné sur le Mac. Les heures du soleil sont une moyenne pour la France, sans demander où l'on est.
struct SkyMoment: Equatable {
    let hour: Double        // 0...24
    let day: Int            // jour de l'année
    let moon: Double        // âge de la lune : 0 nouvelle, 0,5 pleine
    let slot: Int           // change toutes les dix minutes

    init(hour: Double, day: Int, moon: Double) {
        self.hour = hour
        self.day = day
        self.moon = moon
        slot = day * 144 + Int(hour * 6)
    }

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        // Une nouvelle lune connue : le 6 janvier 2000 à 18 h 14, temps universel.
        let age = (date.timeIntervalSince1970 - 947_182_440) / 86_400 / 29.530588
        self.init(hour: Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60,
                  day: calendar.ordinality(of: .day, in: .year, for: date) ?? 1, moon: age - age.rounded(.down))
    }

    /// Lever et coucher du soleil, en heures.
    var sun: (rise: Double, set: Double) {
        let season = cos(2 * Double.pi * Double(day - 172) / 365)
        return (7.25 - 1.45 * season, 19.4 + 2.5 * season)
    }

    var winter: Bool { day < 60 || day > 334 }

    var greeting: String {
        if hour < 5 || hour >= 23 { return "Bonne nuit" }
        return hour < 18 ? "Bonjour" : "Bonsoir"
    }

    struct Colors: Equatable {
        var top: RGB, middle: RGB, low: RGB, ground: RGB
        var night: Double      // 1 : nuit noire, les étoiles et les fenêtres sont allumées

        func mixed(_ other: Colors, _ t: Double) -> Colors {
            Colors(top: top.mixed(other.top, t), middle: middle.mixed(other.middle, t), low: low.mixed(other.low, t),
                   ground: ground.mixed(other.ground, t), night: night + (other.night - night) * t)
        }
    }

    private static func hex(_ code: Int) -> RGB {
        RGB(r: Double(code >> 16 & 255) / 255, g: Double(code >> 8 & 255) / 255, b: Double(code & 255) / 255)
    }
    static let night = Colors(top: hex(0x060A22), middle: hex(0x111B46), low: hex(0x33447F), ground: hex(0x050817), night: 1)
    static let dusk = Colors(top: hex(0x101C4E), middle: hex(0x4A4A8F), low: hex(0xB87F9B), ground: hex(0x0D1230), night: 0.45)
    static let gold = Colors(top: hex(0x35509A), middle: hex(0xD98C92), low: hex(0xFFC48A), ground: hex(0x2A2345), night: 0)
    static let noon = Colors(top: hex(0x2A6FC6), middle: hex(0x78B2E6), low: hex(0xDCEDF5), ground: hex(0x1D4552), night: 0)

    var colors: Colors {
        let (rise, set) = sun
        let keys: [(Double, Colors)] = [(rise - 1.4, Self.night), (rise - 0.5, Self.dusk), (rise + 0.3, Self.gold), (rise + 1.8, Self.noon),
                                        (set - 1.8, Self.noon), (set - 0.2, Self.gold), (set + 0.6, Self.dusk), (set + 1.6, Self.night)]
        // Passé minuit en été, la nuit n'est pas tout à fait tombée.
        let now = hour < keys[0].0 && hour + 24 < keys[7].0 ? hour + 24 : hour
        for (from, to) in zip(keys, keys.dropFirst()) where now >= from.0 && now <= to.0 {
            let t = (now - from.0) / (to.0 - from.0)
            return from.1.mixed(to.1, t * t * (3 - 2 * t))
        }
        return Self.night
    }

    /// La couleur de l'heure, posée sur ce ciel.
    var ink: RGB { let now = colors; return now.night > 0.3 ? now.low.lighter(0.35) : now.low }
}

extension RGB {
    func mixed(_ other: RGB, _ t: Double) -> RGB {
        RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }
}

extension AmbientArt {
    /// Le paysage est deux fois plus large que haut : il remplit l'écran sans bords flous.
    static let skyAspect: Float = 2

    static func sky(_ moment: SkyMoment, side: Int = 2048) -> AmbientArt? {
        guard let made = draw(side, { SkyPainter(moment).paint($0, side: CGFloat(side)) }) else { return nil }
        var art = AmbientArt(side: side, pixels: made.pixels, mask: SkyPainter.mask())
        art.aspect = skyAspect
        art.zones = SkyPainter.zones(night: moment.colors.night)
        art.life = SkyPainter.life(moment)
        return art
    }
}

/// Le peintre : x de 0 à 2, y de 0 (en bas) à 1.
struct SkyPainter {
    let moment: SkyMoment
    let colors: SkyMoment.Colors
    static let shore = 0.29

    init(_ moment: SkyMoment) {
        self.moment = moment
        colors = moment.colors
    }

    /// Toujours le même hasard : les étoiles et les arbres ne changent pas de place.
    private struct Dice {
        var seed: Int
        mutating func next() -> Double {
            seed = (seed &* 1_103_515_245 &+ 12345) & 0x7fff_ffff
            return Double(seed) / Double(0x7fff_ffff)
        }
    }

    static func ridge(_ x: Double, _ row: Int) -> Double {
        func bump(_ at: Double, _ wide: Double) -> Double { exp(-pow((x - at) / wide, 2)) }
        func peak(_ at: Double, _ wide: Double) -> Double { pow(max(0, 1 - abs(x - at) / wide), 1.35) }
        switch row {
        case 0:
            let rock = 0.010 * sin(x * 31 + 1) + 0.007 * sin(x * 67) + 0.004 * sin(x * 139 + 2)
            return 0.42 + 0.325 * peak(1.13, 0.40) + 0.10 * peak(0.55, 0.30) + 0.07 * peak(1.62, 0.26) + rock
        case 1:
            return 0.37 + 0.07 * bump(0.42, 0.22) + 0.05 * bump(1.6, 0.25) + 0.010 * sin(x * 17 + 2) + 0.006 * sin(x * 39 + 1) + 0.003 * sin(x * 83)
        default:
            return 0.135 + 0.055 * sin(x * 2.1 + 2.4) + 0.012 * sin(x * 7)
        }
    }

    private func cg(_ color: RGB, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: alpha)
    }
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)
    private static let black = RGB(r: 0, g: 0, b: 0)

    private func fade(_ context: CGContext, _ stops: [(CGFloat, CGColor)], from: Double, to: Double) {
        guard let made = CGGradient(colorsSpace: Self.space, colors: stops.map { $0.1 } as CFArray, locations: stops.map { $0.0 }) else { return }
        context.drawLinearGradient(made, start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func glow(_ context: CGContext, _ x: Double, _ y: Double, _ reach: Double, _ color: RGB, _ force: Double) {
        let stops: [(CGFloat, Double)] = [(0, 1), (0.12, 0.66), (0.25, 0.42), (0.4, 0.23), (0.55, 0.12), (0.75, 0.04), (1, 0)]
        guard let made = CGGradient(colorsSpace: Self.space, colors: stops.map { cg(color, force * $0.1) } as CFArray,
                                    locations: stops.map { $0.0 }) else { return }
        context.drawRadialGradient(made, startCenter: CGPoint(x: x, y: y), startRadius: 0,
                                   endCenter: CGPoint(x: x, y: y), endRadius: reach, options: [])
    }

    private func disc(_ context: CGContext, _ x: Double, _ y: Double, _ radius: Double) {
        context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
    }

    private func land(_ row: Int, to low: Double = 0) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: low))
        for i in 0...1024 { path.addLine(to: CGPoint(x: Double(i) / 512, y: Self.ridge(Double(i) / 512, row))) }
        path.addLine(to: CGPoint(x: 2, y: low))
        path.closeSubpath()
        return path
    }

    func paint(_ context: CGContext, side: CGFloat) {
        context.scaleBy(x: side / 2, y: side)
        let night = colors.night
        fade(context, [(0, cg(colors.top)), (0.55, cg(colors.middle)), (1, cg(colors.low))], from: 1, to: 0.36)

        var dice = Dice(seed: 7)
        for _ in 0..<300 {
            let x = dice.next() * 2, y = 0.36 + 0.64 * pow(dice.next(), 0.8), size = dice.next(), bright = dice.next()
            context.setFillColor(cg(RGB(r: 1, g: 1, b: size > 0.8 ? 1 : 0.94), night * (0.25 + 0.75 * bright) * min(1, (y - 0.36) * 3)))
            disc(context, x, y, 0.0008 + 0.0017 * pow(size, 4))
        }

        // Le soleil suit sa course ; la nuit, la lune, dans sa vraie phase.
        let (rise, set) = moment.sun
        let course = (moment.hour - rise) / (set - rise)
        let source: (x: Double, color: RGB, force: Double)
        if course > -0.06 && course < 1.06 {
            let height = sin(Double.pi * min(1, max(0, course)))
            let x = 0.38 + 1.24 * course, y = 0.36 + 0.27 * height
            let warm = RGB(r: 1, g: 0.62, b: 0.32).mixed(RGB(r: 1, g: 0.95, b: 0.82), min(1, height * 1.6))
            glow(context, x, y, 0.85, warm, 0.75)
            glow(context, x, y, 0.16, RGB(r: 1, g: 0.97, b: 0.9), 0.9)
            context.setFillColor(cg(RGB(r: 1, g: 0.985, b: 0.94)))
            disc(context, x, y, 0.03)
            source = (x, warm, 0.8)
        } else {
            let full = (1 - cos(2 * Double.pi * moment.moon)) / 2
            glow(context, 1.52, 0.8, 0.5, RGB(r: 0.62, g: 0.72, b: 1), 0.40 * night * (0.35 + 0.65 * full))
            moon(context, 1.52, 0.8, 0.034, night)
            source = (1.52, RGB(r: 0.75, g: 0.82, b: 1), 0.5 * night * (0.3 + 0.7 * full))
        }

        let haze = colors.low.mixed(colors.middle, 0.25), ground = colors.ground
        func hill(_ row: Int, _ high: Double, _ dark: Double, _ pale: Double) {
            context.saveGState()
            context.addPath(land(row, to: 0.2))
            context.clip()
            fade(context, [(0, cg(haze.mixed(ground, dark))), (1, cg(haze.mixed(ground, pale)))], from: high, to: 0.29)
            context.restoreGState()
        }
        hill(0, 0.74, 0.5, 0.06)
        snow(context, haze.mixed(ground, 0.12).lighter(0.55 - 0.4 * night))
        hill(1, 0.44, 0.64, 0.22)

        // Le lac, et la lumière qui s'y brise.
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: 2, height: Self.shore))
        fade(context, [(0, cg(colors.low.mixed(colors.middle, 0.15))), (0.5, cg(colors.middle.mixed(ground, 0.25))),
                       (1, cg(colors.top.mixed(ground, 0.45)))], from: Self.shore, to: 0.05)
        dice = Dice(seed: 3)
        for _ in 0..<170 {
            let y = 0.286 - 0.2 * pow(dice.next(), 1.4), deep = Self.shore - y
            let x = source.x + (dice.next() - 0.5) * (0.05 + 0.9 * deep), wide = (0.01 + 0.05 * dice.next()) * (0.5 + 4 * deep)
            context.setFillColor(cg(source.color, source.force * (0.55 * (1 - deep * 3.2) + 0.05) * dice.next()))
            context.fill(CGRect(x: x - wide / 2, y: y, width: wide, height: 0.0016 + 0.004 * deep))
        }
        context.restoreGState()

        let far = haze.mixed(ground, 0.74), near = ground.mixed(Self.black, 0.25)
        trees(context, far, 150, seed: 11, tall: 0.040, from: 0, to: 0.62, on: nil)
        trees(context, far, 130, seed: 12, tall: 0.036, from: 1.42, to: 2, on: nil)
        context.setFillColor(cg(near))
        context.addPath(land(2))
        context.fillPath()
        trees(context, near, 34, seed: 21, tall: 0.17, from: 0, to: 0.52, on: 2)
        trees(context, near, 30, seed: 22, tall: 0.15, from: 1.55, to: 2, on: 2)
        cabin(context, near)
    }

    /// Le haut du grand sommet, avec un bord irrégulier.
    private func snow(_ context: CGContext, _ color: RGB) {
        context.saveGState()
        context.addPath(land(0, to: 0.2))
        context.clip()
        for (at, top) in [(1.13, 0.655), (0.55, 0.495)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: at - 0.2, y: 0.9))
            for i in 0...60 {
                let x = at - 0.2 + Double(i) / 150
                let edge = top - 0.35 * abs(x - at) + 0.016 * sin(x * 120) + 0.009 * sin(x * 263 + 1)
                path.addLine(to: CGPoint(x: x, y: edge))
            }
            path.addLine(to: CGPoint(x: at + 0.2, y: 0.9))
            path.closeSubpath()
            context.addPath(path)
        }
        context.setFillColor(cg(color, 0.82))
        context.fillPath()
        context.restoreGState()
    }

    /// La part éclairée : un demi-disque, et une demi-ellipse qui l'agrandit ou le creuse.
    private func moon(_ context: CGContext, _ x: Double, _ y: Double, _ radius: Double, _ night: Double) {
        context.setFillColor(cg(RGB(r: 0.55, g: 0.62, b: 0.85), 0.10 * night))
        disc(context, x, y, radius)
        let bright = cos(2 * Double.pi * moment.moon)      // 1 nouvelle, -1 pleine
        let growing: Double = moment.moon < 0.5 ? 1 : -1   // croissante : éclairée à droite, vue d'Europe
        let path = CGMutablePath()
        for i in 0...48 {
            let angle = Double.pi * (0.5 - Double(i) / 48)
            let point = CGPoint(x: x + growing * radius * cos(angle), y: y + radius * sin(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        for i in 0...48 {
            let angle = Double.pi * (-0.5 + Double(i) / 48)
            path.addLine(to: CGPoint(x: x + growing * bright * radius * cos(angle), y: y + radius * sin(angle)))
        }
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(cg(RGB(r: 0.97, g: 0.96, b: 0.91), night))
        context.fillPath()
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.setFillColor(cg(RGB(r: 0.72, g: 0.74, b: 0.78), night * 0.45))
        for (dx, dy, size) in [(-0.010, 0.008, 0.009), (0.012, -0.004, 0.006), (-0.002, -0.015, 0.007), (0.008, 0.014, 0.004)] {
            disc(context, x + dx, y + dy, size)
        }
        context.restoreGState()
    }

    private func trees(_ context: CGContext, _ color: RGB, _ count: Int, seed: Int, tall: Double, from: Double, to: Double, on row: Int?) {
        var dice = Dice(seed: seed)
        context.setFillColor(cg(color))
        for _ in 0..<count {
            let x = from + (to - from) * dice.next(), size = tall * (0.55 + 0.6 * dice.next())
            // Au loin, les arbres s'arrêtent au bord de l'eau ; devant, ils sont plantés dans la rive.
            let y = row.map { Self.ridge(x, $0) - 0.10 * size - 0.008 } ?? Self.shore - 0.04 * size
            context.fill(CGRect(x: x - size * 0.02, y: y, width: size * 0.04, height: size * 0.16))
            for floor in 0..<4 {
                let base = y + size * (0.10 + 0.21 * Double(floor)), wide = size * (0.24 - 0.045 * Double(floor))
                context.move(to: CGPoint(x: x - wide, y: base))
                context.addLine(to: CGPoint(x: x, y: base + size * 0.36))
                context.addLine(to: CGPoint(x: x + wide, y: base))
                context.closePath()
            }
            context.fillPath()
        }
    }

    /// Une cabane au bord du lac. À l'étage, sa lucarne.
    static let cabin = (x: 1.40, y: ridge(1.40, 2) - 0.006)
    static let windows = [(-0.032, 0.016, 0.022, 0.020), (0.012, 0.016, 0.022, 0.020), (-0.008, 0.062, 0.016, 0.016)]

    private func cabin(_ context: CGContext, _ near: RGB) {
        let (x, y) = Self.cabin
        context.setFillColor(cg(near.mixed(Self.black, 0.1)))
        context.fill(CGRect(x: x - 0.05, y: y, width: 0.1, height: 0.05))
        context.setFillColor(cg(near.mixed(Self.black, 0.35)))
        context.fill(CGRect(x: x + 0.026, y: y + 0.07, width: 0.012, height: 0.045))
        context.move(to: CGPoint(x: x - 0.064, y: y + 0.048))
        context.addLine(to: CGPoint(x: x, y: y + 0.105))
        context.addLine(to: CGPoint(x: x + 0.064, y: y + 0.048))
        context.closePath()
        context.fillPath()
        guard colors.night > 0 else { return }
        let lamp = min(1, 0.35 + 0.65 * colors.night)
        glow(context, x, y + 0.05, 0.15, RGB(r: 1, g: 0.68, b: 0.3), 0.5 * lamp)
        context.setFillColor(cg(RGB(r: 1, g: 0.8, b: 0.45), lamp))
        for (dx, dy, wide, high) in Self.windows { context.fill(CGRect(x: x + dx, y: y + dy, width: wide, height: high)) }
    }

    // MARK: Ce qui bouge

    private static func map(_ value: (Double, Double) -> [Double]) -> [UInt8] {
        let side = AmbientArt.maskSide
        var made: [UInt8] = []
        made.reserveCapacity(side * side * 4)
        for row in 0..<side {
            for column in 0..<side {
                let found = value((Double(column) + 0.5) / Double(side) * 2, 1 - (Double(row) + 0.5) / Double(side))
                for one in found { made.append(UInt8(min(255, max(0, one * 255)))) }
            }
        }
        return made
    }

    /// Le grand sommet passe devant l'heure.
    static func mask() -> [UInt8] {
        map { x, y in
            guard x > 0.8, x < 1.46 else { return [0] }
            return [min(1, max(0, (ridge(x, 0) - y) * 256 + 0.5)) * (y > 0.45 ? 1 : 0)]
        }
    }

    /// Rouge : ce qui dérive ; vert : l'eau ; bleu : les lumières.
    static func zones(night: Double) -> [UInt8] {
        map { x, y in
            // Seulement l'eau libre, en douceur vers les bords : ni les arbres, ni la rive, ni la cabane n'ondulent.
            func rise(_ from: Double, _ to: Double, _ at: Double) -> Double { let t = min(1, max(0, (at - from) / (to - from))); return t * t * (3 - 2 * t) }
            let water = rise(0.60, 0.78, x) * rise(1.31, 1.20, x) * rise(shore - 0.004, shore - 0.05, y) * rise(ridge(x, 2) + 0.012, ridge(x, 2) + 0.05, y)
            let lit = night * (hypot(x - cabin.x, y - cabin.y - 0.04) < 0.045 ? 1 : 0)
            return [0, water, lit, 0]
        }
    }

    static func life(_ moment: SkyMoment) -> Life {
        var life = Life()
        life.smoke = 0.42                      // une brume légère sur la vallée
        life.ripple = 0.9
        life.lights = Float(0.9 * moment.colors.night)
        if moment.winter { life.snow = 0.75 } else { life.dust = Float(0.3 + 0.4 * moment.colors.night) }
        return life
    }
}
