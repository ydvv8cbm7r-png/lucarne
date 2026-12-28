import CoreGraphics
import Foundation

/// Une couleur, composantes de 0 à 1.
struct RGB: Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double

    /// Luminosité perçue.
    var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }

    /// Mélange avec du blanc : 0 = inchangée, 1 = blanc.
    func lighter(_ amount: Double) -> RGB {
        RGB(r: r + (1 - r) * amount, g: g + (1 - g) * amount, b: b + (1 - b) * amount)
    }
}

extension RGB {
    /// 0 = inchangée, 1 = noir.
    func darker(_ amount: Double) -> RGB { RGB(r: r * (1 - amount), g: g * (1 - amount), b: b * (1 - amount)) }

    /// Écart de lumière entre deux couleurs, comme le mesurent les règles d'accessibilité : de 1 à 21.
    func contrast(with other: RGB) -> Double {
        func light(_ color: RGB) -> Double {
            func line(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * line(color.r) + 0.7152 * line(color.g) + 0.0722 * line(color.b)
        }
        let a = light(self), b = light(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// La nuance de cette couleur qui se lit sur `ground` : un peu éclaircie, davantage s'il le faut,
    /// ou foncée quand le fond est trop clair.
    func ink(on ground: RGB, wanted: Double = 3.2) -> RGB {
        for step in stride(from: 0.25, through: 0.85, by: 0.1) {
            let tried = lighter(step)
            if tried.contrast(with: ground) >= wanted { return tried }
        }
        for step in stride(from: 0.45, through: 0.9, by: 0.1) {
            let tried = darker(step)
            if tried.contrast(with: ground) >= wanted { return tried }
        }
        // Ni l'un ni l'autre : le plus lisible des deux.
        let light = lighter(0.9), dark = darker(0.85)
        return light.contrast(with: ground) >= dark.contrast(with: ground) ? light : dark
    }
}

/// La couleur d'accent tirée d'une pochette.
enum Palette {
    /// Sans pochette : le violet-bleu de Lucarne.
    static let neutral = RGB(r: 0.45, g: 0.6, b: 1)
    /// Pochette en noir et blanc.
    static let monochrome = RGB(r: 0.86, g: 0.86, b: 0.9)

    /// La teinte vive la plus présente, éclaircie s'il le faut pour rester lisible sur le noir.
    /// `pixels` : RGBA, 8 bits par composante.
    static func accent(pixels: [UInt8]) -> RGB {
        let bins = 24
        var weight = [Double](repeating: 0, count: bins)
        var sum = [RGB](repeating: RGB(r: 0, g: 0, b: 0), count: bins)
        var count = 0
        var index = 0
        while index + 3 < pixels.count {
            let r = Double(pixels[index]) / 255
            let g = Double(pixels[index + 1]) / 255
            let b = Double(pixels[index + 2]) / 255
            index += 4
            count += 1
            let high = max(r, g, b), delta = high - min(r, g, b)
            // Les gris et les noirs ne donnent pas de couleur.
            guard high > 0.2, delta / max(high, 0.001) > 0.25 else { continue }
            var hue: Double
            if high == r { hue = (g - b) / delta } else if high == g { hue = (b - r) / delta + 2 }
            else { hue = (r - g) / delta + 4 }
            if hue < 0 { hue += 6 }
            let bin = min(bins - 1, Int(hue / 6 * Double(bins)))
            let strength = (delta / high) * (delta / high) * high
            weight[bin] += strength
            sum[bin].r += r * strength
            sum[bin].g += g * strength
            sum[bin].b += b * strength
        }
        guard count > 0 else { return neutral }

        // La meilleure teinte, comptée avec ses deux voisines.
        func around(_ bin: Int) -> [Int] { [(bin + bins - 1) % bins, bin, (bin + 1) % bins] }
        var score = [Double](repeating: 0, count: bins)
        for bin in 0..<bins {
            for near in around(bin) { score[bin] += weight[near] }
            score[bin] += weight[bin]
        }
        let best = score.indices.max { score[$0] < score[$1] } ?? 0
        var total = 0.0
        var color = RGB(r: 0, g: 0, b: 0)
        for near in around(best) {
            total += weight[near]
            color.r += sum[near].r
            color.g += sum[near].g
            color.b += sum[near].b
        }
        guard total > Double(count) * 0.005 else { return monochrome }
        color = RGB(r: color.r / total, g: color.g / total, b: color.b / total)
        // Sur fond noir, une couleur sombre disparaît : on la rallume.
        let top = max(color.r, color.g, color.b)
        if top > 0 && top < 0.9 {
            color = RGB(r: color.r * 0.9 / top, g: color.g * 0.9 / top, b: color.b * 0.9 / top)
        }
        while color.luminance < 0.32 { color = color.lighter(0.12) }
        return color
    }

    /// L'image réduite à un petit carré de pixels RGBA.
    static func pixels(of image: CGImage, side: Int = 40) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: side * side * 4)
        data.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return data
    }
}

/// Ce qu'on entend, résumé en quelques barres (graves à gauche, aigus à droite).
enum Spectrum {
    /// Échantillons analysés à la fois (puissance de deux).
    static let size = 1024
    /// Nouveaux échantillons entre deux analyses : les fenêtres se chevauchent, une mesure toutes
    /// les 11 ms, pour nourrir un écran rapide.
    static let hop = 512
    static let count = 6
    /// Sur batterie : des paquets de 40 millisecondes environ, une mesure par paquet.
    static func packet(sampleRate: Double) -> UInt32 { sampleRate > 60_000 ? 4096 : 2048 }

    /// Niveau de chaque bande en décibels (0 : pleine puissance), pour les `size` derniers échantillons.
    static func levels(_ samples: [Float], sampleRate: Double) -> [Float] {
        var result = [Float](repeating: -180, count: count)
        guard samples.count >= size, sampleRate > 0 else { return result }
        var re = [Float](repeating: 0, count: size)
        var im = [Float](repeating: 0, count: size)
        let start = samples.count - size
        for i in 0..<size {
            let window = 0.5 - 0.5 * cos(2 * Float.pi * Float(i) / Float(size - 1))
            re[i] = samples[start + i] * window
        }
        transform(&re, &im)
        let low = 60.0, high = 12_000.0
        for bar in 0..<count {
            let from = low * pow(high / low, Double(bar) / Double(count))
            let to = low * pow(high / low, Double(bar + 1) / Double(count))
            let first = max(1, Int(from * Double(size) / sampleRate))
            let last = min(size / 2, max(first + 1, Int(to * Double(size) / sampleRate)))
            guard first < last else { continue }
            var energy: Float = 0
            for k in first..<last { energy += re[k] * re[k] + im[k] * im[k] }
            let amplitude = energy.squareRoot() * 4 / Float(size)   // 1 : sinus à pleine puissance
            // La musique a peu d'aigus : on les relève de 3 dB par octave.
            result[bar] = 20 * log10(amplitude + 1e-9) + 3 * Float(log2(from / low))
        }
        return result
    }

    /// Les barres montent vite et redescendent en douceur, comme un vumètre. `elapsed` : le temps
    /// depuis l'image d'avant, pour le même mouvement à 60 et à 120 images par seconde.
    static func follow(_ current: [Float], _ target: [Float], elapsed: Double = 1.0 / 30) -> [Float] {
        let rise = Float(1 - pow(0.3, elapsed * 30)), fall = Float(1 - pow(0.75, elapsed * 30))
        return zip(current, target).map { now, wanted in
            let next = now + (wanted - now) * (wanted > now ? rise : fall)
            return next < 0.005 ? 0 : next
        }
    }

    /// Amplitude des barres selon le volume du Mac : son coupé, barres plates.
    static func gain(volume: Double) -> Float {
        guard volume > 0.001 else { return 0 }
        return Float(0.25 + 0.75 * min(1, volume).squareRoot())
    }

    /// Mouvement de secours quand le son n'est pas accessible : il ne suit pas la musique.
    static func imitation(at time: Double) -> [Float] {
        (0..<count).map { bar in
            let i = Double(bar)
            let value = 0.45 + 0.35 * sin(time * (5.3 + i * 0.9) + i * 1.7) * sin(time * 1.9 + i)
            return Float(value)
        }
    }

    /// Transformée de Fourier rapide, sur place.
    private static func transform(_ re: inout [Float], _ im: inout [Float]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j |= bit
            if i < j {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }
        var length = 2
        while length <= n {
            let angle = -2 * Float.pi / Float(length)
            let stepRe = cos(angle), stepIm = sin(angle)
            var start = 0
            while start < n {
                var wRe: Float = 1, wIm: Float = 0
                for k in 0..<length / 2 {
                    let a = start + k, b = a + length / 2
                    let tRe = re[b] * wRe - im[b] * wIm
                    let tIm = re[b] * wIm + im[b] * wRe
                    re[b] = re[a] - tRe
                    im[b] = im[a] - tIm
                    re[a] += tRe
                    im[a] += tIm
                    (wRe, wIm) = (wRe * stepRe - wIm * stepIm, wRe * stepIm + wIm * stepRe)
                }
                start += length
            }
            length <<= 1
        }
    }
}

/// Met chaque barre à l'échelle de ses moments forts récents : le rythme se voit
/// quel que soit le niveau du morceau. Le volume du Mac, lui, s'applique après.
struct BarScale {
    /// En dessous de ce niveau, un son reste petit au lieu d'être grossi.
    private static let quiet: Float = -36
    private var peaks = [Float](repeating: BarScale.quiet, count: Spectrum.count)

    /// `fall` : ce que la référence perd à chaque mesure, en décibels.
    mutating func heights(_ levels: [Float], fall: Float = 0.15) -> [Float] {
        var result = [Float](repeating: 0, count: peaks.count)
        for bar in 0..<min(levels.count, peaks.count) {
            peaks[bar] = max(levels[bar], peaks[bar] - fall, Self.quiet)
            result[bar] = min(1, max(0, 1 - (peaks[bar] - levels[bar]) / 24))
        }
        return result
    }
}

/// Recherche de pochette chez Apple (iTunes Search), quand Musique ne la donne pas.
enum StoreSearch {
    /// La plus grande que donne Apple, jusqu'à cette taille.
    static let size = "2000x2000bb"

    static func url(title: String, artist: String, country: String) -> URL? {
        url(term: artist.isEmpty ? simple(title) : "\(simple(artist)) \(simple(title))", entity: "song", country: country)
    }

    static func url(term: String, entity: String, country: String) -> URL? {
        var parts = URLComponents(string: "https://itunes.apple.com/search")
        parts?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "country", value: country),
        ]
        // Un « + » serait lu comme une espace.
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }

    /// Les recherches à faire, de la plus précise à la plus large.
    static func searches(title: String, artist: String, main: String, album: String, country: String) -> [URL] {
        // Apple ne connaît ici que les morceaux vendus sur l'iTunes Store ; Deezer complète, surtout pour le rap français.
        var made: [URL?] = [url(title: title, artist: artist, country: country), deezer("\(simple(main)) \(simple(title))")]
        if simple(main) != simple(artist) { made.append(url(title: title, artist: main, country: country)) }
        if !album.isEmpty { made.append(url(term: "\(simple(main)) \(simple(album))", entity: "album", country: country)) }
        if country != "us" {
            made.append(url(title: title, artist: main, country: "us"))
            if !album.isEmpty { made.append(url(term: "\(simple(main)) \(simple(album))", entity: "album", country: "us")) }
        }
        return made.compactMap { $0 }
    }

    private static func deezer(_ term: String) -> URL? {
        var parts = URLComponents(string: "https://api.deezer.com/search")
        parts?.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "limit", value: "25")]
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }

    /// La réponse de Deezer, avec les mêmes informations rangées autrement.
    private struct DeezerAnswer: Decodable {
        struct Named: Decodable { let name: String }
        struct Record: Decodable { let title: String; let cover_xl: String? }
        struct Song: Decodable { let title: String; let artist: Named; let album: Record }
        let data: [Song]
    }

    private static func items(in data: Data) -> [Item]? {
        if let apple = try? JSONDecoder().decode(Answer.self, from: data) { return apple.results }
        return (try? JSONDecoder().decode(DeezerAnswer.self, from: data))?.data.map {
            Item(trackName: $0.title, artistName: $0.artist.name, collectionName: $0.album.title,
                 artworkUrl100: $0.album.cover_xl?.replacingOccurrences(of: "1000x1000", with: "1400x1400"))
        }
    }

    private struct Item: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: String?
    }

    private struct Answer: Decodable {
        let results: [Item]
    }

    /// Adresse de la pochette. L'artiste doit être le bon, et le titre ou l'album aussi ; l'album l'emporte.
    static func artwork(in data: Data, title: String, artist: String, album: String) -> URL? {
        match(in: data, title: title, artist: artist, album: album)?.address
    }

    /// `exact` : c'est bien la pochette de cet album, pas celle d'un single ou d'une compilation.
    static func match(in data: Data, title: String, artist: String, album: String) -> (address: URL, exact: Bool)? {
        guard let results = items(in: data) else { return nil }
        let wantedTitle = plain(title), wantedArtist = plain(artist), wantedAlbum = plain(edition(album))
        var best: (score: Int, address: String)?
        for item in results {
            guard let address = item.artworkUrl100 else { continue }
            let foundTitle = plain(item.trackName ?? ""), foundArtist = plain(item.artistName ?? "")
            guard wantedArtist.isEmpty || foundArtist == wantedArtist
                    || (wantedArtist.count > 2 && foundArtist.contains(wantedArtist))
                    || (foundArtist.count > 2 && wantedArtist.contains(foundArtist)) else { continue }
            let sameTitle = !foundTitle.isEmpty && !wantedTitle.isEmpty
                && (foundTitle == wantedTitle || foundTitle.hasPrefix(wantedTitle + " ") || wantedTitle.hasPrefix(foundTitle + " "))
            let sameAlbum = !wantedAlbum.isEmpty && plain(edition(item.collectionName ?? "")) == wantedAlbum
            guard sameTitle || (sameAlbum && !wantedArtist.isEmpty) else { continue }
            let score = (sameAlbum ? 4 : 0) + (foundTitle == wantedTitle ? 2 : sameTitle ? 1 : 0)
            if score > (best?.score ?? -1) { best = (score, address) }
        }
        guard let found = best,
              let address = URL(string: found.address.replacingOccurrences(of: "100x100bb", with: size)) else { return nil }
        return (address, found.score >= 4 || wantedAlbum.isEmpty)
    }

    /// « Album - Single » et « Album - EP » : la même pochette que « Album ».
    private static func edition(_ album: String) -> String {
        album.replacingOccurrences(of: #"\s+-\s+(single|ep)$"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// Seulement les lettres et les chiffres : ni apostrophes différentes, ni « feat. », ni ponctuation.
    static func plain(_ text: String) -> String {
        let bare = simple(text).replacingOccurrences(of: #"\s(feat\.?|ft\.|featuring)\s.*$"#, with: "", options: .regularExpression)
        let spaced = bare.replacingOccurrences(of: "&", with: " ").replacingOccurrences(of: #"['’‘`´]"#, with: "", options: .regularExpression)
        let words = spaced.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        let joined = String(words).split(separator: " ").joined(separator: " ")
        return joined.isEmpty ? simple(text) : joined
    }

    /// Minuscules sans accents, sans les précisions entre parenthèses ou crochets.
    static func simple(_ text: String) -> String {
        let bare = text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "",
                                             options: .regularExpression)
        return (bare.isEmpty ? text : bare)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
