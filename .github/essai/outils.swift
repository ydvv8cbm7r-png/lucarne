// Outils de l'essai « Plein écran, pour de vrai » (GitHub seulement, pas dans l'app).
import AppKit
import AVFoundation

typealias MainConnection = @convention(c) () -> Int32
typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

func windows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
}

/// Ce que macOS montre en ce moment, pour comprendre un échec.
func state() -> String {
    var spaces = "?"
    let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
    if let c = dlsym(everywhere, "CGSMainConnectionID"),
       let f = dlsym(everywhere, "CGSCopyManagedDisplaySpaces"),
       let list = unsafeBitCast(f, to: CopySpaces.self)(unsafeBitCast(c, to: MainConnection.self)())?
           .takeRetainedValue() as? [[String: Any]] {
        spaces = list.map { "type \(($0["Current Space"] as? [String: Any])?["type"] ?? "?")" }
            .joined(separator: ", ")
    }
    let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
    let shown = windows().map { window -> String in
        let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
        return "\(window[kCGWindowOwnerName as String] ?? "?") \(window[kCGWindowLayer as String] ?? "?") "
            + "\(bounds["Width"] ?? "?")x\(bounds["Height"] ?? "?")"
    }
    return "avant-plan \(front) ; bureau \(spaces) ; fenêtres \(shown.joined(separator: " | "))"
}

/// Une vue qui note les clics qu'elle reçoit.
final class Target: NSView {
    var record: (String) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let point = NSEvent.mouseLocation
        record("clic \(Int(point.x.rounded())) \(Int(((NSScreen.screens.first?.frame.maxY ?? 0) - point.y).rounded()))")
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "largeur":
    print(Int(NSScreen.screens.first?.frame.width ?? 0))

case "fond":
    // fond SECONDES FICHIER : une fenêtre ordinaire sur tout l'écran, qui note les clics reçus.
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let seconds = arguments.count > 1 ? Double(arguments[1]) ?? 20 : 20
    let file = URL(fileURLWithPath: arguments.count > 2 ? arguments[2] : "/tmp/clics.txt")
    DispatchQueue.main.async {
        guard let screen = NSScreen.screens.first else { exit(1) }
        let window = NSWindow(contentRect: screen.visibleFrame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.backgroundColor = .systemTeal
        let view = Target(frame: CGRect(origin: .zero, size: screen.visibleFrame.size))
        view.record = { line in
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + line + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        window.contentView = view
        window.setFrame(screen.visibleFrame, display: true)
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
    }
    app.run()

case "clic":
    // clic X Y : un vrai clic (origine en haut à gauche de l'écran).
    let point = CGPoint(x: Double(arguments[1]) ?? 0, y: Double(arguments[2]) ?? 0)
    CGWarpMouseCursorPosition(point)
    CGAssociateMouseAndMouseCursorPosition(1)
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(80_000)
    }

case "annonce":
    // Une musique « en cours », comme l'app Musique la signale.
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.apple.Music.playerInfo"), object: nil,
        userInfo: ["Player State": "Playing", "Name": arguments.count > 1 ? arguments[1] : "Essai",
                   "Artist": arguments.count > 2 ? arguments[2] : "Lucarne",
                   "Album": arguments.count > 3 ? arguments[3] : ""],
        deliverImmediately: true)

case "mouvement":
    print(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "réduit" : "complet")

case "arret":
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.apple.Music.playerInfo"), object: nil,
        userInfo: ["Player State": "Stopped"], deliverImmediately: true)

case "attendre":
    // attendre NOM SECONDES : une fenêtre ordinaire de cette app est à l'écran.
    let name = arguments.count > 1 ? arguments[1] : ""
    let limit = Date().addingTimeInterval(arguments.count > 2 ? Double(arguments[2]) ?? 30 : 30)
    let start = Date()
    while Date() < limit {
        let found = windows().contains { window in
            window[kCGWindowOwnerName as String] as? String == name
                && (window[kCGWindowLayer as String] as? Int) == 0
                && ((window[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0) > 200
        }
        if found {
            print("Fenêtre de \(name) après \(Int(Date().timeIntervalSince(start))) s")
            exit(0)
        }
        Thread.sleep(forTimeInterval: 1)
    }
    print("Pas de fenêtre de \(name). \(state())")
    exit(1)

case "couvrir":
    // Comme un lecteur au plein écran « maison » : une fenêtre sans bord qui couvre tout.
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let seconds = arguments.count > 1 ? Double(arguments[1]) ?? 10 : 10
    DispatchQueue.main.async {
        guard let screen = NSScreen.screens.first else { exit(1) }
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.backgroundColor = .systemIndigo
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        window.setFrame(screen.frame, display: true)
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
    }
    app.run()

case "natif":
    // natif SECONDES : une fenêtre qui passe dans le vrai plein écran de macOS, comme Safari.
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let seconds = arguments.count > 1 ? Double(arguments[1]) ?? 20 : 20
    print("natif")
    DispatchQueue.main.async {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 600),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.backgroundColor = .systemTeal
        window.collectionBehavior = [.fullScreenPrimary]
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        // Le passage en plein écran échoue parfois sur ces machines : on insiste, sans jamais en sortir.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            if !window.styleMask.contains(.fullScreen) {
                NSApplication.shared.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                window.toggleFullScreen(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
    }
    app.run()

case "souris":
    // souris X Y : déplace la souris (origine en haut à gauche de l'écran).
    let point = CGPoint(x: Double(arguments[1]) ?? 0, y: Double(arguments[2]) ?? 0)
    CGWarpMouseCursorPosition(point)
    CGAssociateMouseAndMouseCursorPosition(1)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point,
            mouseButton: .left)?.post(tap: .cghidEventTap)

case "planche":
    // planche FILM PNG : les images où le haut de l'écran change, numérotées, en planche.
    let asset = AVURLAsset(url: URL(fileURLWithPath: arguments[1]))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let duration = CMTimeGetSeconds(asset.duration)
    func small(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 170 * 68)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: 170, height: 68, bitsPerComponent: 8,
                                    bytesPerRow: 170, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 170, height: 68))
        }
        return data
    }
    var kept: [(Double, CGImage)] = []
    var previous: [UInt8] = []
    var time = 0.0, seen = 0
    while time < duration {
        if let frame = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600),
                                                  actualTime: nil),
           let top = frame.cropping(to: CGRect(x: frame.width / 2 - 340, y: 0, width: 680, height: 272)) {
            seen += 1
            let now = small(top)
            let moved = previous.isEmpty ? 999 : zip(now, previous).filter { abs(Int($0) - Int($1)) > 12 }.count
            if moved > 6 { kept.append((time, top)); previous = now }
        }
        time += 1.0 / 60
    }
    print("durée \(duration) s, images lues \(seen), images qui changent \(kept.count)")
    let shown = Array(kept.prefix(96))
    let columns = 4, cell = CGSize(width: 340, height: 136)
    let rows = max(1, (shown.count + columns - 1) / columns)
    let sheet = NSImage(size: NSSize(width: CGFloat(columns) * (cell.width + 4),
                                     height: CGFloat(rows) * (cell.height + 4)), flipped: true) { rect in
        NSColor(white: 0.55, alpha: 1).setFill()
        rect.fill()
        for (index, item) in shown.enumerated() {
            let origin = CGPoint(x: CGFloat(index % columns) * (cell.width + 4),
                                 y: CGFloat(index / columns) * (cell.height + 4))
            NSImage(cgImage: item.1, size: cell).draw(in: CGRect(origin: origin, size: cell),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            (String(format: "%d  %.3f s", index, item.0) as NSString).draw(
                at: CGPoint(x: origin.x + 4, y: origin.y + cell.height - 16),
                withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
                                 .foregroundColor: NSColor.systemGreen])
        }
        return true
    }
    if let tiff = sheet.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
       let png = bitmap.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: arguments[2]))
    }

case "bande":
    // bande FILM PNG : l'encoche et son contour, à chaque image qui change.
    let asset = AVURLAsset(url: URL(fileURLWithPath: arguments[1]))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let duration = CMTimeGetSeconds(asset.duration)
    let screen = NSScreen.screens.first?.frame.width ?? 1920
    let cell = CGSize(width: 320, height: 44)
    var kept: [(Double, CGImage)] = []
    var previous: [UInt8] = []
    var time = 0.0
    while time < duration {
        if let frame = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600),
                                                  actualTime: nil) {
            let scale = CGFloat(frame.width) / screen
            let area = CGRect(x: CGFloat(frame.width) / 2 - 160 * scale, y: 0,
                              width: cell.width * scale, height: cell.height * scale)
            if let top = frame.cropping(to: area) {
                var data = [UInt8](repeating: 0, count: 320 * 44 * 4)
                data.withUnsafeMutableBytes { raw in
                    let context = CGContext(data: raw.baseAddress, width: 320, height: 44, bitsPerComponent: 8,
                                            bytesPerRow: 320 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    context?.draw(top, in: CGRect(x: 0, y: 0, width: 320, height: 44))
                }
                let moved = previous.isEmpty ? 999
                    : zip(data, previous).filter { abs(Int($0) - Int($1)) > 24 }.count
                if moved > 12 { kept.append((time, top)); previous = data }
            }
        }
        time += 1.0 / 30
    }
    print("durée \(duration) s, images qui changent \(kept.count)")
    let shown = Array(kept.prefix(150))
    let columns = 3
    let rows = max(1, (shown.count + columns - 1) / columns)
    let sheet = NSImage(size: NSSize(width: CGFloat(columns) * (cell.width + 52),
                                     height: CGFloat(rows) * (cell.height + 4)), flipped: true) { rect in
        NSColor(white: 0.35, alpha: 1).setFill()
        rect.fill()
        for (index, item) in shown.enumerated() {
            let origin = CGPoint(x: CGFloat(index % columns) * (cell.width + 52),
                                 y: CGFloat(index / columns) * (cell.height + 4))
            NSImage(cgImage: item.1, size: cell).draw(in: CGRect(origin: origin, size: cell),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            (String(format: "%.2f", item.0) as NSString).draw(
                at: CGPoint(x: origin.x + cell.width + 6, y: origin.y + 14),
                withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                                 .foregroundColor: NSColor.white])
        }
        return true
    }
    if let tiff = sheet.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
       let png = bitmap.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: arguments[2]))
    }

default:
    print(state())
}
