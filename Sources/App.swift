import AppKit
import ApplicationServices
@preconcurrency import AVFoundation
import CoreServices
import UniformTypeIdentifiers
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

    private lazy var model = NotchModel()
    private lazy var updater = Updater()
    private var notch: NotchController!
    private var item: NSStatusItem!
    private var window: NSWindow?      // les réglages, créés à la première ouverture
    private lazy var state = SettingsState()
    private lazy var previewMeter = LevelMeter()   // fait bouger l'aperçu des réglages
    private lazy var drop = DropPanel(size: SettingsView.size, SettingsView(
        model: model, updater: updater, state: state, meter: previewMeter))
    private lazy var ambient = AmbientController(model: model)
    private var testStep = 0
    private var comparing = false

    /// Un glissement de volume sur l'écran d'ambiance : au repos, comme avant la 0.11.2, puis comme maintenant.
    private func compareSlides() async {
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        for turn in 1...1 {
            _ = await slide("au repos", turn, volume: false)
            model.rough = true
            ambient.state.follow(everything: model)
            _ = await slide("avant", turn, volume: true)
            model.rough = false
            ambient.state.follow(model)
            // L'ancien affichage finit de s'effacer avant la mesure suivante.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let shown = await slide("maintenant", turn, volume: true)
            check("un glissement de volume ne noie pas l'écran d'ambiance", shown.placed <= shown.spent * 32 + 2)
            check("il ne rallume pas les boutons", !ambient.state.controls)
            try? await Task.sleep(nanoseconds: 300_000_000)
            check("le dernier volume est affiché", ambient.gauge.notice == LevelNotice(kind: .volume, value: 0.99) && model.level == nil)
            if turn == 1 { photographAll("53-ambiance-volume") }
            try? await Task.sleep(nanoseconds: 2_200_000_000)
        }
    }

    private func slide(_ name: String, _ turn: Int, volume: Bool) async -> (placed: Double, spent: Double) {
        let before = model.placed, frames = ambient.backdrop?.frames ?? 0
        let began = ProcessInfo.processInfo.systemUptime
        var worst = 0.0, last = began, k = 0
        while last - began < 2.5 {
            if volume {
                let value = Double(k % 98) / 100
                DistributedNotificationCenter.default().postNotificationName(LevelNotice.name, object: nil,
                    userInfo: ["kind": "volume", "value": value], deliverImmediately: true)
                model.showLevel(LevelNotice(kind: .volume, value: value))
                ambient.rehearsePointer()
            }
            k += 1
            try? await Task.sleep(nanoseconds: 8_000_000)
            let now = ProcessInfo.processInfo.systemUptime
            worst = max(worst, now - last); last = now
        }
        let spent = last - began, placed = Double(model.placed - before)
        if volume { model.showLevel(LevelNotice(kind: .volume, value: 0.99)) }
        print("SONDE mesure glissement \(turn), \(name) : \(Int(Double((ambient.backdrop?.frames ?? 0) - frames) / spent)) images/s, pire attente \(Int(worst * 1000)) ms, \(Int(placed)) affichages")
        return (placed, spent)
    }
    private var testStarted = 0.0
    private var failures = 0
    private var truly: NotchGeometry?
    private var patience = 24
    private var showsBefore = 0
    private var weighed = (used: 0.0, at: 0.0)
    private var measured = (frames: 0, at: 0.0)
    private var player: Process?      // essai : un son joué par le Mac
    private var listener: AnyObject?  // essai : l'écoute de ce son

    private var testing: Bool { ProcessInfo.processInfo.environment["LUCARNE_SELFTEST"] != nil }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(model.showDock ? .regular : .accessory)
        buildMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "menubar.rectangle",
                                     accessibilityDescription: "Lucarne")
        item.button?.target = self
        item.button?.action = #selector(iconClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        notch = NotchController(model: model)
        model.openSettings = { [weak self] in
            self?.notch.dismiss()
            self?.showWindow()
        }
        model.openAmbient = { [weak self] in
            self?.drop.close()
            self?.notch.dismiss()
            self?.ambient.open()
        }
        model.chooseFilm = { [weak self] in self?.chooseFilm() }
        _ = ambient     // il guette déjà l'inactivité
        previewMeter.screen = { NotchController.screen() }
        drop.changed = { [weak self] in self?.updatePreview() }
        model.dockChanged = { [weak self] in
            self?.perform(#selector(AppDelegate.applyDockPolicy), with: nil, afterDelay: 0, inModes: [.common])
        }
        model.planChanged = { [weak self] in
            self?.notch.listenPlan()
            self?.ambient.economize()
            self?.updatePreview()
        }
        updater.availableChanged = { [weak self] version in
            self?.model.updateReady = version != nil
            MenuBarDot.set(version != nil, on: self?.item.button)
            self?.item.button?.toolTip = version.map { "Lucarne : la version \($0) est prête" }
        }
        if let folder = ProcessInfo.processInfo.environment["LUCARNE_VIE"] { renderCovers(URL(fileURLWithPath: folder)); return }
        if let folder = ProcessInfo.processInfo.environment["LUCARNE_NEON"] { showNeon(folder); return }
        notch.place()
        model.start()
        // La lumière de l'encoche, prête avant la première ouverture.
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await NeonArt.warmUp(scale: NotchController.screen()?.backingScaleFactor ?? 2)
        }

        if testing {
            notch.followsPointer = false
            perform(#selector(selfTest), with: nil, afterDelay: 0.7)
            return
        }
        notch.watchFullScreen()
        if let scene = ProcessInfo.processInfo.environment["LUCARNE_ENERGIE"] { rehearseEnergy(scene); return }
        updater.watchReleases()
        if (model.showDock || updater.status == .installed) && !launchedAtLogin {
            showWindow()  // ouverte à la main ; au démarrage du Mac, elle reste discrète
        }
        if ProcessInfo.processInfo.environment["LUCARNE_REGLAGES"] != nil { rehearseFullScreen() }
        // Pour l'essai de la mise à jour : comme un clic sur « Mettre à jour ».
        if ProcessInfo.processInfo.environment["LUCARNE_MAJ"] != nil { update() }
        // Pour le film : les Mac de GitHub n'ont pas de batterie.
        if ProcessInfo.processInfo.environment["LUCARNE_BATTERIE"] != nil { rehearseAlerts() }
    }

    /// Essai : le bureau affiché est bien celui d'une app en plein écran.
    private static var trulyFull: Bool {
        NotchController.screen().flatMap { FullScreenWatcher.displayID($0) }
            .flatMap { FullScreenWatcher.currentSpaceIsFullScreen($0) } == true
    }

    /// Essai : dès qu'une app est en plein écran, un clic sur l'icône, puis sur la roue dentée.
    private func rehearseFullScreen() {
        Task { [weak self] in
            // Un vrai plein écran, installé depuis trois secondes.
            var steady = 0
            for _ in 0..<240 where steady < 12 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                steady = Self.trulyFull ? steady + 1 : 0
            }
            guard let self = self else { return }
            self.drop.close()     // ouvert dès le lancement ; on repart de zéro
            try? await Task.sleep(nanoseconds: 700_000_000)
            NotchController.journal("avant les réglages, plein écran de macOS : \(Self.trulyFull ? "oui" : "non")")
            self.toggleDrop()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            NotchController.journal("réglages par l'icône : \(self.drop.isOnScreen && Self.trulyFull ? "visibles" : "invisibles")")
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self.drop.close()
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.model.openSettings()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            NotchController.journal("réglages par l'encoche : \(self.drop.isOnScreen && Self.trulyFull ? "visibles" : "invisibles")")
        }
    }

    /// Essai filmé : le chargeur est branché, puis vient l'alerte à 20 %.
    private func rehearseAlerts() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            self?.model.rehearseBattery(from: 64, to: 64, plugged: true)
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            self?.model.rehearseBattery(from: 21, to: 20)
        }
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

    /// Un clic sur l'icône déroule les réglages ; un clic droit propose le petit menu.
    @objc private func iconClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
            toggleDrop()
            return
        }
        drop.close()
        let menu = NSMenu()
        menu.addItem(entry("Écran d'ambiance", #selector(openAmbient)))
        menu.addItem(entry("Réglages…", #selector(showWindow)))
        menu.addItem(entry("Mettre à jour…", #selector(update)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quitter Lucarne",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// Choisit une vidéo pour l'album en cours, qui remplacera sa pochette sur l'écran d'ambiance.
    private func chooseFilm() {
        guard let track = model.track else { return }
        drop.close()
        NSApp.activate(ignoringOtherApps: true)
        let album = track.album.isEmpty ? track.title : track.album
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        picker.message = "Choisis une vidéo pour « \(album) ». Elle tournera en boucle, sans le son."
        picker.prompt = "Choisir"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try model.keepFilm(url, for: track)
            model.openAmbient()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Essai : dessine chaque pochette d'un dossier à plusieurs instants, puis quitte.
    /// Essai : tient une situation, le temps que le Mac de test mesure ce qu'elle coûte, à l'app et à macOS.
    /// « repos », « musique », « ouvert » ou « ambiance », suivi de « -secteur » pour la pleine vitesse.
    private func rehearseEnergy(_ scene: String) {
        setvbuf(stdout, nil, _IONBF, 0)
        notch.followsPointer = false
        model.followSound = scene.contains("son")       // ces Mac n'ont pas de sortie audio, sauf quand on leur en ajoute une
        if scene.contains("son") { model.meter.volume = { 0.8 } }      // la sortie virtuelle se dit à zéro
        let zero = ProcessInfo.processInfo.systemUptime
        if #available(macOS 14.2, *), scene.contains("suivi") {
            MusicTap.journal = { print(String(format: "SUIVI %.2f s : %@", ProcessInfo.processInfo.systemUptime - zero, $0)) }
        }
        model.saving = scene.contains("secteur") ? .never : .always      // « toujours » : comme sur batterie
        model.halo = !scene.contains("sanshalo")
        model.coverStyle = scene.contains("sansdisque") ? .square : .turntable
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard !scene.hasPrefix("repos") else { return }
            let song = NowPlaying(title: "Au-dessus des collines", artist: "Lucarne", album: "Ambiance", playing: true, source: "Musique")
            if let cover = ArtworkLoader.Found(balloonCover()) { model.rememberCover(cover, for: song) }
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": song.title, "Artist": song.artist, "Album": song.album])
            try? await Task.sleep(for: .seconds(1))
            if scene.hasPrefix("ouvert") { model.setOpen(true) }
            if scene.hasPrefix("ambiance") { ambient.open() }
            try? await Task.sleep(for: .seconds(1))
            print("SONDE énergie \(scene) : \(model.plan), barres \(model.meter.clock.running ? "\(model.meter.clock.rate) images/s" : "arrêtées")")
            if scene.contains("suivi") {
                var before = 0
                while true {
                    try? await Task.sleep(for: .seconds(2))
                    let ear = model.meter.ear
                    print(String(format: "SUIVI %.1f s : ", ProcessInfo.processInfo.systemUptime - zero)
                          + (ear.map { "\($0.progress), \(($0.blocks - before) / 2) paquets/s de \($0.packet), \($0.quiet.isFinite ? String(format: "son il y a %.1f s", $0.quiet) : "rien entendu")" } ?? "pas d'écoute")
                          + ", barres \(model.meter.bars.map { Int($0 * 100) })")
                    before = ear?.blocks ?? 0
                }
            }
            try? await Task.sleep(for: .seconds(7))
            let (images, blocks, from) = (model.meter.clock.frames, model.meter.ear?.blocks ?? 0, ProcessInfo.processInfo.systemUptime)
            try? await Task.sleep(for: .seconds(5))
            let time = ProcessInfo.processInfo.systemUptime - from
            print("SONDE énergie \(scene) : \(Int(Double(model.meter.clock.frames - images) / time + 0.5)) battements/s, écoute \(model.meter.ear.map { "\($0.progress), paquets de \($0.packet), \(Int(Double($0.blocks - blocks) / time + 0.5)) par seconde, \($0.quiet.isFinite ? "son entendu" : "rien entendu")" } ?? "non"), barres \(model.meter.bars.map { Int($0 * 100) })")
        }
    }

    private func showNeon(_ folder: String) {
        guard let screen = NSScreen.main else { exit(1) }
        LayerView.finer = 2
        previewMeter.screen = { NSScreen.main }
        previewMeter.run("aperçu", listen: false)
        let sheet = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        sheet.level = .screenSaver
        sheet.contentView = NSHostingView(rootView: NeonBench(meter: previewMeter))
        sheet.setFrame(screen.frame, display: true)
        sheet.orderFrontRegardless()
        window = sheet
        Task {
            // Pendant le tour du contour, puis quand il est revenu à son niveau.
            for (name, pause) in [("tour", 0.55), ("plein", 0.45), ("niveau", 1.6), ("plus-tard", 0.4)] {
                try? await Task.sleep(for: .seconds(pause))
                let camera = Process()
                camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                camera.arguments = ["-x", folder + "/neon-" + name + ".png"]
                try? camera.run()
                try? await Task.sleep(for: .seconds(0.05))
                if name == "niveau" || name == "plus-tard" { camera.waitUntilExit() }
            }
            // Ce que coûte la lumière : une forme jamais vue, puis une nouvelle couleur sur une forme connue.
            var clock = Date()
            for step in 0..<12 { _ = NeonArt.picture(top: 20, bottom: CGFloat(30 + step), color: RGB(r: 1, g: 0.5, b: 0.2), scale: 2) }
            let fresh = Date().timeIntervalSince(clock) / 12 * 1000
            clock = Date()
            for step in 0..<12 { _ = NeonArt.picture(top: 20, bottom: CGFloat(30 + step), color: RGB(r: 0.2, g: 0.5, b: 1), scale: 2) }
            let tinted = Date().timeIntervalSince(clock) / 12 * 1000
            clock = Date()
            await NeonArt.warmUp(scale: 2)
            print("SONDE néon : \(String(format: "%.2f", fresh)) ms par forme, \(String(format: "%.2f", tinted)) ms par couleur ; préparation \(Int(Date().timeIntervalSince(clock) * 1000)) ms, \(NeonArt.ready) formes")
            let began = Date(), report = await AccessoryReader.profile()
            print("SONDE rapport Bluetooth : \(report?.count ?? -1) octets en \(Int(Date().timeIntervalSince(began) * 1000)) ms, voie rapide \(AccessoryReader.hasQuickWay)")
            if let report = report, let text = String(data: report, encoding: .utf8) { print("SONDE rapport \(text.filter { !$0.isNewline }.prefix(900))") }
            try? await Task.sleep(for: .seconds(1))
            exit(0)
        }
    }

    private func renderCovers(_ folder: URL) {
        let backdrop = BackdropView(frame: NSRect(x: 0, y: 0, width: 1470, height: 956))
        func save(_ image: CGImage, _ name: String) {
            let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
            try? data?.write(to: folder.appendingPathComponent(name + ".jpg"))
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }
        for file in files {
            guard let picture = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let began = Date()
            guard let art = AmbientArt(picture) else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            print("SONDE vie \(name) : analyse \(String(format: "%.2f", Date().timeIntervalSince(began))) s, \(art.life)")
            backdrop.tint = ArtworkLoader.Found(NSImage(cgImage: picture, size: .zero))?.tint
            backdrop.show(art, at: true)
            backdrop.setClock(time: "18:42", date: "Dimanche 27 décembre", top: 70)
            var cost = 0.0
            let count = Int(ProcessInfo.processInfo.environment["LUCARNE_IMAGES"] ?? "") ?? 4
            for k in 0..<count {
                let moment = count > 10 ? Float(k) / 30 + 3 : 3 + Float(k) * 1.7
                guard let made = backdrop.still(at: moment, width: 2560, height: 1664, bass: count > 10 ? 0.5 * pow(max(0, 1 - Float(k % 15) / 9), 2) : Float(k % 2) * 0.6) else { break }
                cost += made.cost
                save(made.image, "\(name)-\(String(format: "%03d", k))")
            }
            print("SONDE vie \(name) : \(String(format: "%.1f", cost / Double(count) * 1000)) ms par image")
        }
        exit(0)
    }

    @objc private func openAmbient() { model.openAmbient() }

    private func toggleDrop() {
        if drop.isShown { drop.close(); return }
        updater.lookSoon(after: 600)
        guard let button = item.button, let host = button.window else { return }
        let anchor = host.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = host.screen ?? NotchController.screen() else { return }
        model.refreshSettings()
        drop.show(under: anchor, on: screen, from: host)
    }

    /// L'aperçu ne s'anime que si on le regarde : une fenêtre de réglages oubliée derrière une autre app
    /// ferait travailler l'écran sans arrêt.
    private func updatePreview() {
        let facing = window?.isVisible == true && window?.occlusionState.contains(.visible) == true
            && (window?.isKeyWindow == true || testing)
        previewMeter.clock.cap = model.plan == .full ? nil : 30
        previewMeter.run(drop.isShown || facing ? "aperçu" : nil, listen: false)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { updatePreview() }
    func windowDidResignKey(_ notification: Notification) { updatePreview() }

    /// La fenêtre des réglages. Par-dessus une app en plein écran, macOS ne la montrerait pas :
    /// le panneau se déroule alors sous l'encoche.
    @objc private func showWindow() {
        updater.lookSoon(after: 600)
        if let screen = NotchController.screen(), FullScreenWatcher.isFullScreen(screen) {
            model.refreshSettings()
            drop.show(under: model.geometry.frame(model.geometry.notch), on: screen)
            return
        }
        drop.close()
        let shown = window ?? makeWindow()
        window = shown
        if shown.isMiniaturized { shown.deminiaturize(nil) }
        model.refreshSettings()
        NSApp.activate(ignoringOtherApps: true)
        shown.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: SettingsView(
            model: model, updater: updater, state: state, meter: previewMeter, inWindow: true)
            .frame(height: min(SettingsView.size.height + 14, (NSScreen.main?.visibleFrame.height ?? 800) - 40))
            .ignoresSafeArea())
        content.sizingOptions = .preferredContentSize
        let made = NSWindow(contentViewController: content)
        made.title = "Lucarne"
        made.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        made.isMovableByWindowBackground = true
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

    /// Si la fenêtre dépasse en bas de l'écran, elle remonte.
    func windowDidResize(_ notification: Notification) {
        guard let window = window, let visible = window.screen?.visibleFrame,
              window.frame.minY < visible.minY else { return }
        let lowest = min(visible.minY, visible.maxY - window.frame.height)
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: lowest))
    }

    func windowDidBecomeKey(_ notification: Notification) { model.refreshSettings(); updatePreview() }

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
            entry("Mettre à jour…", #selector(update)),
            .separator(),
            entry("Réglages…", #selector(showWindow), ","),
            entry("Écran d'ambiance", #selector(openAmbient), "e"),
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
                string: "Musique, fichiers, agenda et miroir dans l'encoche. Avec Rebord : lumière et vidéo.",
                attributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: NSColor.secondaryLabelColor])
        ])
    }

    // MARK: Essai automatique (lancé par GitHub)

    private func check(_ what: String, _ passed: Bool, _ detail: String = "") {
        if !passed { failures += 1 }
        print("SONDE \(passed ? "ok" : "ECHEC") : \(what) \(detail)")
    }

    /// Les animations confiées à macOS dans cette vue.
    private func animations(in view: NSView) -> [String] {
        func walk(_ layer: CALayer) -> [String] {
            (layer.animationKeys() ?? []) + (layer.mask.map(walk) ?? []) + (layer.sublayers ?? []).flatMap(walk)
        }
        return view.layer.map(walk) ?? []
    }

    private func post(_ name: Notification.Name, _ info: [String: Any]) {
        DistributedNotificationCenter.default().postNotificationName(
            name, object: nil, userInfo: info, deliverImmediately: true)
    }

    /// La fenêtre ne doit pas changer de taille ; seule la zone sensible suit la forme.
    private func checkShape(_ what: String, _ state: NotchState) {
        let frame = notch.frame, geometry = model.geometry
        let hot = notch.hotRect
        check(what, frame.size == geometry.windowSize && abs(frame.maxY - geometry.screen.maxY) < 1
              && hot == geometry.hotRect(for: state, banner: model.banner != nil),
              "(fenêtre \(Int(frame.width))×\(Int(frame.height)), zone \(Int(hot.width))×\(Int(hot.height)))")
    }

    /// Pour information : la fenêtre que macOS désigne sous un point (le vrai clic est essayé ailleurs).
    private func under(_ x: CGFloat, _ y: CGFloat) -> String {
        let point = CGPoint(x: notch.frame.minX + x, y: notch.frame.minY + y)
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        return number == notch.windowNumber ? "l'encoche" : "autre chose"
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

    /// Un morceau au titre et à l'album assez longs pour juger la place.
    private var longSong: NowPlaying {
        NowPlaying(title: "Instant Crush (feat. Julian Casablancas)", artist: "Daft Punk",
                   album: "Random Access Memories", playing: true, source: "Musique")
    }

    private func extraSamples() -> [URL] {
        ["lucarne-photo-de-vacances.txt", "lucarne-devis.txt"].map { name in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? "essai".write(to: file, atomically: true, encoding: .utf8)
            return file
        }
    }

    /// Des rendez-vous inventés : les Mac de GitHub n'ont pas d'agenda.
    private func tryClips(_ text: String, secret: Bool = false) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        if secret { board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
    }

    /// Le paysage à six moments, sur une planche.
    private func savePalette() {
        guard let folder = ProcessInfo.processInfo.environment["LUCARNE_APERCUS"] else { return }
        let hours: [(Double, Int, Double)] = [(8.4, 361, 0.6), (13, 361, 0.6), (17.6, 361, 0.6), (2, 361, 0.12), (6.2, 172, 0.5), (22.6, 172, 0.5)]
        let sheet = NSImage(size: NSSize(width: 1200, height: 1125), flipped: false) { _ in
            for (index, one) in hours.enumerated() {
                let art = AmbientArt.draw(1024) { SkyPainter(SkyMoment(hour: one.0, day: one.1, moon: one.2)).paint($0, side: 1024) }
                guard let picture = art?.image else { continue }
                NSGraphicsContext.current?.cgContext.draw(picture, in: CGRect(x: Double(index % 2) * 600, y: 750 - Double(index / 2) * 375, width: 600, height: 375).insetBy(dx: 2, dy: 2))
            }
            return true
        }
        guard let data = sheet.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) })?.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: folder + "/65-ciels.png"))
    }

    private func sampleEvents() -> [NextEvent] {
        let now = Date()
        func event(_ title: String, in minutes: Double) -> NextEvent {
            let start = now.addingTimeInterval(minutes * 60)
            return NextEvent(title: title, start: start, end: start.addingTimeInterval(3600))
        }
        return [event("Point avec l'équipe projet", in: 25), event("Appeler la mairie", in: 180),
                event("Dentiste", in: 1500), event("Déjeuner avec Sam", in: 1800)]
    }

    /// Image de l'encoche ou de la fenêtre, pour la regarder depuis GitHub.
    private func snapshot(_ view: NSView?, _ name: String, scale: Int = 1) {
        guard let folder = ProcessInfo.processInfo.environment["LUCARNE_APERCUS"], let view = view,
              var picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        if scale > 1, let larger = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale,
            pixelsHigh: Int(view.bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            larger.size = view.bounds.size
            picture = larger
        }
        view.cacheDisplay(in: view.bounds, to: picture)
        guard let data = picture.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    /// Une vraie photo du haut de l'écran : le dessin hors écran ne rend pas toutes les couleurs.
    private func photograph(_ name: String, size: CGSize = CGSize(width: 320, height: 48)) {
        guard let folder = ProcessInfo.processInfo.environment["LUCARNE_APERCUS"] else { return }
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        let left = Int(model.geometry.screen.midX - size.width / 2)
        camera.arguments = ["-x", "-R", "\(left),0,\(Int(size.width)),\(Int(size.height))",
                            folder + "/" + name + ".png"]
        if (try? camera.run()) != nil { camera.waitUntilExit() }
    }

    /// L'icône de la barre des menus, de près.
    private func photographIcon(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["LUCARNE_APERCUS"],
              let button = item.button, let host = button.window, let screen = host.screen else { return }
        let place = host.convertToScreen(button.convert(button.bounds, to: nil)).insetBy(dx: -40, dy: 0)
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        camera.arguments = ["-x", "-R", "\(Int(place.minX)),\(Int(screen.frame.maxY - place.maxY)),\(Int(place.width)),\(Int(place.height))",
                            folder + "/" + name + ".png"]
        if (try? camera.run()) != nil { camera.waitUntilExit() }
    }

    /// Tout l'écran, pour voir le panneau à sa place.
    private func photographAll(_ name: String) {
        photograph(name, size: model.geometry.screen.size)
    }

    /// Essai : le processeur utilisé par l'app jusqu'ici, en secondes.
    private var effort: Double {
        var use = rusage()
        getrusage(RUSAGE_SELF, &use)
        return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6
    }

    private func weigh(_ what: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if weighed.at > 0 {
            print("SONDE mesure \(what) : \(String(format: "%.1f", (effort - weighed.used) / (now - weighed.at) * 100)) % d'un cœur")
        }
        weighed = (effort, now)
    }

    /// Essai : deux secondes de vidéo unie, en 16:9.
    private func testClip() async -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lucarne-essai-\(UUID().uuidString).mp4")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        for k in 0..<60 {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &made)
            guard let frame = made else { return nil }
            CVPixelBufferLockBaseAddress(frame, [])
            if let base = CVPixelBufferGetBaseAddress(frame) {
                let row = CVPixelBufferGetBytesPerRow(frame)
                for y in 0..<360 {
                    let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt32.self)
                    for x in 0..<640 { line[x] = abs(x - k * 10) < 40 ? 0xFFFF_FFFF : 0xFF18_9A50 }
                }
            }
            CVPixelBufferUnlockBaseAddress(frame, [])
            for _ in 0..<200 where !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 5_000_000) }
            feed.append(frame, withPresentationTime: CMTime(value: Int64(k), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed ? url : nil
    }

    /// Une pochette inventée pour l'essai : orange, un disque jaune.
    private func testCover() -> NSImage {
        NSImage(size: NSSize(width: 200, height: 200), flipped: false) { rect in
            NSColor(srgbRed: 0.93, green: 0.36, blue: 0.12, alpha: 1).setFill()
            rect.fill()
            NSColor(srgbRed: 0.99, green: 0.78, blue: 0.2, alpha: 1).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 55, dy: 55)).fill()
            return true
        }
    }

    /// Une pochette dessinée pour l'essai : une montgolfière devant des collines.
    private func balloonCover() -> NSImage {
        NSImage(size: NSSize(width: 1000, height: 1000), flipped: false) { rect in
            NSGradient(colors: [NSColor(srgbRed: 1, green: 0.62, blue: 0.42, alpha: 1), NSColor(srgbRed: 0.25, green: 0.4, blue: 0.85, alpha: 1)])?
                .draw(in: rect, angle: 90)
            for (height, color) in [(330.0, NSColor(srgbRed: 0.45, green: 0.3, blue: 0.6, alpha: 1)), (200.0, NSColor(srgbRed: 0.2, green: 0.16, blue: 0.4, alpha: 1))] {
                let hill = NSBezierPath()
                hill.move(to: .zero)
                hill.line(to: NSPoint(x: 0, y: height))
                hill.curve(to: NSPoint(x: 1000, y: height * 0.8), controlPoint1: NSPoint(x: 330, y: height * 1.7), controlPoint2: NSPoint(x: 600, y: height * 0.3))
                hill.line(to: NSPoint(x: 1000, y: 0))
                color.setFill()
                hill.fill()
            }
            let cloth = NSBezierPath(ovalIn: NSRect(x: 340, y: 400, width: 320, height: 360))
            NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.85, blue: 0.3, alpha: 1), NSColor(srgbRed: 0.85, green: 0.12, blue: 0.2, alpha: 1)])?.draw(in: cloth, angle: -20)
            NSColor(srgbRed: 1, green: 0.95, blue: 0.85, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 455, y: 400, width: 90, height: 360)).fill()
            NSColor(srgbRed: 0.35, green: 0.2, blue: 0.1, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 460, y: 300, width: 80, height: 60), xRadius: 12, yRadius: 12).fill()
            NSColor(white: 0.15, alpha: 1).setStroke()
            for x in [465.0, 535.0] {
                let rope = NSBezierPath()
                rope.move(to: NSPoint(x: x, y: 355)); rope.line(to: NSPoint(x: x + (x < 500 ? -50 : 50), y: 440))
                rope.lineWidth = 5; rope.stroke()
            }
            return true
        }
    }

    /// La recherche chez Apple, avec un morceau connu. Pour information : elle dépend du réseau.
    private func tryStore() {
        let known = [("Get Lucky", "Daft Punk", "Random Access Memories"),
                     ("Blinding Lights", "The Weeknd", "After Hours"),
                     ("No Idea", "Don Toliver", "Heaven Or Hell"), ("Bandit", "Don Toliver", "HARDSTONE PSYCHO"),
                     ("4 Me (feat. Kali Uchis)", "Don Toliver", "Love Sick"), ("Drugs N Hella Melodies (feat. Kali Uchis)", "Don Toliver", "Life of a DON"),
                     ("Don't Stop", "Fleetwood Mac", "Rumours"), ("Ne reviens pas", "Gradur & Heuss L'enfoiré", "Zone 59"),
                     ("Au DD", "PNL", "Deux frères"), ("The Less I Know the Better", "Tame Impala", "Currents"), ("Lettre à une femme", "Ninho", "M.I.L.S 3"),
                     ("Bande organisée (feat. SCH, Kofs, Jul)", "13 Organisé", "13 Organisé"),
                     ("Yellow", "Coldplay", "Parachutes")]
        for (title, artist, album) in known {
            Task {
                let track = NowPlaying(title: title, artist: artist, album: album, playing: true, source: "Musique")
                guard let image = await ArtworkLoader.fromStore(track),
                      let found = ArtworkLoader.Found(image),
                      let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    print("SONDE info pochette en ligne, \(title) : introuvable")
                    return
                }
                let pixels = Palette.pixels(of: picture)
                var vivid = 0
                for start in stride(from: 0, to: pixels.count, by: 4) {
                    let color = pixels[start..<start + 3].map { Double($0) / 255 }
                    let high = color.max() ?? 0, low = color.min() ?? 0
                    if high > 0.2 && (high - low) / high > 0.25 { vivid += 1 }
                }
                let tint = String(format: "%.2f %.2f %.2f", found.tint.r, found.tint.g, found.tint.b)
                print("SONDE info pochette en ligne, \(title) : \(found.side) px, couleur \(tint), \(vivid * 400 / pixels.count) % de points colorés")
            }
        }
    }

    /// Joue un son de 8 secondes, pour vérifier ensuite que l'écoute se branche.
    private func trySound() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lucarne-son.wav")
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
            let frames = AVAudioFrameCount(48_000 * 8)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for i in 0..<Int(frames) {
                buffer.floatChannelData![0][i] = 0.3 * sin(2 * Float.pi * 440 * Float(i) / 48_000)
            }
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            process.arguments = [url.path]
            try process.run()
            player = process
        } catch {
            print("SONDE info écoute : son impossible à jouer, \(error.localizedDescription)")
        }
    }

    /// Pour information : sans autorisation (le Mac d'essai n'en donne pas), le son reste muet.
    private func tapSound() {
        guard #available(macOS 14.2, *), let player = player,
              let object = MusicTap.process(pid: player.processIdentifier) else {
            print("SONDE info écoute : le son d'essai n'apparaît pas côté audio")
            return
        }
        let tap = MusicTap()
        listener = tap
        tap.start([object]) { ok in print("SONDE info écoute : branchement \(ok ? "réussi" : "refusé")") }
    }

    private func endSound() {
        if #available(macOS 14.2, *), let tap = listener as? MusicTap {
            let reading = tap.read()
            print("SONDE info écoute : étape atteinte « \(tap.progress) »")
            print("SONDE info écoute : \(tap.blocks) paquets, son entendu : \(reading.quiet.isFinite), barres \(reading.bars)")
            tap.stop()
        }
        player?.terminate()
    }

    @objc private func selfTest() {
        if testStep == 0 {
            setvbuf(stdout, nil, _IONBF, 0)  // lisible même si l'essai bloque
            testStarted = ProcessInfo.processInfo.systemUptime
            watchMainThread()
        }
        testStep += 1
        print("SONDE étape \(testStep) à \(String(format: "%.1f", ProcessInfo.processInfo.systemUptime - testStarted)) s")
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent("lucarne-essai.txt")
        switch testStep {
        case 1:
            model.coverStyle = .turntable; model.spectrumStyle = .bars
            model.showMusic = true; model.musicWings = true; model.showFiles = true
            model.showLevels = true; model.showCover = true; model.followSound = true
            model.quietInFullScreen = true
            model.announceTracks = false       // essayée à part, plus loin
            model.onlineCover = false          // pas de réseau pour le faux morceau
            model.meter.volume = { 0.8 }       // quel que soit le volume du Mac d'essai
            trySound()
            tryStore()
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
                           "doc.on.clipboard", "doc.on.clipboard.fill", "doc.on.doc", "link", "text.alignleft", "photo", "shuffle", "checkmark", "mountain.2.fill",
                           "airpods", "airpodspro", "airpodsmax", "beats.headphones", "homepod.fill", "headphones", "laptopcomputer", "airplayaudio", "tv", "hifispeaker.fill",
                           "calendar", "speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.2.fill",
                           "speaker.wave.3.fill", "sun.max.fill", "keyboard", "goforward", "gobackward",
                           "arrow.clockwise", "doc.text", "timer", "bell.fill", "plus", "xmark", "video.fill",
                           "sparkles", "briefcase.fill", "moon.fill", "tray.and.arrow.down.fill", "waveform",
                           "textformat", "metronome.fill", "photo.fill", "magnifyingglass", "lock.shield.fill",
                           "play.rectangle.fill", "cursorarrow.rays", "cursorarrow", "hand.draw.fill",
                           "cup.and.saucer", "cup.and.saucer.fill", "speedometer", "dock.rectangle", "power",
                           "arrow.down.circle", "doc.richtext.fill", "doc.text.fill", "person.crop.circle.fill",
                           "sparkles.tv.fill", "arrow.up.left.and.arrow.down.right", "arrow.left.and.right.square.fill",
                           "paintpalette.fill", "hourglass"]
            let missing = symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
            check("symboles", missing.isEmpty, missing.joined(separator: ", "))
            if let main = NSScreen.screens.first, let id = FullScreenWatcher.displayID(main) {
                check("bureaux lus par macOS", FullScreenWatcher.currentSpaceIsFullScreen(id) != nil)
                check("le bureau d'essai n'est pas en plein écran", !FullScreenWatcher.isFullScreen(main))
            }
            check("fenêtre posée", notch.isVisible)
            checkShape("encoche fermée", .closed)
            print("SONDE info sous la marge : \(under(10, 10)) ; sous la forme : \(under(notch.frame.width / 2, notch.frame.height - 6))")
            // Une faute dans un ordre à Musique ne se verrait qu'au clic : on les compile tous.
            var orders = [Player.music.positionScript, Player.music.script(Player.music.seekOrder(42.4))]
            for key in [MediaKey.playPause, .next, .previous] {
                orders.append(Player.music.script(Player.music.order(key)))
            }
            var problem: NSDictionary?
            let readable = orders.allSatisfy { NSAppleScript(source: $0)?.compileAndReturnError(&problem) == true }
            check("ordres à Musique compilables", readable, "\(problem?[NSAppleScript.errorMessage] ?? "")")
            model.setOpen(true)
        case 2:
            checkShape("encoche ouverte", .open)
            try? "essai".write(to: sample, atomically: true, encoding: .utf8)
            model.add([sample, sample])
            check("fichier posé une seule fois", model.shelf.count == 1
                  && model.shelf.first?.lastPathComponent == "lucarne-essai.txt")
            let invented = NowPlaying(title: "Morceau d'essai", artist: "Lucarne", album: "Essais",
                                      playing: true, source: "Musique")
            let cover = ArtworkLoader.Found(testCover())
            check("pochette d'essai lisible", cover != nil)
            if let cover = cover { model.rememberCover(cover, for: invented) }
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": "Morceau d'essai",
                                          "Artist": "Lucarne", "Album": "Essais"])
        case 3:
            // Sur un Mac d'essai chargé, l'annonce du morceau met parfois plusieurs secondes.
            if model.track?.title != "Morceau d'essai", patience > 0 { patience -= 1; testStep -= 1; break }
            check("titre reçu", model.track?.title == "Morceau d'essai", model.track?.title ?? "rien")
            tapSound()
        case 4:
            if model.cover == nil, patience > 0 { patience -= 1; testStep -= 1; break }
            check("pochette affichée avec le morceau", model.cover != nil)
            check("couleur tirée de la pochette", model.tint.r > model.tint.b, "\(model.tint)")
            check("barres en mouvement", (model.meter.bars.max() ?? 0) > 0.05, "\(model.meter.bars)")
            snapshot(notch.content, "1-ouverte")
            // Le bouton « Vider », repéré dans la forme ouverte (la fenêtre a une marge autour).
            let shape = model.geometry.openedSize
            click(CGPoint(x: (notch.frame.width - shape.width) / 2 + 395,
                          y: notch.frame.height - shape.height + 36))
        case 5:
            check("le bouton « Vider » répond au clic", model.shelf.isEmpty, "(\(model.shelf.count) fichier)")
            model.setOpen(false)
        case 6:
            endSound()
            checkShape("encoche avec musique", .activity)
            check("musique à côté de l'encoche", model.activity == .music)
            snapshot(notch.content, "2-musique")
            model.fullScreen = true
            check("en plein écran, plus de musique à côté de l'encoche",
                  model.activity == nil && model.state == .closed)
            model.showLevel(LevelNotice(kind: .volume, value: 0.7))
            check("en plein écran, pas d'affichage du volume", model.activity == nil)
            model.fullScreen = false
            post(LevelNotice.name, ["kind": "keyboard", "value": 0.4])
        case 7:
            check("liaison Rebord", model.activity == .level(LevelNotice(kind: .keyboard, value: 0.4)))
            snapshot(notch.content, "3-reglage")
        case 8, 9:
            break  // le réglage s'efface au bout de 1,6 s
        case 10:
            check("retour à la musique", model.activity == .music)
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
        case 11:
            check("lecture arrêtée", model.activity == nil && model.track == nil)
            check("barres à plat et pochette retirée",
                  model.meter.bars.allSatisfy { $0 == 0 } && model.cover == nil)
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)  // comme un clic dans le Dock
        case 12:
            checkShape("encoche refermée", .closed)
            let size = window?.frame.size ?? .zero
            check("réglages affichés", window?.isVisible == true, "(\(Int(size.width))×\(Int(size.height)))")
            if let window = window, let visible = window.screen?.visibleFrame {
                check("réglages entiers à l'écran", visible.contains(window.frame),
                      "(\(window.frame) dans \(visible))")
            }
            check("icône dans le Dock", NSApp.activationPolicy() == .regular)
            snapshot(window?.contentView, "4-reglages", scale: 2)
            window?.performClose(nil)
            model.showDock = false
        case 13:
            check("sans icône dans le Dock", NSApp.activationPolicy() == .accessory)
            check("réglages fermés", window?.isVisible == false)
            model.showDock = true
            // La souris tout en haut de l'écran, sur l'encoche : le cas le plus courant.
            CGWarpMouseCursorPosition(CGPoint(x: model.geometry.screen.midX, y: 0))
        case 14:
            let mouse = NSEvent.mouseLocation
            print("SONDE souris à \(Int(mouse.x)), \(Int(mouse.y)) ; ouverte d'elle-même : \(model.isOpen)")
            notch.followsPointer = true
            if !model.isOpen { notch.hover() }
        case 15:
            check("s'ouvre quand la souris est sur l'encoche", model.isOpen && model.state == .open)
            CGWarpMouseCursorPosition(CGPoint(x: model.geometry.screen.midX, y: model.geometry.screen.height / 2))
        case 16:
            break  // le temps de constater que la souris est partie
        case 17:
            check("se referme quand la souris s'éloigne", !model.isOpen && model.state == .closed)
            checkShape("encoche refermée après le survol", .closed)
            notch.followsPointer = false
        // Les styles de pochette et de spectre, pour les regarder depuis GitHub.
        case 18:
            model.add([sample])
            let cover = ArtworkLoader.Found(testCover())
            let invented = NowPlaying(title: "Morceau d'essai", artist: "Lucarne", album: "Essais",
                                      playing: true, source: "Musique")
            if let cover = cover { model.rememberCover(cover, for: invented) }
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": "Morceau d'essai",
                                          "Artist": "Lucarne", "Album": "Essais"])
            model.coverStyle = .turntable
            model.spectrumStyle = .wave
            model.setOpen(true)
        case 19: break
        case 20:
            check("le disque tourne pendant la lecture", model.discTurning)
            snapshot(notch.content, "5-platine-onde")
            model.coverStyle = .vinyl
            model.spectrumStyle = .pulse
        case 21: break
        case 22:
            snapshot(notch.content, "6-vinyle-pulsation")
            model.coverStyle = .square
            model.spectrumStyle = .dots
        case 23: break
        case 24:
            snapshot(notch.content, "7-pochette-points")
            model.coverStyle = .turntable
            model.spectrumStyle = .bars
            post(NowPlaying.musicNotice, ["Player State": "Paused", "Name": "Morceau d'essai",
                                          "Artist": "Lucarne", "Album": "Essais"])
        case 25, 26, 27, 28: break  // le disque s'arrête de lui-même
        case 29:
            check("le disque s'arrête en pause", !model.discTurning && !model.platter.spinning)
            snapshot(notch.content, "8-pause")
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": "Morceau d'essai",
                                          "Artist": "Lucarne", "Album": "Essais"])
            model.setOpen(false)
        case 30: break
        case 31:
            snapshot(notch.content, "9-ailes-platine")
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
        // La vidéo annoncée par Rebord, le titre qui descend et la barre d'avancement.
        case 32:
            post(VideoNotice.name, ["jumps": 3, "current": 65.0, "duration": 600.0])
        case 33:
            check("vidéo de Rebord dans l'encoche",
                  model.activity == .video(VideoNotice(jumps: 3, current: 65, duration: 600)),
                  "\(String(describing: model.activity))")
            check("position dans la bande", model.banner == .video(current: 65, duration: 600))
            checkShape("encoche avec la bande", .activity)
            snapshot(notch.content, "10-video")
        case 34, 35: break  // la vidéo s'efface au bout de 1,6 s
        case 36:
            check("la vidéo s'efface", model.activity == nil && model.banner == nil)
            checkShape("bande repliée", .closed)
            model.announceTracks = true
            let fresh = NowPlaying(title: "Un nouveau morceau", artist: "Lucarne", album: "Essais",
                                   playing: true, source: "Musique")
            if let cover = ArtworkLoader.Found(testCover()) { model.rememberCover(cover, for: fresh) }
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": "Un nouveau morceau",
                                          "Artist": "Lucarne", "Album": "Essais"])
        case 37:
            check("titre annoncé sous l'encoche",
                  model.banner == .song(title: "Un nouveau morceau", artist: "Lucarne"),
                  "\(String(describing: model.banner))")
            snapshot(notch.content, "11-titre")
        case 38, 39, 40, 41: break  // l'annonce dure 2,8 s
        case 42:
            check("le titre se replie", model.banner == nil && model.activity == .music)
            model.setOpen(true)
            model.showPlayback(Playback(position: 42, duration: 215,
                                        read: Date().timeIntervalSinceReferenceDate, playing: true))
        case 43: break
        case 44:
            snapshot(notch.content, "12-avancement")
            check("encoche ouverte : Rebord garde sa bulle", !UserDefaults.standard.bool(forKey: "showsRebord"))
            model.setOpen(false)
        case 45:
            check("encoche fermée : Rebord peut s'y afficher", UserDefaults.standard.bool(forKey: "showsRebord"))
            model.fullScreen = true
            check("en plein écran : Rebord garde sa bulle", !UserDefaults.standard.bool(forKey: "showsRebord"))
            model.fullScreen = false
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
        // La batterie : les Mac d'essai n'en ont pas, on fait semblant qu'elle change.
        case 46: break  // le temps que la musique se replie
        case 47:
            model.showBattery = true
            model.rehearseBattery(from: 21, to: 20)
        case 48: break
        case 49:
            check("alerte à 20 %",
                  model.activity == .charge(BatteryState(percent: 20, charging: false, plugged: false)),
                  "\(String(describing: model.activity))")
            snapshot(notch.content, "13-batterie-20")
            photograph("17-ecran-20")
            model.rehearseBattery(from: 11, to: 10)
        case 50: break
        case 51:
            check("alerte à 10 %",
                  model.activity == .charge(BatteryState(percent: 10, charging: false, plugged: false)),
                  "\(String(describing: model.activity))")
            snapshot(notch.content, "14-batterie-10")
            photograph("18-ecran-10")
            model.rehearseBattery(from: 64, to: 64, plugged: true)
        case 52: break
        case 53:
            check("chargeur branché",
                  model.activity == .charge(BatteryState(percent: 64, charging: true, plugged: true)),
                  "\(String(describing: model.activity))")
            snapshot(notch.content, "15-chargeur")
            photograph("19-ecran-chargeur")
            model.rehearseBattery(from: 64, to: 64, wasPlugged: true)
        case 54: break
        case 55:
            check("chargeur débranché",
                  model.activity == .charge(BatteryState(percent: 64, charging: false, plugged: false)),
                  "\(String(describing: model.activity))")
            photograph("20-ecran-debranche")
            model.setOpen(true)
        case 56: break
        case 57:
            snapshot(notch.content, "16-panneau-batterie")
            model.setOpen(false)
        // Les cartes se partagent le panneau, selon celles qu'on garde.
        case 58:
            model.clearShelf()
            model.add([sample] + extraSamples())
            model.coverStyle = .turntable; model.spectrumStyle = .bars
            if let cover = ArtworkLoader.Found(balloonCover()) { model.rememberCover(cover, for: longSong) }
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": longSong.title,
                                          "Artist": longSong.artist, "Album": longSong.album])
            model.showFiles = false; model.showAgenda = false; model.showMirror = false
            model.setOpen(true)
        case 59:
            model.showPlayback(Playback(position: 42, duration: 215,
                                        read: Date().timeIntervalSinceReferenceDate, playing: true))
        case 60: break
        case 61:
            snapshot(notch.content, "21-musique-seule", scale: 2)
            // Une vraie photo : le dessin hors écran ne floute pas la lumière de la pochette.
            photograph("31-ecran-musique-seule", size: model.geometry.openedSize)
            model.showAgenda = true; model.showMirror = true
            model.rehearseAgenda(sampleEvents())
        case 62: break
        case 63:
            snapshot(notch.content, "22-musique-agenda", scale: 2)
            photograph("56-pochette-et-agenda", size: model.geometry.openedSize)
            model.coverFull = false
            model.mirrorOn = true
        case 64: break
        case 65:
            snapshot(notch.content, "23-musique-miroir-ouvert", scale: 2)
            model.mirrorOn = false
            model.showMusic = false
        case 66: break
        case 67:
            snapshot(notch.content, "24-agenda-miroir", scale: 2)
            model.showMirror = false
        case 68: break
        case 69:
            snapshot(notch.content, "25-agenda-seul", scale: 2)
            model.showAgenda = false; model.showFiles = true
        case 70: break
        case 71:
            snapshot(notch.content, "26-fichiers-seuls", scale: 2)
            model.showAgenda = true; model.rehearseAgenda(sampleEvents())
        case 72: break
        case 73:
            snapshot(notch.content, "27-fichiers-agenda", scale: 2)
            model.showFiles = false; model.showAgenda = false; model.showMirror = true
        case 74: break
        case 75:
            snapshot(notch.content, "28-miroir-seul", scale: 2)
            model.showMirror = false
        case 76: break
        case 77:
            snapshot(notch.content, "29-rien", scale: 2)
            model.coverFull = true
            model.showMusic = true; model.showFiles = true
        case 78: break
        case 79:
            snapshot(notch.content, "30-musique-fichiers", scale: 2)
            photograph("57-pochette-et-fichiers", size: model.geometry.openedSize)
            model.showAgenda = true; model.showMirror = true
            model.rehearseAgenda(nil)
            model.setOpen(false)
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
        // Le grand lecteur quand rien ne joue.
        case 80: break
        case 81:
            model.showFiles = false; model.showAgenda = false; model.showMirror = false
            model.setOpen(true)
        case 82: break
        case 83:
            snapshot(notch.content, "32-musique-seule-a-l-arret", scale: 2)
            model.showFiles = true; model.showAgenda = true; model.showMirror = true
            model.setOpen(false)
        // La cadence : celle de l'écran, plus les 30 images par seconde d'avant.
        case 84:
            model.showTimer = true; model.halo = true; model.remind = false
            model.saving = .never
            let song = NowPlaying(title: "Morceau d'essai", artist: "Lucarne", album: "Essais",
                                  playing: true, source: "Musique")
            if let cover = ArtworkLoader.Found(testCover()) { model.rememberCover(cover, for: song) }
            model.announceTracks = false
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": song.title,
                                          "Artist": song.artist, "Album": song.album])
        case 85: break
        case 86:
            measured = (model.meter.clock.frames, ProcessInfo.processInfo.systemUptime)
        case 87:
            let best = FrameClock.best(NotchController.screen()), asked = model.meter.clock.rate
            let seconds = ProcessInfo.processInfo.systemUptime - measured.at
            let seen = Double(model.meter.clock.frames - measured.frames) / seconds
            print("SONDE info cadence : \(Int(seen.rounded())) images par seconde, écran à \(best)")
            // Un écran virtuel change parfois un peu de cadence pendant l'essai.
            check("cadence demandée", asked >= 30, "(\(asked), écran à \(FrameClock.wanted(NotchController.screen())))")
            let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            print("SONDE info animations réduites : \(calm)")
            check("les images suivent l'écran", seen > 5, "(\(seen))")
            model.saving = .auto
            photograph("33-ecran-halo", size: CGSize(width: 320, height: 60))
            Thread.sleep(forTimeInterval: 0.12)
            photograph("33-ecran-halo-bis", size: CGSize(width: 320, height: 60))
            // Le minuteur, avec la musique puis sans.
            model.startTimer(1500)
        case 88: break
        case 89:
            check("minuteur à côté de l'encoche", model.activity == .timer && model.musicBeside)
            photograph("34-ecran-minuteur-musique")
            model.timerOpen = true
            model.setOpen(true)
        case 90: break
        case 91:
            snapshot(notch.content, "35-minuteur-ouvert", scale: 2)
            model.toggleTimer()
            check("minuteur en pause", model.countdown?.running == false)
            model.stopTimer()
        case 92: break
        case 93:
            snapshot(notch.content, "36-minuteur-durees", scale: 2)
            model.timerOpen = false
            notch.act(on: .up)
            check("balayer vers le haut referme", !model.isOpen)
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
            model.startTimer(2.4)
        case 94: break
        case 95:
            check("minuteur seul", model.activity == .timer && !model.musicBeside)
            photograph("37-ecran-minuteur-seul")
        case 96, 97: break
        case 98:
            check("le minuteur sonne", model.activity == .rung(2.4) && model.countdown == nil,
                  "\(String(describing: model.activity))")
            photograph("38-ecran-minuteur-fini", size: CGSize(width: 320, height: 76))
        // Le rendez-vous qui approche. L'alerte du minuteur dure 7,6 s : on la remplace.
        case 99:
            model.startTimer(600); model.stopTimer()
            model.remind = true
            let start = Date().addingTimeInterval(280)
            model.rehearseAgenda([NextEvent(title: "Point avec l'équipe projet", start: start,
                                            end: start.addingTimeInterval(1800),
                                            link: URL(string: "https://meet.google.com/abc-defg-hij"))])
            model.lookAhead()
        case 100: break
        case 101:
            var announced = false
            if case .event? = model.activity { announced = true }
            check("rendez-vous annoncé", announced && model.banner == .note(title: "Point avec l'équipe projet", detail: ""))
            photograph("39-ecran-rendez-vous", size: CGSize(width: 320, height: 76))
            notch.act(on: .down)
            check("balayer vers le bas ouvre", model.isOpen)
        case 102: break
        case 103:
            snapshot(notch.content, "40-rejoindre", scale: 2)
            model.rehearseAgenda(nil)
            model.setOpen(false)
        // Les réglages, onglet par onglet, dans le panneau qui se déroule de l'icône.
        case 104:
            model.choice = Mood.all.choice
            check("ambiance « Tout »", model.choice == Mood.all.choice && model.showTimer && model.halo)
            state.page = .essential
            toggleDrop()
        case 105: break
        case 106:
            check("panneau des réglages déroulé", drop.isShown && drop.isOnScreen)
            check("l'aperçu bouge", previewMeter.clock.running)
            photographAll("41-reglages-essentiel")
            state.page = .music
        case 107: break
        case 108:
            photographAll("42-reglages-musique")
            state.page = .alerts
        case 109: break
        case 110:
            photographAll("43-reglages-alertes")
            state.page = .general
            model.awake = true
        case 111: break
        case 112:
            photographAll("44-reglages-general")
            model.awake = false
            for mood in Mood.allCases {
                model.choice = mood.choice
                check("ambiance « \(mood.name) » reconnue", model.choice == mood.choice)
            }
            model.choice = Mood.all.choice
            toggleDrop()
        case 113: break
        case 114:
            check("panneau refermé, aperçu arrêté", !drop.isShown && !drop.isOnScreen && !previewMeter.clock.running)
            // L'écran d'ambiance : une pochette avec un sujet, puis les trois styles.
            let song = NowPlaying(title: "Au-dessus des collines", artist: "Lucarne", album: "Ambiance",
                                  playing: true, source: "Musique")
            if let cover = ArtworkLoader.Found(balloonCover()) { model.rememberCover(cover, for: song) }
            post(NowPlaying.musicNotice, ["Player State": "Playing", "Name": song.title,
                                          "Artist": song.artist, "Album": song.album])
        case 115: UserDefaults.standard.set(true, forKey: "ambientUsed"); model.coverReady()
        case 116:
            // Comme à l'usage : la pochette est là depuis quelques secondes.
            if !ambient.prepared, patience > 0 { patience -= 1; testStep -= 1; break }
            model.ambientStyle = .stretched
            print("SONDE info ambiance préparée avant l'ouverture : \(ambient.prepared)")
            let began = ProcessInfo.processInfo.systemUptime
            model.openAmbient()
            let spent = (ProcessInfo.processInfo.systemUptime - began) * 1000
            print("SONDE mesure ouverture de l'ambiance : \(Int(spent)) ms")
            check("l'écran d'ambiance s'ouvre sans attente", spent < 400 && ambient.prepared)
            // Le morceau suivant du même album : la pochette est là tout de suite.
            let next = NowPlaying(title: "Une autre piste", artist: "Lucarne", album: "Ambiance", playing: true, source: "Musique")
            check("même album, pochette immédiate", model.knowsCover(of: next))
            check("écran d'ambiance ouvert", ambient.isOpen && model.activity == nil)
        case 117, 118, 119, 120, 121: break
        case 122:
            print("SONDE info ambiance : carte graphique \(ambient.backdrop?.ready == true), sujet détaché \(ambient.backdrop?.depth == true), \(ambient.frames) images")
            check("le fond bouge", ambient.backdrop?.ready != true || ambient.frames > 10, "(\(ambient.frames))")
            photographAll("45-ambiance-etiree")
            model.ambientStyle = .framed
        case 123:
            // La même pochette en plus grand : l'animation ne doit pas repartir de zéro.
            if !ambient.lively, patience > 0 { patience -= 1; testStep -= 1; break }
            showsBefore = ambient.backdrop?.shows ?? 0
            if let bigger = ArtworkLoader.Found(balloonCover()) { model.enlargeCover(bigger) }
        case 124: break
        case 125: if !ambient.lively, patience > 0 { patience -= 1; testStep -= 1 }
        case 126:
            check("en plus grand, sans relancer l'animation", ambient.lively && (ambient.backdrop?.shows ?? 0) == showsBefore + 1,
                  "(\((ambient.backdrop?.shows ?? 0) - showsBefore) affichage)")
            photographAll("46-ambiance-encadree")
            model.ambientStyle = .stretched
            ambient.state.controls = false
            comparing = true
            Task { await compareSlides(); comparing = false }
        case 127:
            if comparing { testStep -= 1; break }
            model.ambientStyle = .colors
        case 128:
            // La vidéo d'un album : on en fabrique une, verte, et on la range.
            Task {
                guard let track = model.track, let clip = await testClip() else { check("vidéo d'essai fabriquée", false); return }
                model.ambientStyle = .stretched
                try? model.keepFilm(clip, for: track)
            }
        case 129, 130, 131, 132, 133: break
        case 134:
            check("la vidéo de l'album tourne", ambient.backdrop?.ready != true || ambient.backdrop?.film?.started == true)
            photographAll("52-ambiance-video")
            if let track = model.track { model.removeFilm(for: track) }
            model.ambientStyle = .colors
        case 135:
            check("vidéo retirée", model.film == nil && ambient.backdrop?.film == nil)
        case 136:
            ambient.state.controls = true
        case 137:
            photographAll("47-ambiance-couleurs")
            ambient.close()
            check("la musique revient dans l'encoche", !ambient.isOpen && model.activity == .music)
            state.page = .ambient
            toggleDrop()
        case 138, 139: break
        case 140:
            photographAll("48-reglages-ambiance")
            toggleDrop()
            model.ambientStyle = .stretched
            // Le point bleu : une très vieille version trouve celle de GitHub, la dernière ne trouve rien.
            Task { await updater.look(installed: "0.0.1") }
        case 141, 142, 143, 144: break
        case 145:
            check("nouvelle version repérée sur GitHub", updater.available != nil && model.updateReady,
                  "(\(updater.available ?? "aucune"))")
            check("point bleu sur l'icône", item.button?.subviews.contains { $0 is MenuBarDot } == true)
            photographIcon("49-point-icone")
            model.setOpen(true)
        case 146, 147: break
        case 148:
            photographAll("50-point-encoche")
            notch.dismiss()
            state.page = .general
            toggleDrop()
        case 149, 150: break
        case 151:
            photographAll("51-point-reglages")
            toggleDrop()
            Task { await updater.look(installed: "999.0") }
        case 152, 153, 154, 155: break
        case 156:
            check("à jour : plus de point", updater.available == nil && !model.updateReady
                  && item.button?.subviews.contains { $0 is MenuBarDot } == false)
        case 157:
            // Ce que coûtent les barres au fil de la batterie, encoche fermée.
            model.saving = .never
        case 158: weighed = (effort, ProcessInfo.processInfo.systemUptime)
        case 159, 160, 161, 162, 163, 164, 165: break
        case 166:
            weigh("barres, pleine vitesse")
            measured = (model.meter.clock.rate, 0)
            check("à pleine vitesse, le disque tourne tout seul", animations(in: notch.content).contains("tours"))
            model.saving = .always
            check("les barres ralentissent sur batterie", model.meter.clock.rate <= 30 && model.meter.clock.running, "(\(measured.frames) puis \(model.meter.clock.rate))")
        case 167, 168, 169, 170, 171, 172, 173: break
        case 174:
            weigh("barres, économie")
            // Une seule animation confiée à macOS, et il recompose l'écran à pleine vitesse tant qu'elle dure.
            let alone = animations(in: notch.content)
            check("sur batterie, rien ne bouge entre deux battements", alone.isEmpty, "\(alone)")
            check("sur batterie, le disque avance avec les barres", notch.content.all(DiscView.self).contains { $0.guided })
            measured = (notch.content.all(BarsView.self).map(\.moves).max() ?? 0, 0)
        case 175:
            check("et les barres bougent toujours", (notch.content.all(BarsView.self).map(\.moves).max() ?? 0) > measured.frames)
            model.rehearseSleep(true)
            check("écran éteint : plus rien ne tourne", !model.meter.clock.running && !model.discTurningSoon)
        case 176, 177, 178, 179, 180, 181: break
        case 182:
            weigh("écran éteint")
            model.rehearseSleep(false)
            check("l'écran se rallume : les barres repartent", model.meter.clock.running)
            model.saving = .auto
            // Un casque se connecte.
            model.soundMoved(SoundOutput(name: "AirPods Pro de Timéo", link: .bluetooth))
        case 183: break
        case 184:
            check("casque annoncé", model.activity == .sound(SoundOutput(name: "AirPods Pro de Timéo", link: .bluetooth))
                  && model.banner == .note(title: "AirPods Pro de Timéo", detail: "Connecté"))
            photographAll("60-casque")
            // macOS apprend sa batterie : l'annonce se complète.
            let pods = SoundOutput(name: "AirPods Pro de Timéo", link: .bluetooth), charge = AccessoryCharge(left: 85, right: 88, box: 60)
            model.charged(pods, charge)
            check("casque : sa batterie s'affiche", model.activity == .sound(SoundOutput(name: pods.name, link: .bluetooth, charge: charge))
                  && model.banner == .note(title: pods.name, detail: "Boîtier 60 %") && model.earphones?.charge?.level == 85)
            // Les copies récentes, avec un vrai presse-papiers.
            model.showClips = true
            check("copies récentes : la surveillance tourne", model.clipboard.running)
            tryClips("https://www.apple.com/fr/")
        case 185: model.clipboard.look(); tryClips("#1E90FF")
        case 186: model.clipboard.look(); tryClips("mot-de-passe", secret: true)
        case 187:
            photographAll("66-casque-batterie")
            model.clipboard.look()
            check("copies : le mot de passe est ignoré", model.clips.map(\.title) == ["#1E90FF", "https://www.apple.com/fr/"], "\(model.clips.map(\.title))")
            let board = NSPasteboard.general
            board.clearContents()
            let small = NSImage(size: NSSize(width: 120, height: 80), flipped: false) { NSColor.systemPink.setFill(); $0.fill(); return true }
            if let data = small.tiffRepresentation { board.setData(data, forType: .tiff) }
        case 188:
            model.clipboard.look()
            check("copies : une image", model.clips.first?.symbol == "photo")
            tryClips("On se retrouve à 19 h devant la gare, je prends les billets et tu ramènes le dessert ?")
        case 189:
            model.clipboard.look()
            model.setOpen(true)
            model.clipsOpen = true
        case 190: break
        case 191:
            photographAll("61-copies")
            if let link = model.clips.last {
                model.copyAgain(link)
                check("copier à nouveau", NSPasteboard.general.string(forType: .string) == "https://www.apple.com/fr/" && model.clips.first?.id == link.id)
            }
        case 192:
            model.clipboard.look()
            check("copier à nouveau ne double pas", model.clips.count == 4, "(\(model.clips.count))")
            model.showClips = false
            check("copies éteintes : tout est oublié", model.clips.isEmpty && !model.clipboard.running && !model.clipsOpen)
            // La carte de la musique au large : volume et lecture aléatoire.
            model.showFiles = false; model.showAgenda = false; model.showMirror = false
            model.showPlayback(Playback(position: 42, duration: 215, read: Date().timeIntervalSinceReferenceDate, playing: true), shuffled: true)
            model.setLoudness(0.45)
        case 193: break
        case 194:
            photographAll("62-musique-volume")
            model.soundMoved(SoundOutput(name: "Haut-parleurs", link: .builtIn))
            check("casque parti : plus de batterie dans l'encoche", model.earphones == nil)
            model.showFiles = true; model.showAgenda = true; model.showMirror = true
            notch.dismiss()
            post(NowPlaying.musicNotice, ["Player State": "Stopped"])
        case 195: break
        // Une vidéo en plein écran sur un Mac à encoche : la fenêtre s'en va tout à fait, et revient dès qu'il le faut.
        case 196:
            truly = model.geometry
            if let screen = NotchController.screen()?.frame {
                model.geometry = NotchGeometry.make(screen: screen, safeTop: 32, leftArea: (screen.width - 185) / 2, rightArea: (screen.width - 185) / 2, menuBar: 32)
            }
            model.fullScreen = true
        case 197: break
        case 198:
            notch.stepAside(false)
            check("plein écran sans vidéo : la fenêtre reste", notch.isVisible && model.state == .closed)
            notch.stepAside(true)
            check("vidéo en plein écran : la fenêtre s'en va", !notch.isVisible && notch.aside)
            notch.scouted(NSPoint(x: 12, y: 12))
            check("la souris ailleurs n'y change rien", notch.aside)
            let place = model.geometry.frame(model.geometry.closedSize)
            notch.scouted(NSPoint(x: place.midX, y: place.maxY - 2))
            check("la souris monte à l'encoche : la fenêtre revient", notch.isVisible && !notch.aside && model.hovering)
            model.hovering = false
        case 199, 200: break
        case 201:
            notch.stepAside(true)
            check("elle s'en va de nouveau", notch.aside)
            model.setOpen(true)
            check("encoche ouverte : elle revient", notch.isVisible && !notch.aside)
        case 202:
            notch.stepAside(true)
            check("ouverte, elle reste", !notch.aside)
            model.setOpen(false)
        case 203, 204: break
        case 205:
            notch.stepAside(true)
            check("refermée, elle repart", notch.aside, "(\(model.state))")
            model.fullScreen = false
            check("fin du plein écran : elle est là", notch.isVisible && !notch.aside)
            if let truly = truly { model.geometry = truly }
        case 206:
            ambient.pretend = SkyMoment(hour: 23.5, day: 361, moon: 0.62)
            ambient.open()
        case 207, 208, 209: if !ambient.skyShown, patience > 0 { patience -= 1; testStep -= 1 }
        case 210, 211: break
        case 212:
            check("paysage de nuit", ambient.backdrop?.ready != true || ambient.skyShown)
            photographAll("63-ciel-nuit")
            ambient.pretend = SkyMoment(hour: 16.7, day: 361, moon: 0.62)
        case 213, 214, 215, 216: break
        case 217:
            photographAll("64-ciel-couchant")
            model.rehearseBattery(from: 80, to: 80)
            ambient.stillThere(300)
            let held = ambient.holding
            ambient.stillThere(21 * 60)
            check("sur batterie, l'ambiance finit par laisser l'écran s'éteindre", held && !ambient.holding, "(\(held), \(ambient.holding))")
            model.rehearseBattery(from: 80, to: 80, plugged: true)
            check("rebranché, l'écran reste allumé", ambient.holding)
            ambient.close()
            savePalette()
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

/// Essai : quand le fil principal ne répond plus, dit où il attend.
/// Hors de la classe, pour tourner sur son propre fil.
private func watchMainThread() {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("lucarne-blocage.txt")
    Thread.detachNewThread {
        var reports = 0
        while reports < 3 {
            Thread.sleep(forTimeInterval: 0.25)
            let answered = DispatchSemaphore(value: 0)
            let asked = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { answered.signal() }
            if answered.wait(timeout: .now() + 1.5) == .success { continue }
            reports += 1
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            tool.arguments = [String(getpid()), "1", "-file", file.path]
            tool.standardOutput = FileHandle.nullDevice
            tool.standardError = FileHandle.nullDevice
            if (try? tool.run()) != nil { tool.waitUntilExit() }
            let lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").components(separatedBy: "\n")
            if let from = lines.firstIndex(where: { $0.contains("com.apple.main-thread") }) {
                for (offset, line) in lines[from...].prefix(45).enumerated() {
                    if offset > 0 && line.contains("Thread_") { break }
                    print("SONDE info pile \(line.prefix(150))")
                }
            }
            answered.wait()
            let waited = ProcessInfo.processInfo.systemUptime - asked
            print("SONDE info blocage : le fil principal n'a pas répondu pendant \(String(format: "%.1f", waited)) s")
        }
    }
}

private extension NSView {
    /// Toutes les vues de ce genre, pour les essais.
    func all<Kind: NSView>(_ kind: Kind.Type) -> [Kind] {
        ((self as? Kind).map { [$0] } ?? []) + subviews.flatMap { $0.all(kind) }
    }
}
