import AppKit
final class D: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    func say(_ t: String) { FileHandle.standardError.write((String(format: "%.1f ", ProcessInfo.processInfo.systemUptime) + t + "\n").data(using: .utf8)!) }
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 600), styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Faux Safari"; window.backgroundColor = .systemTeal; window.delegate = self
        window.collectionBehavior = [.fullScreenPrimary]; window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        for t in [3.0, 25.0] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if !self.window.styleMask.contains(.fullScreen) { self.say("bascule"); self.window.toggleFullScreen(nil) } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 110) { exit(0) }
    }
    func windowWillEnterFullScreen(_ n: Notification) { say("va entrer") }
    func windowDidEnterFullScreen(_ n: Notification) { say("entrée faite") }
    func windowDidFailToEnterFullScreen(_ w: NSWindow) { say("échec d'entrée") }
    func windowDidExitFullScreen(_ n: Notification) { say("sortie") }
}
let app = NSApplication.shared; let d = D(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
