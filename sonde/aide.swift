// Aide pour la sonde : une app ordinaire avec une fenêtre dans l'état demandé.
import AppKit

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ note: Notification) {
        let mode = CommandLine.arguments.dropFirst().first ?? "bureau"
        let screen = NSScreen.screens[0]
        let style: NSWindow.StyleMask = mode == "sansbord" ? [.borderless] : [.titled, .closable, .resizable]
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 400),
                          styleMask: style, backing: .buffered, defer: false)
        window.backgroundColor = .systemBlue
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.say("état") }
        switch mode {
        case "agrandie": window.setFrame(screen.visibleFrame, display: true)
        case "sansbord":
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            window.setFrame(screen.frame, display: true)
        case "plein":
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.window.toggleFullScreen(nil) }
        default: break
        }
    }

    func say(_ what: String) {
        let line = "AIDE \(what) : plein=\(window.styleMask.contains(.fullScreen)) surLeBureauActif=\(window.isOnActiveSpace) actif=\(NSApp.isActive) cadre=\(window.frame)\n"
        let url = URL(fileURLWithPath: "/tmp/aide.log")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line).write(to: url, atomically: true, encoding: .utf8)
    }
    func windowWillEnterFullScreen(_ note: Notification) { say("entre") }
    func windowDidEnterFullScreen(_ note: Notification) { say("entré") }
    func windowDidExitFullScreen(_ note: Notification) { say("sorti") }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { say("échec") }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = Delegate()
app.delegate = delegate
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { app.terminate(nil) }
app.run()
