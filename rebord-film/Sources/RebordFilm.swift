// Ajout temporaire pour le film publicitaire : le panneau de Rebord et sa bulle,
// image par image, d'après film/rebord.json.
import AppKit
import SwiftUI

final class RebordFilm: ObservableObject, @unchecked Sendable {
    static let shared = RebordFilm()
    var on = false
    var touch = 1.0
    @Published var tick = 0
}

struct RebordScript: Decodable {
    struct Frame: Decodable {
        let f: Int
        let x: Double
        let y: Double
        let touch: Double
        let edge: String?
        let volume: Double
        let brightness: Double
        let keyboard: Double
    }
    struct Bubble: Decodable {
        let kind: String
        let value: Double?
        let jumps: Int?
        let current: Double?
        let duration: Double?
    }
    let panel: [Frame]
    let hud: [Bubble]
    let essai: [Int]
}

final class RebordSink {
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

@MainActor
func rebordCapture(_ view: NSView, scale: CGFloat) -> NSBitmapImageRep {
    let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)!
    rep.size = view.bounds.size
    memset(rep.bitmapData!, 0, w * h * 4)
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
}

final class RebordWindow: NSWindow {
    var factor: CGFloat = 4
    override var backingScaleFactor: CGFloat { factor }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@MainActor
func rebordWindow<Content: View>(_ content: Content, size: CGSize) -> (NSWindow, NSHostingView<Content>) {
    let host = NSHostingView(rootView: content)
    host.sizingOptions = []
    host.frame = NSRect(origin: .zero, size: size)
    let window = RebordWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = .clear
    window.isOpaque = false
    window.contentView = host
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
    return (window, host)
}

@MainActor
enum RebordDirector {
    static func run(model: AppModel, live: LiveTouch, updater: Updater, output: String) async {
        setvbuf(stdout, nil, _IONBF, 0)
        print("FILM départ")
        do { try await film(model: model, live: live, updater: updater, output: output) }
        catch { print("FILM erreur : \(error)"); exit(1) }
        print("FILM Rebord terminé")
        exit(0)
    }

    private static func film(model: AppModel, live: LiveTouch, updater: Updater, output: String) async throws {
        let env = ProcessInfo.processInfo.environment
        let script = try JSONDecoder().decode(RebordScript.self,
                                              from: Data(contentsOf: URL(fileURLWithPath: env["FILM_SCRIPT"]!)))
        let film = RebordFilm.shared
        film.on = true
        model.trackpadFound = true
        model.canPressKeys = true
        model.enabled = true

        func apply(_ f: RebordScript.Frame) {
            film.touch = f.touch
            model.record(.volume, f.volume)
            model.record(.brightness, f.brightness)
            model.record(.keyboard, f.keyboard)
            live.finger = CGPoint(x: f.x, y: f.y)
            switch f.edge {
            case "left"?: live.edge = .left
            case "right"?: live.edge = .right
            case "top"?: live.edge = .top
            case "bottom"?: live.edge = .bottom
            default: live.edge = nil
            }
            film.tick += 1
        }

        apply(script.panel[0])
        let panel = PanelView(model: model, live: live, updater: updater)
            .background(Color(red: 0.13, green: 0.13, blue: 0.14))
        let probe = NSHostingView(rootView: panel)
        let size = probe.fittingSize
        print("FILM panneau \(Int(size.width))×\(Int(size.height))")
        let (window, host) = rebordWindow(panel, size: size)
        let chosen: [Int] = env["FILM_FRAMES"] == "essai" ? script.essai : Array(0..<script.panel.count)
        let scale: CGFloat = 3
        let w = Int(size.width * scale) / 2 * 2, h = Int(size.height * scale)
        let sink = try RebordSink(ffmpeg: env["FILM_FFMPEG"]!, to: output + "/rebord.mp4", width: w, height: h)
        var first = true
        for index in chosen {
            apply(script.panel[index])
            try await Task.sleep(nanoseconds: first ? 1_500_000_000 : 12_000_000)
            host.layoutSubtreeIfNeeded()
            host.needsDisplay = true
            CATransaction.flush()
            try await Task.sleep(nanoseconds: first ? 300_000_000 : 8_000_000)
            if env["FILM_FRAMES"] == "essai" { print("FILM capture \(index)") }
            try sink.add(rebordCapture(host, scale: scale))
            if env["FILM_FRAMES"] == "essai" { print("FILM écrit \(index)") }
            first = false
        }
        try sink.close()
        _ = window

        // La bulle, pour le montage : le verre est dessiné à la composition.
        let bubble = HUDModel()
        let (small, page) = rebordWindow(HUDView(model: bubble), size: hudSize)
        for (i, b) in script.hud.enumerated() {
            switch b.kind {
            case "video":
                bubble.content = .video(jumps: b.jumps ?? 1,
                                        position: VideoPosition(current: b.current ?? 0, duration: b.duration ?? 1))
            case "brightness": bubble.content = .level(.brightness, b.value)
            case "keyboard": bubble.content = .level(.keyboard, b.value)
            default: bubble.content = .level(.volume, b.value)
            }
            try await Task.sleep(nanoseconds: 800_000_000)
            page.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let picture = rebordCapture(page, scale: 4)
            try picture.representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: output + "/bulle\(i).png"))
        }
        _ = small
    }
}
