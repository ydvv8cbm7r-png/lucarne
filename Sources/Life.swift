import Foundation

/// Ce qui prend vie dans une pochette, d'après ce que macOS y reconnaît. Tout va de 0 à 1.
struct Life: Equatable {
    var smoke: Float = 0      // fumée et brume ajoutées, derrière le sujet
    var flow: Float = 0       // ce qui est flou dans le décor dérive : nuages, fumée, dégradés
    var ripple: Float = 0     // eau
    var sway: Float = 0       // feuillage
    var lights: Float = 0     // phares, néons, étoiles
    var fire: Float = 0
    var drive: Float = 0      // le décor défile derrière le véhicule
    var engine: Float = 0     // le véhicule vibre, moteur tournant
    var embers: Float = 0     // braises qui montent
    var snow: Float = 0
    var rain: Float = 0
    var dust: Float = 0       // poussière dans la lumière

    /// Ce que l'image contient, en plus de ses étiquettes.
    struct Facts {
        var dark: Float = 0.5        // part de l'image dans l'ombre
        var subject: Float = 0       // part prise par le sujet détaché
        var wide = false             // sujet couché : un véhicule vu de côté
        var people: Float = 0        // part du sujet qui est une personne
        var warm: Float = 0          // part de l'image couleur de flamme
    }

    init() {}

    /// Le réglage « Mouvement » : plus calme ou plus fort.
    func times(_ force: Float) -> Life {
        var made = self
        for path in [\Life.smoke, \.flow, \.ripple, \.sway, \.lights, \.fire, \.drive, \.engine, \.embers, \.snow, \.rain, \.dust] {
            made[keyPath: path] = min(1.6, made[keyPath: path] * force)
        }
        made.drive = min(1, made.drive)
        return made
    }

    init(labels: [String: Float], facts: Facts) {
        func seen(_ names: [String], from low: Float = 0.12, to high: Float = 0.5) -> Float {
            let best = names.compactMap { labels[$0] }.max() ?? 0
            return min(1, max(0, (best - low) / (high - low)))
        }
        // Un bateau est un véhicule pour macOS : il flotte, il ne roule pas.
        let boat = seen(["watercraft", "sailboat", "boat", "ship", "yacht", "canoe", "kayak", "rowboat", "speedboat"], from: 0.15, to: 0.4)
        let vehicle = boat > 0 ? 0 : seen(Self.vehicles, from: 0.15, to: 0.4)
        let sky = seen(["sky", "cloudy", "blue_sky", "sunset_sunrise", "storm", "thunderstorm"])
        let night = seen(["night_sky", "moon", "celestial_body", "celestial_body_other", "fireworks", "aurora"])
        fire = seen(["fire", "flame", "fireplace", "firecracker", "candle", "volcano", "lava"], from: 0.03, to: 0.15) * min(1, facts.warm * 40)
        smoke = max(0.6, seen(["smoking_item", "smokestack", "haze", "volcano", "fireworks"]), fire * 0.7)
        flow = max(0.5, sky, smoke)
        ripple = max(boat, seen(["water", "water_body", "ocean", "lake", "river", "pool", "waterfall", "underwater", "beach", "waterways"], from: 0.05, to: 0.25))
        sway = seen(["foliage", "tree", "forest", "plant", "flower", "grass", "palm_tree"]) * 0.8
        lights = max(0.25 + 0.75 * facts.dark, night)
        snow = seen(["snow", "blizzard", "ice", "iceberg"], from: 0.25) * 0.8
        rain = seen(["rain", "thunderstorm", "lightning"], from: 0.25) * 0.8
        embers = fire
        dust = max(0, 0.55 * facts.dark + 0.15 - max(snow, rain, embers))
        if vehicle > 0 {
            engine = vehicle
            smoke = max(smoke, 0.9 * vehicle)
            // Le décor ne défile que derrière un véhicule bien détaché, et pas derrière une personne à pied.
            if facts.subject > 0.04, facts.subject < 0.6, facts.wide, facts.people < 0.15, vehicle > 0.35 { drive = vehicle }
        }
    }

    static let vehicles = ["car", "automobile", "vehicle", "motorcycle", "truck", "convertible", "sportscar", "bus", "van",
                           "suv", "limousine", "motorsport", "motocross", "engine_vehicle", "formula_one_car", "nascar", "police_car", "semi_truck", "train_real", "atv", "scooter", "jeep", "train", "racecar"]
}

/// Une brume dessinée une fois pour toutes, qui se répète sans couture : la carte graphique n'a plus qu'à la lire.
enum Haze {
    static let side = 512
    /// Cases de la maille la plus large.
    static let cells = 16

    static func pixels() -> [UInt16] {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Float {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Float(seed >> 40) / Float(1 << 24)
        }
        var sum = [Float](repeating: 0, count: side * side), part: Float = 0.5, grid = cells
        for _ in 0..<4 {
            let knots = (0..<grid * grid).map { _ in next() }
            for y in 0..<side {
                let v = Float(y * grid) / Float(side), y0 = Int(v), y1 = (y0 + 1) % grid, fy = LifeMap.smooth(0, 1, v - Float(y0))
                for x in 0..<side {
                    let u = Float(x * grid) / Float(side), x0 = Int(u), x1 = (x0 + 1) % grid, fx = LifeMap.smooth(0, 1, u - Float(x0))
                    let top = knots[y0 * grid + x0] * (1 - fx) + knots[y0 * grid + x1] * fx
                    let low = knots[y1 * grid + x0] * (1 - fx) + knots[y1 * grid + x1] * fx
                    sum[y * side + x] += part * (top * (1 - fy) + low * fy)
                }
            }
            part /= 2; grid *= 2
        }
        return sum.map { UInt16(min(1, max(0, $0 / 0.9375)) * 65535) }
    }
}

/// Une carte de 0 à 1, carrée, un nombre par point.
struct Field {
    let side: Int
    var at: [Float]

    init(side: Int, _ at: [Float]) { self.side = side; self.at = at }
    init(side: Int, all value: Float = 0) { self.init(side: side, [Float](repeating: value, count: side * side)) }

    /// Moyenne glissante, deux passes par sens : presque un flou gaussien.
    func blurred(_ reach: Int) -> Field {
        guard reach > 0 else { return self }
        var now = at, next = at
        let side = self.side, last = side - 1, share = 1 / Float(2 * reach + 1)
        now.reserveCapacity(at.count)
        for pass in 0..<4 {
            let step = pass % 2 == 0 ? 1 : side, jump = pass % 2 == 0 ? side : 1
            for line in 0..<side {
                let base = line * jump
                var sum: Float = 0
                for i in -reach...reach { sum += now[base + min(last, max(0, i)) * step] }
                for i in 0..<side {
                    next[base + i * step] = sum * share
                    sum += now[base + min(last, i + reach + 1) * step] - now[base + max(0, i - reach) * step]
                }
            }
            swap(&now, &next)
        }
        return Field(side: side, now)
    }

    func map(_ change: (Float) -> Float) -> Field { Field(side: side, at.map(change)) }
    var mean: Float { at.isEmpty ? 0 : at.reduce(0, +) / Float(at.count) }
}

/// Le travail sur les pixels : reconstituer le décor derrière le sujet, et dire où ça bouge.
enum LifeMap {
    static func smooth(_ low: Float, _ high: Float, _ value: Float) -> Float {
        let t = min(1, max(0, (value - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    /// Comble les trous (`hole` à 1) avec les couleurs qui les bordent, de plus en plus loin.
    static func filled(_ color: [Field], hole: Field) -> [Field] {
        var levels = [(color: color, weight: hole.map { $0 > 0.02 ? 0 : 1 })]
        levels[0].color = color.map { one in
            var one = one
            for i in one.at.indices { one.at[i] *= levels[0].weight.at[i] }
            return one
        }
        while let last = levels.last, last.weight.side > 1 {
            let side = last.weight.side / 2, wide = last.weight.side
            var weight = Field(side: side), colors = color.map { _ in Field(side: side) }
            for y in 0..<side {
                for x in 0..<side {
                    let i = 2 * y * wide + 2 * x, around = [i, i + 1, i + wide, i + wide + 1]
                    let total = around.reduce(Float(0)) { $0 + last.weight.at[$1] }
                    // Un point à moitié connu compte presque comme un point connu.
                    let keep = min(1, total) / max(total, 0.0001)
                    weight.at[y * side + x] = total * keep
                    for c in colors.indices { colors[c].at[y * side + x] = around.reduce(Float(0)) { $0 + last.color[c].at[$1] } * keep }
                }
            }
            levels.append((colors, weight))
        }
        var result = levels[levels.count - 1].color
        for level in levels.dropLast().reversed() {
            let side = level.weight.side, small = side / 2
            var next = level.color
            for c in next.indices {
                for y in 0..<side {
                    let v = max(0, min(Float(small - 1), (Float(y) - 0.5) / 2)), y0 = Int(v), y1 = min(small - 1, y0 + 1), fy = v - Float(y0)
                    for x in 0..<side {
                        let gap = 1 - level.weight.at[y * side + x]
                        guard gap > 0 else { continue }
                        let u = max(0, min(Float(small - 1), (Float(x) - 0.5) / 2)), x0 = Int(u), x1 = min(small - 1, x0 + 1), fx = u - Float(x0)
                        let top = result[c].at[y0 * small + x0] * (1 - fx) + result[c].at[y0 * small + x1] * fx
                        let low = result[c].at[y1 * small + x0] * (1 - fx) + result[c].at[y1 * small + x1] * fx
                        next[c].at[y * side + x] += gap * (top * (1 - fy) + low * fy)
                    }
                }
            }
            result = next
        }
        return result
    }

    /// Les lettres d'un titre : dans son cadre, ce qui tranche avec ce qui l'entoure.
    static func letters(red: Field, green: Field, blue: Field, words: Field) -> Field {
        let side = red.side
        var contrast = Field(side: side)
        for tone in [red, green, blue] {
            let around = tone.blurred(max(2, side / 24))
            for i in contrast.at.indices { contrast.at[i] = max(contrast.at[i], abs(tone.at[i] - around.at[i])) }
        }
        for i in contrast.at.indices { contrast.at[i] = words.at[i] * smooth(0.10, 0.22, contrast.at[i]) }
        return contrast.blurred(1).map { min(1, $0 * 2.2) }
    }

    struct Zones {
        var bytes: [UInt8]      // par point : ce qui dérive, ce qui ondule, les lumières, le feu
        var dark: Float
        var warm: Float
    }

    /// `still` : ce qui ne doit pas se déformer (visages, textes).
    static func zones(red: Field, green: Field, blue: Field, still: Field, words: Field) -> Zones {
        let side = red.side, count = side * side
        var luma = Field(side: side), edge = Field(side: side), hot = Field(side: side)
        for i in 0..<count { luma.at[i] = 0.2126 * red.at[i] + 0.7152 * green.at[i] + 0.0722 * blue.at[i] }
        for y in 0..<side {
            for x in 0..<side {
                let i = y * side + x
                edge.at[i] = abs(luma.at[y * side + min(side - 1, x + 1)] - luma.at[i]) + abs(luma.at[min(side - 1, y + 1) * side + x] - luma.at[i])
                // Du rouge à l'or, vif et lumineux.
                let r = red.at[i], g = green.at[i], b = blue.at[i]
                hot.at[i] = smooth(0.5, 0.8, r) * smooth(0.25, 0.5, r - b) * smooth(0.0, 0.12, r - g)
            }
        }
        let busy = edge.blurred(3), around = luma.blurred(max(2, side / 20)), quiet = still.blurred(3), written = words.blurred(2)
        // Un néon colore ce qui l'entoure ; un titre imprimé, non.
        let glow = [red, green, blue].map { $0.blurred(max(2, side / 32)) }
        let flames = hot.blurred(2)
        // Une forme qui tranche (la lune, un phare, un bâtiment) reste en place : elle se dédoublerait en dérivant.
        var shapes = Field(side: side)
        for i in 0..<count { shapes.at[i] = smooth(0.10, 0.24, abs(luma.at[i] - around.at[i])) }
        shapes = shapes.blurred(max(2, side / 32))
        // Une lumière : un point bien plus clair que ce qui l'entoure.
        var spots = Field(side: side)
        for i in 0..<count { spots.at[i] = smooth(0.16, 0.42, luma.at[i] - around.at[i]) * smooth(0.55, 0.85, luma.at[i]) }
        spots = spots.blurred(1)
        for i in 0..<count where written.at[i] > 0.05 {
            let tones = glow.map { $0.at[i] }, high = tones.max() ?? 0, low = tones.min() ?? 0
            spots.at[i] *= high > 0.12 ? smooth(0.35, 0.6, (high - low) / high) : 0
        }
        var bytes = [UInt8](repeating: 0, count: count * 4)
        for i in 0..<count {
            let free = 1 - smooth(0.05, 0.4, max(quiet.at[i], written.at[i]))
            let soft = (1 - smooth(0.035, 0.11, busy.at[i])) * (1 - smooth(0.05, 0.35, shapes.at[i]))
            let height = Float(i / side) / Float(side)
            func put(_ channel: Int, _ value: Float) { bytes[4 * i + channel] = UInt8(min(1, max(0, value * free)) * 255) }
            put(0, soft)
            // L'eau et les feuilles : plutôt vert ou bleu, plutôt vers le bas.
            let cool = smooth(-0.04, 0.1, max(green.at[i], blue.at[i]) - red.at[i])
            put(1, max(cool, 0.35) * smooth(0.42, 0.66, height + 0.12 * cool) * (1 - smooth(0.10, 0.2, busy.at[i])))
            bytes[4 * i + 2] = UInt8(min(1, max(0, spots.at[i])) * 255)
            put(3, flames.at[i])
        }
        return Zones(bytes: bytes, dark: luma.map { 1 - smooth(0.12, 0.45, $0) }.mean, warm: hot.mean)
    }
}
