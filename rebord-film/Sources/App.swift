import AppKit
import ApplicationServices
import CoreServices
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate, NSMenuItemValidation {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication ne retient pas son délégué : on le garde en vie.
        withExtendedLifetime(delegate) { app.run() }
    }

    private let trackpad = Trackpad()
    private let live = LiveTouch()
    private let reader = VideoReader()
    private lazy var model = AppModel()
    private lazy var updater = Updater()
    private lazy var hud = HUD()
    private lazy var popover = NSPopover()
    private var item: NSStatusItem!
    private var window: NSWindow?      // la fenêtre de l'app, créée à la première ouverture
    private var gesture = EdgeGesture()
    private var level: Float?          // niveau suivi pendant le glissement
    private var steps = StepCounter()  // crans de la vidéo
    private var jumps = 0              // sauts faits dans le même sens
    private var lastJumps = 0          // gardé pour la relecture après le geste
    private var videoPosition: VideoPosition?  // position connue pendant le glissement
    private var reading = false
    private var readAgain = false
    private var testStep = 0
    private var pointer: CGPoint?      // position du curseur à maintenir

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(model.showDock ? .regular : .accessory)
        buildMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let output = ProcessInfo.processInfo.environment["FILM_OUT"] {
            setvbuf(stdout, nil, _IONBF, 0); print("FILM lancement")
            Task { @MainActor in await RebordDirector.run(model: model, live: live, updater: updater, output: output) }
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.and.hand.point.up.left",
                                     accessibilityDescription: "Rebord")
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(togglePanel)

        let content = NSHostingController(rootView: PanelView(model: model, live: live, updater: updater))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.behavior = .transient // se ferme quand on clique ailleurs
        popover.delegate = self

        model.redetect = { [weak self] in self?.restartTrackpad() }
        Trackpad.onFrame = { [weak self] fingers in self?.handle(fingers) }
        restartTrackpad()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(restartTrackpad),
            name: NSWorkspace.didWakeNotification, object: nil)
        model.dockChanged = { [weak self] in
            self?.perform(#selector(AppDelegate.applyDockPolicy), with: nil, afterDelay: 0, inModes: [.common])
        }
        if ProcessInfo.processInfo.environment["REBORD_LIAISON"] != nil {
            linkTest()
        } else if ProcessInfo.processInfo.environment["REBORD_SELFTEST"] != nil {
            selfTest()
        } else if (model.showDock || updater.status == .installed) && !launchedAtLogin {
            showWindow()  // ouverte à la main ; au démarrage du Mac, elle reste discrète
        }
        // Pour l'essai de la mise à jour : comme un clic sur « Mettre à jour ».
        if ProcessInfo.processInfo.environment["REBORD_MAJ"] != nil { update() }
    }

    @objc private func update() {
        showWindow()  // pour voir où elle en est
        updater.start()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(update) ? !updater.busy : true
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

    /// La vraie fenêtre de l'app : même contenu que le panneau de la barre des menus.
    @objc private func showWindow() {
        trace("fenêtre : ouverture")
        if popover.isShown { popover.performClose(nil) }
        let shown = window ?? makeWindow()
        window = shown
        trace("fenêtre : créée")
        if shown.isMiniaturized { shown.deminiaturize(nil) }
        model.refresh()
        live.panelOpen = true
        NSApp.activate(ignoringOtherApps: true)
        shown.makeKeyAndOrderFront(nil)
        trace("fenêtre : affichée")
    }

    /// Jalons de l'essai automatique, pour savoir où il s'arrête.
    private func trace(_ step: String) {
        if ProcessInfo.processInfo.environment["REBORD_SELFTEST"] != nil { print("SONDE " + step) }
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: PanelView(model: model, live: live, updater: updater))
        content.sizingOptions = .preferredContentSize
        let made = NSWindow(contentViewController: content)
        made.title = "Rebord"
        made.styleMask = [.titled, .closable, .miniaturizable]
        made.titleVisibility = .hidden
        made.titlebarAppearsTransparent = true
        made.isReleasedWhenClosed = false
        made.delegate = self
        made.layoutIfNeeded()
        // La taille vient de la vue : la fixer avant de centrer, sinon la fenêtre
        // grandissait ensuite vers le bas, sous le Dock.
        made.setContentSize(content.view.fittingSize)
        made.center()
        return made
    }

    /// L'onglet Réglages est plus haut : si la fenêtre dépasse en bas de l'écran, elle remonte.
    func windowDidResize(_ notification: Notification) {
        guard let window = window, let visible = window.screen?.visibleFrame,
              window.frame.minY < visible.minY else { return }
        let lowest = min(visible.minY, visible.maxY - window.frame.height)
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: lowest))
    }

    func windowDidBecomeKey(_ notification: Notification) { model.refresh() }

    func windowDidChangeOcclusionState(_ notification: Notification) { updateLive(popover: popover.isShown) }

    func windowWillClose(_ notification: Notification) {
        live.panelOpen = popover.isShown
        live.finger = nil
        live.edge = nil
    }

    /// Le dessin du trackpad ne s'anime que s'il est visible, pour ménager la batterie.
    private func updateLive(popover shown: Bool) {
        live.panelOpen = shown || window?.occlusionState.contains(.visible) == true
        if !live.panelOpen {
            live.finger = nil
            live.edge = nil
        }
    }

    @objc private func applyDockPolicy() {
        NSApp.setActivationPolicy(model.showDock ? .regular : .accessory)
        guard let window = window, window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Les menus en haut de l'écran, comme toute app.
    private func buildMenu() {
        func entry(_ title: String, _ action: Selector, _ key: String = "", mine: Bool = false) -> NSMenuItem {
            let made = NSMenuItem(title: title, action: action, keyEquivalent: key)
            if mine { made.target = self }
            return made
        }
        let bar = NSMenu()
        func add(_ title: String, _ entries: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            entries.forEach { menu.addItem($0) }
            let holder = NSMenuItem()
            holder.submenu = menu
            bar.addItem(holder)
        }
        add("Rebord", [
            entry("À propos de Rebord", #selector(showAbout), mine: true),
            entry("Mettre à jour…", #selector(update), mine: true),
            .separator(),
            entry("Réglages…", #selector(showSettings), ",", mine: true),
            .separator(),
            entry("Masquer Rebord", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            entry("Quitter Rebord", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Fenêtre", [
            entry("Réduire", #selector(NSWindow.performMiniaturize(_:)), "m"),
            entry("Fermer", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.mainMenu = bar
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: "Volume, luminosité, clavier et vidéo depuis les bords du trackpad. Avec Lucarne, dans l'encoche.",
                attributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: NSColor.secondaryLabelColor])
        ])
    }

    @objc private func showSettings() {
        model.tab = .settings
        showWindow()
    }

    /// Essai automatique lancé par GitHub : affiche chaque écran, puis quitte.
    @objc private func selfTest() {
        if testStep == 0 { setvbuf(stdout, nil, _IONBF, 0) }  // lisible même si l'essai bloque
        testStep += 1
        print("SONDE étape \(testStep)")
        let sample = VideoPosition(current: 65, duration: 600)
        switch testStep {
        case 1:
            _ = KeyboardLight.get()
            print("SONDE clavier : " + KeyboardLight.describe())
            print("SONDE plein écran sur le bureau d'essai : \(FullScreen.onBuiltInScreen())")
            let symbols = ["light.min", "light.max", "keyboard", "goforward", "gobackward", "lock.shield"]
            let missing = symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
            print("SONDE symboles absents : " + (missing.isEmpty ? "aucun" : missing.joined(separator: ", ")))
            AppModel.forgetAccessibility { code in print("SONDE effacement depuis l'app : code \(code)") }
            hud.show(.level(.keyboard, 0.4), at: .topRight); togglePanel()
        case 2: hud.show(.video(jumps: -2, position: sample), at: .top)
        case 3: hud.show(.video(jumps: 2, position: nil), at: .bottom); model.tab = .settings
        case 4: hud.show(.needsPermission, at: .topRight)
        case 5:
            model.tab = .controls
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)  // comme un clic dans le Dock
        case 6:
            let size = window?.frame.size ?? .zero
            let screen = NSScreen.main?.visibleFrame.height ?? 0
            let seen = window?.isVisible == true
            let docked = NSApp.activationPolicy() == .regular
            print("SONDE fenêtre : \(Int(size.width))×\(Int(size.height)) sur un écran haut de \(Int(screen))")
            print("SONDE fenêtre visible \(seen), Dock \(docked), menus \(NSApp.mainMenu?.items.count ?? 0)")
            model.tab = .settings  // plus haut : la fenêtre doit rester entière
        case 7:
            if let window = window, let visible = window.screen?.visibleFrame {
                print("SONDE réglages : \(Int(window.frame.width))×\(Int(window.frame.height)), entière à l'écran \(visible.contains(window.frame))")
            }
            window?.performClose(nil)
        case 8:
            print("SONDE fenêtre fermée : \(window?.isVisible == false), dessin en pause \(!live.panelOpen)")
            model.showDock = false
        case 9:
            print("SONDE sans icône dans le Dock : \(NSApp.activationPolicy() == .accessory)")
            model.showDock = true
        default: NSApp.terminate(nil); return
        }
        perform(#selector(selfTest), with: nil, afterDelay: 0.7)
    }

    /// Essai avec Lucarne : des réglages comme pendant un glissement, puis on quitte.
    @objc private func linkTest() {
        if testStep == 0 { setvbuf(stdout, nil, _IONBF, 0) }
        testStep += 1
        if testStep > 20 {
            NSApp.terminate(nil)
            return
        }
        if testStep <= 10 {
            show(.level(.brightness, 0.6))
        } else {
            show(.video(jumps: 3, position: VideoPosition(current: 65, duration: 600)))
        }
        if testStep == 2 || testStep == 12 {
            print("SONDE liaison prête : \(NotchLink.ready()), bulle affichée : \(hud.isVisible)")
        }
        perform(#selector(linkTest), with: nil, afterDelay: 0.3)
    }

    func applicationWillTerminate(_ notification: Notification) { trackpad.stop() }

    @objc private func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = item.button else { return }
        model.refresh()
        live.panelOpen = true
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) { updateLive(popover: false) }

    @objc private func restartTrackpad() {
        gesture.reset()
        endSlide()
        model.trackpadFound = trackpad.start()
    }

    // MARK: Glissement

    private func handle(_ fingers: [Finger]) {
        defer { mirror(fingers) }
        guard model.enabled else {
            gesture.reset()
            endSlide()
            return
        }
        gesture.edgeWidth = Float(model.edgeWidth)
        gesture.bottomEnabled = model.video
        gesture.topEnabled = model.keyboardEdge
        let update = gesture.update(fingers)
        guard gesture.isSliding else { endSlide(); return }

        // Maintient le curseur en place pendant le glissement.
        if pointer == nil { pointer = CGEvent(source: nil)?.location }
        if let pointer = pointer { CGWarpMouseCursorPosition(pointer) }

        guard let move = update else { return }
        if move.edge == .bottom {
            scrub(move.delta)
        } else {
            adjust(move.edge, move.delta)
        }
    }

    /// Côtés : volume ou luminosité. Haut : clavier.
    private func adjust(_ edge: TrackpadEdge, _ delta: Float) {
        let side: LevelKind = (edge == .right) != model.swapped ? .volume : .brightness
        let kind: LevelKind = edge == .top ? .keyboard : side
        lastJumps = 0  // une lecture vidéo en retard ne doit pas masquer ce niveau
        if level == nil { level = kind.read() }
        guard let current = level else { show(.level(kind, nil)); return }

        let next = min(1, max(0, current + delta * Float(model.sensitivity)))
        level = next
        let ok = next == current || kind.write(next)
        let value: Double? = ok ? Double(next) : nil
        model.record(kind, value)
        show(.level(kind, value))
    }

    /// Bas : avancer ou reculer dans la vidéo.
    private func scrub(_ delta: Float) {
        let count = steps.add(delta, step: 1 / Float(model.videoSteps))
        guard count != 0 else { return }
        guard AXIsProcessTrusted() else { show(.needsPermission); return }
        ArrowKeys.press(forward: count > 0, times: abs(count))
        if jumps != 0 && (jumps > 0) != (count > 0) { jumps = 0 }
        jumps += count
        lastJumps = jumps

        // YouTube saute de 5 s par flèche : l'affichage avance sans attendre la relecture.
        if var known = videoPosition {
            known.current = min(known.duration, max(0, known.current + Double(count) * 5))
            videoPosition = known
        }
        show(.video(jumps: jumps, position: videoPosition))
        if model.showPosition && (model.showHUD || (model.useNotch && NotchLink.ready())) {
            schedulePositionRead()
        }
    }

    /// Relit la position un instant après les flèches, une lecture à la fois.
    private func schedulePositionRead() {
        guard !reading else { readAgain = true; return }
        reading = true
        perform(#selector(readPosition), with: nil, afterDelay: 0.2, inModes: [.common])
    }

    @objc private func readPosition() {
        reader.read { [weak self] found in self?.positionRead(found) }
    }

    private func positionRead(_ found: VideoPosition?) {
        reading = false
        if let found = found {
            if jumps != 0 { videoPosition = found }
            if lastJumps != 0 { show(.video(jumps: lastJumps, position: found)) }
        }
        if readAgain {
            readAgain = false
            schedulePositionRead()
        }
    }

    private func endSlide() {
        level = nil
        pointer = nil
        steps = StepCounter()
        jumps = 0
        videoPosition = nil
    }

    /// Reproduit le doigt sur le dessin du panneau, s'il est ouvert.
    private func mirror(_ fingers: [Finger]) {
        guard live.panelOpen else { return }
        live.finger = fingers.first.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        live.edge = gesture.activeEdge
    }

    private func show(_ content: HUDContent) {
        // En plein écran, le son se règle sans rien poser sur la vidéo.
        if case .level(.volume, _) = content, model.quietFullScreen, FullScreen.onBuiltInScreen() { return }
        // Lucarne ouverte et prête : son encoche montre le réglage à la place de la bulle.
        if model.useNotch && NotchLink.ready() && NotchLink.send(content) {
            hud.dismiss()
            return
        }
        if model.showHUD {
            hud.show(content, at: model.hudPosition)
            return
        }
        // Sans affichage à l'écran, le niveau apparaît à côté de l'icône.
        guard case let .level(kind, value) = content else { return }
        item.button?.title = " \(kind.title) \(value.map(percent) ?? "indisponible")"
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(clearTitle), object: nil)
        perform(#selector(clearTitle), with: nil, afterDelay: 1.2, inModes: [.common])
    }

    @objc private func clearTitle() { item.button?.title = "" }
}
