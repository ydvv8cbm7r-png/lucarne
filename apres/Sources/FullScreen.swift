import AppKit
import ApplicationServices
import IOKit.pwr_mgt

/// Suit le plein écran sur l'écran de l'encoche (vidéo, jeu, présentation).
/// Aucune autorisation n'est nécessaire.
@MainActor
final class FullScreenWatcher: NSObject {
    var changed: (Bool) -> Void = { _ in }
    /// L'écran surveillé : celui de l'encoche.
    var screen: () -> NSScreen? = { nil }
    /// Appelé à chaque vérification.
    var looked: () -> Void = {}
    private(set) var active = false
    private var timer: Timer?

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(self, selector: #selector(soon), name: name, object: nil)
        }
        // Un plein écran « maison » (certains lecteurs, jeux) ne s'annonce pas : on revérifie.
        started = true
        rhythm()
        check()
    }

    private(set) var started = false
    /// Secondes entre deux vérifications ; nil : seulement quand macOS annonce un changement.
    var pause: Double? = 1 {
        didSet {
            guard pause != oldValue else { return }
            rhythm()
            // On regardait moins souvent, ou plus du tout : on vérifie tout de suite.
            if started, let pause = pause, pause < oldValue ?? .infinity {
                perform(#selector(check), with: nil, afterDelay: 0, inModes: [.common])
            }
        }
    }

    private func rhythm() {
        timer?.invalidate()
        timer = nil
        guard started, let pause = pause else { return }
        let made = Timer(timeInterval: pause, target: self, selector: #selector(check), userInfo: nil, repeats: true)
        made.tolerance = pause * 0.3
        RunLoop.main.add(made, forMode: .common)
        timer = made
    }

    /// Tout de suite, puis après l'animation de changement de bureau.
    @objc private func soon() {
        check()
        for delay in [0.35, 0.9] {
            perform(#selector(check), with: nil, afterDelay: delay, inModes: [.common])
        }
    }

    @objc func check() {
        let now = screen().map { Self.isFullScreen($0) } ?? false
        if now != active {
            active = now
            changed(now)
        }
        looked()
    }

    /// Une autre app empêche l'écran de s'éteindre : elle passe une vidéo, un jeu ou une présentation.
    static func screenHeld() -> Bool {
        var found: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&found) == kIOReturnSuccess,
              let list = found?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return FullScreenRule.held(list, except: ProcessInfo.processInfo.processIdentifier)
    }

    static func isFullScreen(_ screen: NSScreen) -> Bool {
        guard let id = displayID(screen) else { return false }
        if currentSpaceIsFullScreen(id) == true { return true }
        return frontWindowCovers(CGDisplayBounds(id))
    }

    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    /// Fonctions internes de macOS, cherchées à l'exécution : absentes, on se contente des fenêtres.
    private static let spaces: (connection: MainConnection, copy: CopySpaces)? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let connection = dlsym(everywhere, "CGSMainConnectionID"),
              let copy = dlsym(everywhere, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(copy, to: CopySpaces.self))
    }()

    /// Le bureau affiché sur cet écran est celui d'une app en plein écran. nil : inconnu.
    static func currentSpaceIsFullScreen(_ id: CGDirectDisplayID) -> Bool? {
        guard let found = spaces,
              let list = found.copy(found.connection())?.takeRetainedValue() as? [[String: Any]]
        else { return nil }
        let uuid = CGDisplayCreateUUIDFromDisplayID(id)
            .map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        return FullScreenRule.spaceIsFullScreen(list, display: uuid)
    }

    /// L'app au premier plan a une fenêtre qui couvre tout l'écran, encoche comprise.
    static func frontWindowCovers(_ bounds: CGRect) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              front.bundleIdentifier != "com.apple.finder",
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == front.processIdentifier,
                  ((window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1) >= 0,
                  ((window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0.5,
                  let raw = window[kCGWindowBounds as String],
                  let frame = CGRect(dictionaryRepresentation: raw as! CFDictionary) else { return false }
            return FullScreenRule.covers(frame, screen: bounds)
        }
    }
}
