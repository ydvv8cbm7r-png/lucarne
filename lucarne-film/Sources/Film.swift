// Ajout temporaire pour le film publicitaire : l'app affiche, image par image, l'état
// décrit par film/lucarne.json, et chaque image est capturée à 4× dans une vidéo.
import AppKit
import SwiftUI
import CoreImage

/// Les valeurs fixées pour l'image en cours, à la place du temps réel.
final class Film: ObservableObject, @unchecked Sendable {
    static let shared = Film()
    var on = false
    @Published var tick = 0
    var shape: CGSize? = nil
    var radii: [CGFloat]? = nil
    var shadow: Double? = nil
    var wings: Double? = nil
    var panel = false
    var scale: CGFloat? = nil
    var opacity: Double? = nil
    var banner: Double? = nil
    var lit: CGFloat? = nil
    var angle: Double? = nil
    var phase: Double? = nil
    var pop: CGFloat = 1
    var reveals: [Double] = []
    var tiles: [Double] = []
    private var glows: [String: NSImage] = [:]
    private let context = CIContext()

    func reveal(_ order: Int) -> Double { order < reveals.count ? reveals[order] : 1 }
    func tile(_ index: Int) -> CGFloat { index < tiles.count ? CGFloat(tiles[index]) : 1 }

    /// La lumière sous la pochette, floutée d'avance : hors écran, le flou de SwiftUI
    /// n'est pas dessiné et une copie nette dépassait sous la platine.
    func glow(_ image: NSImage, side: CGFloat, corner: CGFloat, radius: CGFloat) -> NSImage {
        let key = "\(ObjectIdentifier(image).hashValue)-\(Int(side))-\(Int(corner))"
        if let found = glows[key] { return found }
        let pad = 3 * radius, total = side + 2 * pad
        let s: CGFloat = 2
        let n = Int(total * s)
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let box = CGRect(x: pad * s, y: pad * s, width: side * s, height: side * s)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: min(corner * s, box.width / 2),
                           cornerHeight: min(corner * s, box.height / 2), transform: nil))
        ctx.clip()
        if let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(picture, in: box)
        }
        let input = CIImage(cgImage: ctx.makeImage()!)
        let blurred = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius * s * 0.75])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.4])
            .cropped(to: input.extent)
        let result = NSImage(cgImage: context.createCGImage(blurred, from: input.extent)!,
                             size: NSSize(width: total, height: total))
        glows[key] = result
        return result
    }
}

// MARK: Le scénario

struct FilmScript: Decodable {
    struct Track: Decodable { let title: String; let artist: String; let album: String; let cover: String; let duration: Double }
    struct Event: Decodable { let title: String; let minutes: Double }
    struct Frame: Decodable {
        let state: String
        let activity: String?
        let value: Double?
        let jumps: Int?
        let video: [Double]?
        let percent: Int
        let plugged: Bool
        let banner: String?
        let track: Int
        let cover: String
        let spectrum: String
        let bars: [Float]
        let angle: Double
        let phase: Double
        let position: Double
        let shape: [CGFloat]
        let radii: [CGFloat]
        let shadow: Double
        let wings: Double
        let panel: Bool
        let scale: CGFloat
        let opacity: Double
        let bannerOpacity: Double
        let reveals: [Double]
        let lit: CGFloat
        let pop: CGFloat
        let tiles: [Double]
        let music: Bool
        let files: Bool
        let agenda: Bool
        let mirror: Bool
        let mirrorOn: Bool
        let dropping: Bool
        let shelf: Int
    }
    let tracks: [Track]
    let events: [Event]
    let files: [String]
    let essai: [Int]
    let frames: [Frame]
}

/// Écrit les images dans ffmpeg : couleurs (prémultipliées) en haut, transparence en bas.
final class VideoSink {
    private let process = Process()
    private let pipe = Pipe()
    let width: Int, height: Int
    private var stacked: [UInt8]

    init(ffmpeg: String, to output: String, width: Int, height: Int) throws {
        self.width = width
        self.height = height
        stacked = [UInt8](repeating: 0, count: width * height * 2 * 3)
        signal(SIGPIPE, SIG_IGN)
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
                             "-s", "\(width)x\(height * 2)", "-r", "30", "-i", "-",
                             "-c:v", "libx264rgb", "-crf", "16", "-preset", "medium", "-g", "150", output]
        process.standardInput = pipe
        try process.run()
    }

    func add(_ rep: NSBitmapImageRep) throws {
        let w = width, h = height, row = rep.bytesPerRow
        let source = rep.bitmapData!
        stacked.withUnsafeMutableBufferPointer { out in
            let top = out.baseAddress!
            let bottom = top + w * h * 3
            for y in 0..<h {
                var p = source + y * row
                var o = y * w * 3
                for _ in 0..<w {
                    top[o] = p[0]; top[o + 1] = p[1]; top[o + 2] = p[2]
                    let a = p[3]
                    bottom[o] = a; bottom[o + 1] = a; bottom[o + 2] = a
                    p += 4; o += 3
                }
            }
        }
        try pipe.fileHandleForWriting.write(contentsOf: Data(stacked))
    }

    func close() throws {
        try pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 { print("FILM ffmpeg a échoué : \(process.terminationStatus)"); exit(1) }
    }
}

/// Une image de la vue, à `scale` fois sa taille, fond transparent.
@MainActor
func filmCapture(_ view: NSView, scale: CGFloat) -> NSBitmapImageRep {
    let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)!
    rep.size = view.bounds.size
    memset(rep.bitmapData!, 0, w * h * 4)
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
}

/// Les écrans des Mac de GitHub sont en 1× : sans ça, le texte est dessiné petit puis agrandi (flou).
final class SharpWindow: NSWindow {
    var factor: CGFloat = 4
    override var backingScaleFactor: CGFloat { factor }
}

@MainActor
func layerScales(_ layer: CALayer?, into found: inout [CGFloat: Int]) {
    guard let layer = layer else { return }
    found[layer.contentsScale, default: 0] += 1
    for child in layer.sublayers ?? [] { layerScales(child, into: &found) }
}

@MainActor
func filmWindow<Content: View>(_ content: Content, size: CGSize, factor: CGFloat = 4) -> (NSWindow, NSHostingView<Content>) {
    let host = NSHostingView(rootView: content)
    host.sizingOptions = []
    host.safeAreaRegions = []
    host.frame = NSRect(origin: .zero, size: size)
    let window = SharpWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.factor = factor
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = .clear
    window.isOpaque = false
    window.contentView = host
    window.orderFrontRegardless()
    return (window, host)
}

@MainActor
enum Director {
    static func run(model: NotchModel, output: String) async {
        setvbuf(stdout, nil, _IONBF, 0)
        print("FILM départ")
        do { try await film(model: model, output: output) }
        catch { print("FILM erreur : \(error)"); exit(1) }
        print("FILM terminé")
        exit(0)
    }

    private static func film(model: NotchModel, output: String) async throws {
        let env = ProcessInfo.processInfo.environment
        let assets = URL(fileURLWithPath: env["FILM_ASSETS"]!)
        let script = try JSONDecoder().decode(FilmScript.self,
                                              from: Data(contentsOf: URL(fileURLWithPath: env["FILM_SCRIPT"]!)))
        print("FILM scénario : \(script.frames.count) images")
        let film = Film.shared
        film.on = true

        model.showCover = true; model.followSound = true; model.showLevels = true; model.showBattery = true
        model.musicWings = true; model.quietInFullScreen = false
        model.geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1470, height: 956),
                                       notch: CGSize(width: 190, height: 32), real: true)

        let covers: [ArtworkLoader.Found] = script.tracks.map { track in
            ArtworkLoader.Found(NSImage(contentsOf: assets.appendingPathComponent(track.cover))!)!
        }
        for (i, found) in covers.enumerated() {
            print("FILM couleur \(i) : \(found.tint.r) \(found.tint.g) \(found.tint.b)")
        }

        // Des fichiers inventés pour le plateau, avec leurs aperçus.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plateau")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        for (i, name) in script.files.enumerated() {
            let url = folder.appendingPathComponent(name)
            try "x".write(to: url, atomically: true, encoding: .utf8)
            urls.append(url)
            model.thumbnails.images[url] = NSImage(contentsOf: assets.appendingPathComponent("fichier\(i + 1).png"))!
            model.thumbnails.asked.insert(url)
        }

        let now = Date()
        model.events = script.events.map { event in
            let start = now.addingTimeInterval(event.minutes * 60)
            return NextEvent(title: event.title, start: start, end: start.addingTimeInterval(3600))
        }
        model.agendaAccess = .granted

        let size = model.geometry.windowSize
        print("FILM fenêtre \(Int(size.width))×\(Int(size.height))")
        print("FILM création de la fenêtre")
        let (window, host) = filmWindow(NotchView(model: model), size: size)
        print("FILM fenêtre créée, échelle \(window.backingScaleFactor), écran \(NSScreen.main?.backingScaleFactor ?? 0)")
        let chosen: [Int] = env["FILM_FRAMES"] == "essai" ? script.essai : Array(0..<script.frames.count)
        let scale: CGFloat = 4
        let sink = try VideoSink(ffmpeg: env["FILM_FFMPEG"]!, to: output + "/lucarne.mp4",
                                 width: Int(size.width * scale), height: Int(size.height * scale))

        var first = true
        for (count, index) in chosen.enumerated() {
            apply(script.frames[index], script: script, covers: covers, urls: urls, model: model)
            film.tick += 1
            model.objectWillChange.send()
            try await Task.sleep(nanoseconds: first ? 1_500_000_000 : 12_000_000)
            host.layoutSubtreeIfNeeded()
            host.needsDisplay = true
            CATransaction.flush()
            try await Task.sleep(nanoseconds: first ? 300_000_000 : 8_000_000)
            if env["FILM_FRAMES"] == "essai" { print("FILM capture \(index)") }
            try sink.add(filmCapture(host, scale: scale))
            if env["FILM_FRAMES"] == "essai" {
                print("FILM écrit \(index)")
                if index == script.essai[12] || index == script.essai[19] {
                    var found: [CGFloat: Int] = [:]
                    layerScales(host.layer, into: &found)
                    print("FILM échelles des calques : \(found)")
                    // Comparaison : le rendu vectoriel de SwiftUI.
                    let renderer = ImageRenderer(content: NotchView(model: model)
                        .frame(width: size.width, height: size.height)
                        .environment(\.colorScheme, .dark))
                    renderer.scale = scale
                    if let cg = renderer.cgImage {
                        let rep = NSBitmapImageRep(cgImage: cg)
                        try rep.representation(using: .png, properties: [:])!
                            .write(to: URL(fileURLWithPath: output + "/vecteur\(index).png"))
                    }
                }
            }
            first = false
            if count % 100 == 0 { print("FILM image \(count)/\(chosen.count)") }
        }
        try sink.close()
        _ = window

        // La fenêtre des réglages, pour une image du montage.
        model.rebordRunning = true
        model.coverStyle = .turntable; model.spectrumStyle = .bars; model.showFiles = true
        let (settings, page) = filmWindow(SettingsView(model: model, updater: Updater()),
                                          size: CGSize(width: 440, height: 700))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        page.layoutSubtreeIfNeeded()
        let picture = filmCapture(page, scale: 3)
        try picture.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: output + "/reglages.png"))
        _ = settings
    }

    private static func apply(_ f: FilmScript.Frame, script: FilmScript, covers: [ArtworkLoader.Found],
                              urls: [URL], model: NotchModel) {
        if model.showMusic != f.music { model.showMusic = f.music }
        if model.showFiles != f.files { model.showFiles = f.files }
        if model.showAgenda != f.agenda { model.showAgenda = f.agenda }
        if model.showMirror != f.mirror { model.showMirror = f.mirror }
        if model.mirrorOn != f.mirrorOn { model.mirrorOn = f.mirrorOn }
        model.coverStyle = CoverStyle(rawValue: f.cover)!
        model.spectrumStyle = SpectrumStyle(rawValue: f.spectrum)!
        let track = script.tracks[f.track]
        model.track = NowPlaying(title: track.title, artist: track.artist, album: track.album,
                                 playing: true, source: "Musique")
        model.cover = covers[f.track].image
        model.tint = covers[f.track].tint
        model.playback = Playback(position: f.position, duration: track.duration, read: 0, playing: false)
        model.battery = BatteryState(percent: f.percent, charging: f.plugged, plugged: f.plugged)
        model.state = f.state == "open" ? .open : f.state == "activity" ? .activity : .closed
        let activity: Activity?
        switch f.activity {
        case "volume"?: activity = .level(LevelNotice(kind: .volume, value: f.value ?? 0))
        case "brightness"?: activity = .level(LevelNotice(kind: .brightness, value: f.value ?? 0))
        case "keyboard"?: activity = .level(LevelNotice(kind: .keyboard, value: f.value ?? 0))
        case "video"?:
            activity = .video(VideoNotice(jumps: f.jumps ?? 1, current: f.video?[0], duration: f.video?[1]))
        case "charge"?: activity = .charge(BatteryState(percent: f.percent, charging: f.plugged, plugged: f.plugged))
        case "music"?: activity = .music
        default: activity = nil
        }
        model.activity = activity
        if let activity = activity { model.lastActivity = activity }
        switch f.banner {
        case "song"?: model.banner = .song(title: track.title, artist: track.artist)
        case "video"?: model.banner = .video(current: f.video?[0] ?? 0, duration: f.video?[1] ?? 1)
        default: model.banner = nil
        }
        model.shelf = Array(urls.prefix(f.shelf))
        model.dropping = f.dropping
        model.meter.bars = f.bars

        let film = Film.shared
        film.shape = CGSize(width: f.shape[0], height: f.shape[1])
        film.radii = f.radii
        film.shadow = f.shadow
        film.wings = f.wings
        film.panel = f.panel
        film.scale = f.scale
        film.opacity = f.opacity
        film.banner = f.bannerOpacity
        film.lit = f.lit
        film.angle = f.angle
        film.phase = f.phase
        film.pop = f.pop
        film.reveals = f.reveals
        film.tiles = f.tiles
    }
}
