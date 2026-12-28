import AppKit
import ApplicationServices

/// Une app occupe-t-elle tout l'écran intégré (vidéo, jeu, présentation) ?
/// Aucune autorisation n'est nécessaire.
@MainActor
enum FullScreen {
    private static var last = (value: false, at: -10.0)

    /// Réponse gardée une demi-seconde : un glissement demande souvent.
    static func onBuiltInScreen() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now - last.at < 0.5 { return last.value }
        last = (detect(), now)
        return last.value
    }

    /// Pour l'essai : le bureau affiché est celui d'une app en vrai plein écran, à l'instant.
    static var trulyFull: Bool { spaceIsFullScreen(CGMainDisplayID()) }

    private static func detect() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return false }
        let builtIn = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 })
        let id: CGDirectDisplayID = builtIn ?? CGMainDisplayID()
        return spaceIsFullScreen(id) || frontWindowCovers(CGDisplayBounds(id))
    }

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    /// Le bureau affiché est celui d'une app en plein écran (fonctions internes de macOS).
    private static func spaceIsFullScreen(_ id: CGDirectDisplayID) -> Bool {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let connection = dlsym(everywhere, "CGSMainConnectionID"),
              let copy = dlsym(everywhere, "CGSCopyManagedDisplaySpaces") else { return false }
        let main = unsafeBitCast(connection, to: MainConnection.self)
        let spaces = unsafeBitCast(copy, to: CopySpaces.self)
        guard let list = spaces(main())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let uuid = CGDisplayCreateUUIDFromDisplayID(id)
            .map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        let mine = list.first { uuid != nil && $0["Display Identifier"] as? String == uuid }
            ?? list.first { $0["Display Identifier"] as? String == "Main" }
            ?? (list.count == 1 ? list.first : nil)
        return (mine?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }

    /// Un lecteur au plein écran « maison » : une fenêtre qui couvre tout, encoche comprise.
    private static func frontWindowCovers(_ screen: CGRect) -> Bool {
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
            return frame.minX <= screen.minX + 1 && frame.minY <= screen.minY + 1
                && frame.maxX >= screen.maxX - 1 && frame.maxY >= screen.maxY - 1
        }
    }
}
