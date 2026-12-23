import AppKit
import ApplicationServices
import CoreServices
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication ne retient pas son délégué : on le garde en vie.
        withExtendedLifetime(delegate) { app.run() }
    }

    private lazy var model = NotchModel()
    private var notch: NotchController!
    private var item: NSStatusItem!
    private var window: NSWindow?      // les réglages, créés à la première ouverture
    private var testStep = 0
    private var failures = 0

    private var testing: Bool { ProcessInfo.processInfo.environment["LUCARNE_SELFTEST"] != nil }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(model.showDock ? .regular : .accessory)
        buildMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "menubar.rectangle",
                                     accessibilityDescription: "Lucarne")
        let menu = NSMenu()
        menu.addItem(entry("Réglages…", #selector(showWindow)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quitter Lucarne",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu

        notch = NotchController(model: model)
        model.openSettings = { [weak self] in self?.showWindow() }
        model.dockChanged = { [weak self] in
            self?.perform(#selector(AppDelegate.applyDockPolicy), with: nil, afterDelay: 0, inModes: [.common])
        }
        notch.place()
        model.start()

        if testing {
            notch.followsPointer = false
            perform(#selector(selfTest), with: nil, afterDelay: 0.7)
        } else if model.showDock && !launchedAtLogin {
            showWindow()  // ouverte à la main ; au démarrage du Mac, elle reste discrète
        }
    }

    // MARK: Fenêtre, Dock et menus

    /// Vrai si macOS a lancé l'app à l'ouverture de session.
    private var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication),
              let reason = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData)) else { return false }
        return reason.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Clic sur l'icône du Dock, ou nouvelle ouverture depuis Applications.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    @objc private func showWindow() {
        let shown = window ?? makeWindow()
        window = shown
        if shown.isMiniaturized { shown.deminiaturize(nil) }
        model.refreshSettings()
        NSApp.activate(ignoringOtherApps: true)
        shown.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: SettingsView(model: model))
        content.sizingOptions = .preferredContentSize
        let made = NSWindow(contentViewController: content)
        made.title = "Lucarne"
        made.styleMask = [.titled, .closable, .miniaturizable]
        made.titleVisibility = .hidden
        made.titlebarAppearsTransparent = true
        made.isReleasedWhenClosed = false
        made.delegate = self
        made.layoutIfNeeded()
        made.center()
        return made
    }

    func windowDidBecomeKey(_ notification: Notification) { model.refreshSettings() }

    @objc private func applyDockPolicy() {
        NSApp.setActivationPolicy(model.showDock ? .regular : .accessory)
        guard let window = window, window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func entry(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let made = NSMenuItem(title: title, action: action, keyEquivalent: key)
        made.target = self
        return made
    }

    /// Les menus en haut de l'écran, comme toute app.
    private func buildMenu() {
        let bar = NSMenu()
        func add(_ title: String, _ entries: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            entries.forEach { menu.addItem($0) }
            let holder = NSMenuItem()
            holder.submenu = menu
            bar.addItem(holder)
        }
        add("Lucarne", [
            entry("À propos de Lucarne", #selector(showAbout)),
            .separator(),
            entry("Réglages…", #selector(showWindow), ","),
            .separator(),
            NSMenuItem(title: "Masquer Lucarne", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            .separator(),
            NSMenuItem(title: "Quitter Lucarne", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        add("Fenêtre", [
            NSMenuItem(title: "Réduire", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: "Fermer", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
        ])
        NSApp.mainMenu = bar
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: "Musique, fichiers, agenda et miroir dans l'encoche.",
                attributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: NSColor.secondaryLabelColor])
        ])
    }

    // MARK: Essai automatique (lancé par GitHub)

    private func check(_ what: String, _ passed: Bool, _ detail: String = "") {
        if !passed { failures += 1 }
        print("SONDE \(passed ? "ok" : "ECHEC") : \(what) \(detail)")
    }

    private func post(_ name: Notification.Name, _ info: [String: Any]) {
        DistributedNotificationCenter.default().postNotificationName(
            name, object: nil, userInfo: info, deliverImmediately: true)
    }

    private func checkSize(_ what: String, _ wanted: CGSize) {
        let got = notch.frame
        let top = model.geometry.screen.maxY
        check(what, got.size == wanted && abs(got.maxY - top) < 1,
              "(\(Int(got.width))×\(Int(got.height)), haut à \(Int(top - got.maxY)) du bord)")
    }

    /// Un clic dans l'encoche, comme avec la souris (point compté depuis le bas à gauche).
    private func click(_ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: notch.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Image de l'encoche ou de la fenêtre, pour la regarder depuis GitHub.
    private func snapshot(_ view: NSView?, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["LUCARNE_APERCUS"], let view = view,
              let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: picture)
        guard let data = picture.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @objc private func selfTest() {
        if testStep == 0 { setvbuf(stdout, nil, _IONBF, 0) }  // lisible même si l'essai bloque
        testStep += 1
        print("SONDE étape \(testStep)")
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent("lucarne-essai.txt")
        switch testStep {
        case 1:
            model.showMusic = true; model.musicWings = true; model.showFiles = true
            model.showLevels = true
            model.clearShelf()
            let screen = model.geometry
            let kind = screen.real ? "réelle" : "simulée"
            print("SONDE écran \(Int(screen.screen.width))×\(Int(screen.screen.height))")
            print("SONDE encoche \(Int(screen.notch.width))×\(Int(screen.notch.height)) \(kind)")
            print("SONDE batterie : \(BatteryWatcher.read().map { "\($0.percent) %" } ?? "aucune")")
            let symbols = ["menubar.rectangle", "gearshape.fill", "gearshape", "music.note", "backward.fill",
                           "play.fill", "pause.fill", "forward.fill", "lock.shield", "bolt.fill",
                           "battery.100", "battery.75", "battery.50", "battery.25", "tray.and.arrow.down",
                           "square.and.arrow.up", "trash", "doc.fill", "xmark.circle.fill", "camera.fill",
                           "calendar", "speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.2.fill",
                           "speaker.wave.3.fill", "sun.max.fill", "keyboard"]
            let missing = symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
            check("symboles", missing.isEmpty, missing.joined(separator: ", "))
            check("fenêtre posée", notch.isVisible)
            checkSize("encoche fermée", screen.closedSize)
            NotchModel.forgetAccessibility { code in print("SONDE effacement depuis l'app : code \(code)") }
            model.setOpen(true)
        case 2:
            checkSize("encoche ouverte", model.geometry.openedSize)
            try? "essai".write(to: sample, atomically: true, encoding: .utf8)
            model.add([sample, sample])
            check("fichier posé une seule fois", model.shelf.count == 1
                  && model.shelf.first?.lastPathComponent == "lucarne-essai.txt")
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": "Morceau d'essai",
                                          "Artist": "Lucarne"])
        case 3:
            check("titre reçu", model.track?.title == "Morceau d'essai", model.track?.title ?? "rien")
            snapshot(notch.content, "1-ouverte")
            click(CGPoint(x: 370, y: 36))  // le bouton « Vider »
        case 4:
            check("le bouton « Vider » répond au clic", model.shelf.isEmpty, "(\(model.shelf.count) fichier)")
            model.setOpen(false)
        case 5:
            checkSize("encoche avec musique", model.geometry.activitySize)
            check("musique à côté de l'encoche", model.activity == .music)
            snapshot(notch.content, "2-musique")
            post(LevelNotice.name, ["kind": "keyboard", "value": 0.4])
        case 6:
            check("liaison Rebord", model.activity == .level(LevelNotice(kind: .keyboard, value: 0.4)))
            snapshot(notch.content, "3-reglage")
        case 7, 8:
            break  // le réglage s'efface au bout de 1,6 s
        case 9:
            check("retour à la musique", model.activity == .music)
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
        case 10:
            check("lecture arrêtée", model.activity == nil && model.track == nil)
            checkSize("encoche refermée", model.geometry.closedSize)
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)  // comme un clic dans le Dock
        case 11:
            let size = window?.frame.size ?? .zero
            check("réglages affichés", window?.isVisible == true, "(\(Int(size.width))×\(Int(size.height)))")
            check("icône dans le Dock", NSApp.activationPolicy() == .regular)
            snapshot(window?.contentView, "4-reglages")
            window?.performClose(nil)
            model.showDock = false
        case 12:
            check("sans icône dans le Dock", NSApp.activationPolicy() == .accessory)
            check("réglages fermés", window?.isVisible == false)
            model.showDock = true
            // La souris tout en haut de l'écran, sur l'encoche : le cas le plus courant.
            CGWarpMouseCursorPosition(CGPoint(x: model.geometry.screen.midX, y: 0))
        case 13:
            let mouse = NSEvent.mouseLocation
            print("SONDE souris à \(Int(mouse.x)), \(Int(mouse.y)) ; ouverte d'elle-même : \(model.isOpen)")
            notch.followsPointer = true
            if !model.isOpen { notch.hover() }
        case 14:
            check("s'ouvre quand la souris est sur l'encoche", model.isOpen && model.state == .open)
            CGWarpMouseCursorPosition(CGPoint(x: model.geometry.screen.midX, y: model.geometry.screen.height / 2))
        case 15:
            break  // le temps de constater que la souris est partie
        case 16:
            check("se referme quand la souris s'éloigne", !model.isOpen && model.state == .closed)
            checkSize("encoche refermée après le survol", model.geometry.closedSize)
            notch.followsPointer = false
        default:
            model.clearShelf()
            try? FileManager.default.removeItem(at: sample)
            print("SONDE fin, \(failures) échec(s)")
            if failures > 0 { exit(1) }
            NSApp.terminate(nil)
            return
        }
        perform(#selector(selfTest), with: nil, afterDelay: 0.7)
    }
}
