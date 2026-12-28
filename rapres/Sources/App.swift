import AppKit
import ApplicationServices
import Combine
import CoreServices
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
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
    private lazy var drop = DropPanel(size: PanelView.size, PanelView(model: model, live: live, updater: updater))
    private var item: NSStatusItem!
    private var window: NSWindow?      // la fenêtre de l'app, créée à la première ouverture
    private var links: [AnyCancellable] = []
    private var level: Float?          // niveau suivi pendant le glissement
    private var steps = StepCounter()  // crans de la vidéo
    private var stop = EdgeStop()      // butées à 0 et 100 %
    private var fine = FineTouch()
    private var moved = 0.0            // instant du dernier mouvement
    private var jumps = 0              // sauts faits dans le même sens
    private var lastJumps = 0          // gardé pour la relecture après le geste
    private var videoPosition: VideoPosition?  // position connue pendant le glissement
    private var reading = false
    private var readAgain = false
    private var testStep = 0
    private var pointer: CGPoint?      // position du curseur à maintenir
    private var gaugeOK = false
    private var woken = 0              // mesures du trackpad reçues, pour l'essai
    private var once = OneShot()
    private var side = TrackpadEdge.right  // le bord sous le doigt
    private var wrote = 0.0                // dernière écriture du réglage
    private var unwritten: LevelKind?      // une valeur attend d'être écrite

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(model.showDock ? .regular : .accessory)
        buildMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.and.hand.point.up.left",
                                     accessibilityDescription: "Rebord")
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        drop.changed = { [weak self] in self?.updateLive() }
        updater.availableChanged = { [weak self] version in
            MenuBarDot.set(version != nil, on: self?.item.button)
            self?.item.button?.toolTip = version.map { "Rebord : la version \($0) est prête" }
        }
        model.tryHUD = { [weak self] in
            guard let self = self else { return }
            self.hud.show(.level(.volume, self.model.volume ?? 0.6), at: self.model.hudPosition,
                          right: self.model.actions[.left] != .volume)
        }

        model.redetect = { [weak self] in self?.restartTrackpad() }
        Trackpad.onNews = { [weak self] news in self?.handle(news) }
        // Le tri se fait sur le fil du trackpad : il lui faut les réglages.
        links = [
            model.$enabled.sink { on in Trackpad.tune { $0.active = on } },
            model.$edgeWidth.sink { wide in Trackpad.tune { $0.gesture.edgeWidth = Float(wide) } },
            model.$actions.sink { roles in
                let useful = Set(roles.filter { $0.value != EdgeAction.none }.keys)
                Trackpad.tune { $0.gesture.enabled = useful }
            },
            live.$panelOpen.sink { open in Trackpad.tune { $0.watched = open } },
        ]
        restartTrackpad()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(restartTrackpad),
            name: NSWorkspace.didWakeNotification, object: nil)
        model.dockChanged = { [weak self] in
            self?.perform(#selector(AppDelegate.applyDockPolicy), with: nil, afterDelay: 0, inModes: [.common])
        }
        if ProcessInfo.processInfo.environment["REBORD_LIAISON"] != nil {
            linkTest()
        } else if ProcessInfo.processInfo.environment["REBORD_PLEIN"] != nil {
            rehearseFullScreen()
        } else if let scene = ProcessInfo.processInfo.environment["REBORD_ENERGIE"] {
            // Le banc de mesure : ce que coûte un doigt qui déplace la souris.
            if scene == "souris" { Trackpad.rehearse(for: 600) { (Float(0.5 + 0.3 * sin($0 * 3)), Float(0.5 + 0.3 * cos($0 * 2))) } }
        } else if ProcessInfo.processInfo.environment["REBORD_SELFTEST"] != nil {
            // Le temps que macOS place l'icône dans la barre des menus.
            perform(#selector(selfTest), with: nil, afterDelay: 0.7)
        } else if (model.showDock || updater.status == .installed) && !launchedAtLogin {
            showWindow()  // ouverte à la main ; au démarrage du Mac, elle reste discrète
        }
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("REBORD_") }) { updater.watchReleases() }
        // Pour l'essai de la mise à jour : comme un clic sur « Mettre à jour ».
        if ProcessInfo.processInfo.environment["REBORD_MAJ"] != nil { update() }
    }

    @objc private func update() {
        showWindow()  // pour voir où elle en est
        updater.start()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(update) else { return true }
        item.title = updater.available.map { "Installer la version \($0)…" } ?? "Mettre à jour…"
        return !updater.busy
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
        updater.lookSoon(after: 600)
        // Par-dessus une app en plein écran, macOS ne montrerait pas la fenêtre : le panneau, si.
        if FullScreen.onBuiltInScreen(), let screen = NSScreen.main ?? NSScreen.screens.first {
            model.refresh()
            let top = NSRect(x: screen.frame.midX, y: screen.frame.maxY - max(24, screen.safeAreaInsets.top), width: 0, height: 0)
            drop.show(under: top, on: screen)
            return
        }
        drop.close()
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
        let content = NSHostingController(rootView: PanelView(model: model, live: live, updater: updater, inWindow: true)
            .frame(height: min(PanelView.size.height + 14, (NSScreen.main?.visibleFrame.height ?? 800) - 40))
            .ignoresSafeArea())
        content.sizingOptions = .preferredContentSize
        let made = NSWindow(contentViewController: content)
        made.title = "Rebord"
        made.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        made.isMovableByWindowBackground = false   // on glisse sur les curseurs, pas sur la fenêtre
        made.collectionBehavior = [.moveToActiveSpace]     // elle vient à toi, pas l'inverse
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

    func windowDidBecomeKey(_ notification: Notification) { model.refresh(); updateLive() }
    func windowDidResignKey(_ notification: Notification) { updateLive() }

    func windowDidChangeOcclusionState(_ notification: Notification) { updateLive() }

    func windowWillClose(_ notification: Notification) {
        live.panelOpen = drop.isShown
        live.finger = nil
        live.edge = nil
    }

    /// Le dessin du trackpad ne s'anime que si on le regarde : une fenêtre oubliée derrière une autre app
    /// ferait travailler l'écran sans arrêt.
    private func updateLive() {
        let testing = ProcessInfo.processInfo.environment["REBORD_SELFTEST"] != nil
        let facing = window?.occlusionState.contains(.visible) == true && (window?.isKeyWindow == true || testing)
        live.panelOpen = drop.isShown || facing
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
        model.tab = .edges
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
            let symbols = ["light.min", "light.max", "keyboard", "goforward", "gobackward", "lock.shield",
                           "slider.horizontal.3", "hand.draw.fill", "macwindow", "gearshape.fill", "doc.text", "arrow.down.circle",
                           "power", "lock.shield.fill", "arrow.left.and.right", "dial.medium.fill", "scope", "hand.tap.fill", "eye.fill",
                           "menubar.rectangle", "play.rectangle.fill", "clock.fill", "dock.rectangle",
                           "forward.end.fill", "backward.end.fill", "square.on.square", "rectangle.and.hand.point.up.left.fill", "speaker.wave.2.fill", "sun.max.fill", "nosign"]
            let missing = symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
            print("SONDE symboles absents : " + (missing.isEmpty ? "aucun" : missing.joined(separator: ", ")))
            AppModel.forgetAccessibility { code in print("SONDE effacement depuis l'app : code \(code)") }
            hud.show(.level(.keyboard, 0.4), at: .topRight); togglePanel()
        case 2:
            print("SONDE écran à \(RateHold.best(NSScreen.main)) images par seconde au plus")
            hud.show(.video(jumps: -2, position: sample), at: .top)
        case 3: 
            hud.show(.video(jumps: 2, position: nil), at: .bottom)
            print("SONDE panneau déroulé : \(drop.isShown && drop.isOnScreen)")
            photograph("4-panneau-controles")
            model.tab = .edges
        case 4:
            photograph("5-panneau-bords")
            hud.show(.needsPermission, at: .topRight)
            model.tab = .display
        case 5:
            photograph("6-panneau-affichage")
            model.tab = .controls
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)  // comme un clic dans le Dock
        case 6:
            let size = window?.frame.size ?? .zero
            let screen = NSScreen.main?.visibleFrame.height ?? 0
            let seen = window?.isVisible == true
            let docked = NSApp.activationPolicy() == .regular
            print("SONDE fenêtre : \(Int(size.width))×\(Int(size.height)) sur un écran haut de \(Int(screen))")
            print("SONDE fenêtre visible \(seen), Dock \(docked), menus \(NSApp.mainMenu?.items.count ?? 0)")
            photograph("7-fenetre")
            model.tab = .general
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
        case 10:
            hud.dismiss()
            hud.show(.level(.volume, 1), at: .topRight, stretch: 0.7)
        case 11:
            photograph("3-bulle-etiree")
            hud.relax()
            print("SONDE bulle étirée : visible \(hud.isVisible)")
            // Le point bleu : une très vieille version trouve celle de GitHub, la dernière ne trouve rien.
            Task { await updater.look(installed: "0.0.1") }
        case 12, 13, 14, 15: break
        case 16:
            checkDot("nouvelle version repérée sur GitHub", updater.available != nil)
            model.tab = .general
            togglePanel()
        case 17, 18: break
        case 19:
            photograph("9-point-bleu")
            togglePanel()
            Task { await updater.look(installed: "999.0") }
        case 20, 21, 22, 23: break
        case 24:
            checkDot("à jour", updater.available == nil)
        case 25:
            // La jauge du côté du doigt.
            hud.show(.level(.volume, 0.35), at: .side, right: false)
        case 26:
            hud.show(.level(.volume, 0.62), at: .side, right: false)
            // Tout de suite : elle s'efface au bout de 1,4 s, et certains Mac de test sont lents.
            gaugeOK = hud.gauge.isVisible && !hud.isVisible
        case 27:
            photograph("10-jauge-gauche")
            hud.show(.level(.brightness, 1), at: .side, stretch: 0.8, right: true)
        case 28:
            photograph("11-jauge-droite")
            hud.show(.track(forward: true), at: .side)
            gaugeOK = gaugeOK && hud.isVisible && !hud.gauge.isVisible
        case 29:
            photograph("12-morceau")
            print("SONDE jauge puis bulle : \(gaugeOK)")
            if !gaugeOK { exit(1) }
            model.actions[.top] = .track
            model.selectedEdge = .top
            model.tab = .edges
            togglePanel()
        case 30: break
        case 31:
            photograph("13-panneau-roles")
            model.tab = .display
        case 32: break
        case 33:
            photograph("14-panneau-jauge")
            model.actions = EdgeAction.usual
            if drop.isShown { togglePanel() }
        case 34:
            // Du trackpad jusqu'à l'affichage, par le même chemin que les vraies mesures.
            hud.dismiss()
            woken = 0
            Trackpad.rehearse(for: 0.5) { (Float(0.3 + 0.8 * $0), 0.4) }
        case 35:
            checkPath("un doigt qui déplace la souris laisse l'app dormir", woken == 0 && !hud.isVisible, "\(woken) réveils")
            Trackpad.rehearse(for: 1) { (0.99, Float(0.2 + 0.5 * $0)) }
        case 36:
            checkPath("un glissement sur le bord droit règle le volume", woken > 5 && hud.isVisible && side == .right, "\(woken) réveils")
        case 37: break
        case 38:
            checkPath("le doigt levé, c'est fini", pointer == nil && level == nil && unwritten == nil)
        default: NSApp.terminate(nil); return
        }
        perform(#selector(selfTest), with: nil, afterDelay: 0.7)
    }

    private func checkPath(_ what: String, _ passed: Bool, _ detail: String = "") {
        print("SONDE \(what) : \(passed) \(detail)")
        if !passed { exit(1) }
    }

    private func checkDot(_ what: String, _ ok: Bool) {
        let shown = item.button?.subviews.contains { $0 is MenuBarDot } == true
        print("SONDE \(what) : \(updater.available ?? "aucune"), point bleu \(shown)")
        if !ok || shown != (updater.available != nil) { print("SONDE point bleu en défaut"); exit(1) }
    }

    /// Une photo de l'écran, pour regarder la bulle depuis GitHub.
    private func photograph(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["REBORD_APERCUS"] else { return }
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        camera.arguments = ["-x", folder + "/" + name + ".png"]
        if (try? camera.run()) != nil { camera.waitUntilExit() }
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
        if drop.isShown { drop.close(); return }
        guard let button = item.button, let host = button.window,
              let screen = host.screen ?? NSScreen.main else { return }
        model.refresh()
        updater.lookSoon(after: 600)
        drop.show(under: host.convertToScreen(button.convert(button.bounds, to: nil)), on: screen, from: host)
    }

    /// Essai : dès qu'une app est en plein écran, comme un clic sur l'icône, puis dans le Dock.
    private func rehearseFullScreen() {
        setvbuf(stdout, nil, _IONBF, 0)
        Task { [weak self] in
            // Un vrai plein écran, installé depuis trois secondes.
            var steady = 0
            for _ in 0..<240 where steady < 12 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                steady = FullScreen.trulyFull ? steady + 1 : 0
            }
            print("SONDE avant le panneau, plein écran de macOS : \(FullScreen.trulyFull)")
            guard let self = self else { return }
            self.togglePanel()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            print("SONDE plein écran, par l'icône : \(self.drop.isOnScreen && FullScreen.trulyFull ? "visible" : "invisible")")
            self.photograph("8-plein-ecran")
            self.drop.close()
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.showWindow()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            print("SONDE plein écran, par les réglages : \(self.drop.isOnScreen && FullScreen.trulyFull ? "visible" : "invisible")")
            NSApp.terminate(nil)
        }
    }

    @objc private func restartTrackpad() {
        Trackpad.tune { $0.gesture.reset() }
        endSlide()
        model.trackpadFound = trackpad.start()
    }

    // MARK: Glissement

    private func handle(_ news: TouchNews) {
        woken += 1
        mirror(news)
        guard let edge = news.edge else { endSlide(); return }

        // Maintient le curseur en place pendant le glissement.
        if pointer == nil { pointer = CGEvent(source: nil)?.location }
        // Seulement s'il a bougé : replacé à chaque mesure du trackpad, il réveillait les apps ouvertes pour rien.
        if let pointer = pointer, let now = CGEvent(source: nil)?.location,
           hypot(now.x - pointer.x, now.y - pointer.y) > 0.5 { CGWarpMouseCursorPosition(pointer) }

        guard let delta = news.delta else { return }
        let action = model.actions[edge] ?? EdgeAction.none
        side = edge
        if action == .video {
            scrub(delta)
        } else if action == .track || action == .tabs {
            jump(action, delta)
        } else if let kind = action.level {
            adjust(kind, delta)
        }
    }

    /// Volume, luminosité de l'écran ou du clavier.
    private func adjust(_ kind: LevelKind, _ delta: Float) {
        lastJumps = 0  // une lecture vidéo en retard ne doit pas masquer ce niveau
        if level == nil { level = kind.read() }
        guard let current = level else { show(.level(kind, nil)); return }

        let now = ProcessInfo.processInfo.systemUptime
        // Au départ du geste, on ne connaît pas encore la vitesse : mouvement entier.
        let gain = model.fineTouch && moved > 0 ? fine.gain(delta, elapsed: Float(now - moved)) : 1
        moved = now
        let (next, hit) = stop.apply(current, delta * Float(model.sensitivity) * gain)
        if hit && model.haptics { Tick.stop() }
        level = next
        // Le trackpad mesure plus vite que l'écran n'affiche : une écriture par image suffit.
        // La dernière valeur est écrite au plus tard quand le doigt se lève.
        let end = next <= 0 || next >= 1 || stop.stretch != 0
        guard end || now - wrote >= 1.0 / 60 else { unwritten = kind; return }
        // Une valeur laissée en attente doit être écrite même si le doigt ne bouge plus.
        let waiting = unwritten != nil
        wrote = now
        unwritten = nil
        let ok = (next == current && !waiting) || kind.write(next)
        let value: Double? = ok ? Double(next) : nil
        model.record(kind, value)
        show(.level(kind, value), stretch: stop.stretch)
    }

    /// Un morceau par glissement ; les onglets défilent un par un tant que le doigt avance.
    private func jump(_ action: EdgeAction, _ delta: Float) {
        let count = action == .track ? once.add(delta, reach: 0.12) : steps.add(delta, step: 1 / 7)
        guard count != 0 else { return }
        guard AXIsProcessTrusted() else { show(.needsPermission); return }
        if model.haptics { Tick.step() }
        guard action == .track else { ArrowKeys.tab(forward: count > 0, times: abs(count)); return }
        (count > 0 ? MediaKey.next : MediaKey.previous).press()
        // Lucarne annonce déjà le titre et la pochette.
        if !(model.useNotch && NotchLink.ready()) { show(.track(forward: count > 0)) }
    }

    /// Avancer ou reculer dans la vidéo.
    private func scrub(_ delta: Float) {
        let count = steps.add(delta, step: 1 / Float(model.videoSteps))
        guard count != 0 else { return }
        guard AXIsProcessTrusted() else { show(.needsPermission); return }
        ArrowKeys.press(forward: count > 0, times: abs(count))
        if model.haptics { Tick.step() }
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
        if let kind = unwritten, let last = level {
            unwritten = nil
            if kind.write(last) { model.record(kind, Double(last)); show(.level(kind, Double(last))) }
        }
        Volume.forget()
        level = nil
        pointer = nil
        steps = StepCounter()
        once = OneShot()
        if stop.over != 0 { hud.relax() }
        stop = EdgeStop()
        fine = FineTouch()
        moved = 0
        jumps = 0
        videoPosition = nil
    }

    /// Reproduit le doigt sur le dessin du panneau, s'il est ouvert.
    private func mirror(_ news: TouchNews) {
        guard live.panelOpen else { return }
        live.finger = news.finger.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        live.edge = news.edge
    }

    private func show(_ content: HUDContent, stretch: Double = 0) {
        // En plein écran, le son se règle sans rien poser sur la vidéo.
        if case .level(.volume, _) = content, model.quietFullScreen, FullScreen.onBuiltInScreen() { return }
        // Lucarne ouverte et prête : son encoche montre le réglage à la place de la bulle.
        if model.useNotch && NotchLink.ready() && NotchLink.send(content) {
            hud.dismiss()
            return
        }
        if model.showHUD {
            hud.show(content, at: model.hudPosition, stretch: stretch, right: side != .left)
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
