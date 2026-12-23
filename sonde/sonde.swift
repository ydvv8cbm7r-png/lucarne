// Sonde : ce qu'une app en arrière-plan voit du plein écran.
import AppKit

typealias MainConnection = @convention(c) () -> Int32
typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

func spaces() -> String {
    let lib = dlopen(nil, RTLD_LAZY)
    guard let c = dlsym(lib, "CGSMainConnectionID"),
          let f = dlsym(lib, "CGSCopyManagedDisplaySpaces") else { return "fonctions absentes" }
    let connection = unsafeBitCast(c, to: MainConnection.self)()
    guard let list = unsafeBitCast(f, to: CopySpaces.self)(connection)?.takeRetainedValue() as? [[String: Any]]
    else { return "vide" }
    return list.map { display in
        let id = display["Display Identifier"] as? String ?? "?"
        let current = display["Current Space"] as? [String: Any]
        let all = (display["Spaces"] as? [[String: Any]] ?? []).map { "\($0["type"] ?? "?")" }
        return "\(id) type=\(current?["type"] ?? "?") tous=\(all)"
    }.joined(separator: " | ")
}

func report() {
    let screen = NSScreen.screens[0]
    print("écran \(screen.frame) visible \(screen.visibleFrame) encoche \(screen.safeAreaInsets.top)")
    let front = NSWorkspace.shared.frontmostApplication
    print("avant-plan \(front?.localizedName ?? "?") pid \(front?.processIdentifier ?? 0)")
    let options = NSApp.currentSystemPresentationOptions
    print("options système \(options.rawValue) plein=\(options.contains(.fullScreen)) masqueMenu=\(options.contains(.autoHideMenuBar)) sansMenu=\(options.contains(.hideMenuBar))")
    print("espaces \(spaces())")
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list {
        var rect = CGRect.zero
        if let b = w[kCGWindowBounds as String] { rect = CGRect(dictionaryRepresentation: b as! CFDictionary) ?? .zero }
        if rect.width < 100 { continue }
        print("  \(w[kCGWindowOwnerName as String] ?? "?") couche \(w[kCGWindowLayer as String] ?? "?") alpha \(w[kCGWindowAlpha as String] ?? "?") \(rect)")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { report(); exit(0) }
app.run()
