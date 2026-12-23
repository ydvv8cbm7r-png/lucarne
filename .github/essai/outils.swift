// Outils de l'essai « Plein écran, pour de vrai » (GitHub seulement, pas dans l'app).
import AppKit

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

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "annonce":
    // Une musique « en cours », comme l'app Musique la signale.
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.apple.Music.playerInfo"), object: nil,
        userInfo: ["Player State": "Playing", "Name": "Essai", "Artist": "Lucarne"],
        deliverImmediately: true)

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

default:
    print(state())
}
