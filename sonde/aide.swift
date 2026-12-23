// Aide pour la sonde : une app ordinaire avec une fenêtre dans l'état demandé.
import AppKit

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ note: Notification) {
        let mode = CommandLine.arguments.dropFirst().first ?? "bureau"
        let screen = NSScreen.screens[0]
        let style: NSWindow.StyleMask = mode == "sansbord" ? [.borderless] : [.titled, .closable, .resizable]
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 400),
                          styleMask: style, backing: .buffered, defer: false)
        window.backgroundColor = .systemBlue
        window.collectionBehavior = [.fullScreenPrimary]
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = Delegate()
app.delegate = delegate
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { app.terminate(nil) }
app.run()
