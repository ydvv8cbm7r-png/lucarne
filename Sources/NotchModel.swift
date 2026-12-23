import AppKit
import ApplicationServices
import Combine
import ServiceManagement

enum AgendaAccess { case unknown, granted, refused }

/// Tout ce que l'encoche affiche, et les réglages.
@MainActor
final class NotchModel: ObservableObject {
    private let defaults = UserDefaults.standard

    // MARK: Réglages (enregistrés dès qu'ils changent)

    @Published var showMusic = true {
        didSet { defaults.set(!showMusic, forKey: "noMusic"); loadCover(); update() }
    }
    @Published var musicWings = true { didSet { defaults.set(!musicWings, forKey: "noMusicWings"); update() } }
    @Published var showFiles = true { didSet { defaults.set(!showFiles, forKey: "noFiles") } }
    @Published var showAgenda = true { didSet { defaults.set(!showAgenda, forKey: "noAgenda") } }
    @Published var showMirror = true {
        didSet {
            defaults.set(!showMirror, forKey: "noMirror")
            if !showMirror { mirrorOn = false }
        }
    }
    @Published var showBattery = true { didSet { defaults.set(!showBattery, forKey: "noBattery") } }
    @Published var showLevels = true { didSet { defaults.set(!showLevels, forKey: "noLevels") } }
    @Published var openOnHover = true { didSet { defaults.set(!openOnHover, forKey: "openOnClick") } }
    @Published var showDock = true { didSet { defaults.set(!showDock, forKey: "noDock"); dockChanged() } }
    /// La pochette de l'album, et la couleur qu'on en tire.
    @Published var showCover = true { didSet { defaults.set(!showCover, forKey: "noCover"); loadCover() } }
    /// Chercher la pochette chez Apple quand Musique ne la donne pas.
    @Published var onlineCover = true {
        didSet { defaults.set(!onlineCover, forKey: "noOnlineCover") }
    }
    /// Barres au rythme du vrai son (sinon simple animation).
    @Published var followSound = true { didSet { defaults.set(!followSound, forKey: "noSound"); update() } }
    /// La pochette : sur une platine, en vinyle ou carrée.
    @Published var coverStyle = CoverStyle.turntable {
        didSet { defaults.set(coverStyle.rawValue, forKey: "coverStyle") }
    }
    /// Le dessin du spectre du son.
    @Published var spectrumStyle = SpectrumStyle.bars {
        didSet { defaults.set(spectrumStyle.rawValue, forKey: "spectrumStyle") }
    }
    /// En plein écran (vidéo, jeu), rien ne s'affiche à côté de l'encoche.
    @Published var quietInFullScreen = true {
        didSet { defaults.set(!quietInFullScreen, forKey: "noQuiet"); update(); stateChanged() }
    }
    @Published private(set) var openAtLogin = false

    // MARK: État affiché

    @Published var geometry = NotchGeometry.make(
        screen: CGRect(x: 0, y: 0, width: 1440, height: 900), safeTop: 0,
        leftArea: nil, rightArea: nil, menuBar: 24)
    @Published private(set) var state = NotchState.closed
    /// Vrai pendant qu'on quitte le panneau ouvert : la fermeture est plus nette.
    @Published private(set) var leaving = false
    /// La souris est sur l'encoche fermée, qui grossit un peu avant de s'ouvrir.
    @Published var hovering = false
    /// Une app occupe tout l'écran de l'encoche.
    @Published var fullScreen = false {
        didSet { guard fullScreen != oldValue else { return }; update(); stateChanged() }
    }
    @Published private(set) var activity: Activity? = nil
    /// La dernière activité montrée : elle reste dessinée pendant qu'elle rentre dans l'encoche.
    @Published private(set) var lastActivity: Activity? = nil
    /// Vrai tant que le disque tourne, élan de l'arrêt compris.
    @Published private(set) var discTurning = false
    /// L'angle du disque au fil du temps.
    private(set) var platter = Platter()
    @Published private(set) var track: NowPlaying? = nil
    @Published private(set) var cover: NSImage? = nil
    @Published private(set) var tint = Palette.neutral
    /// Musique a refusé à Lucarne la lecture de la pochette.
    @Published private(set) var musicRefused = false
    @Published private(set) var battery: BatteryState? = nil
    @Published private(set) var shelf: [URL] = []
    @Published private(set) var event: NextEvent? = nil
    @Published private(set) var agendaAccess = AgendaAccess.unknown
    /// Accès Accessibilité accordé (nécessaire pour les boutons de lecture).
    @Published private(set) var canPressKeys = false
    /// Un fichier est en train d'être glissé au-dessus de l'encoche.
    @Published var dropping = false
    @Published var mirrorOn = false {
        didSet { if mirrorOn { camera.start() } else { camera.stop() } }
    }

    let meter = LevelMeter()
    let camera = CameraMirror()
    let thumbnails = Thumbnails()

    /// Fournis par l'application.
    var lookForFullScreen: () -> Void = {}
    var stateChanged: () -> Void = {}
    var dockChanged: () -> Void = {}
    var openSettings: () -> Void = {}

    private(set) var isOpen = false
    private var level: LevelNotice?
    private var charge: BatteryState?
    private var levelTimer: Task<Void, Never>?
    private var chargeTimer: Task<Void, Never>?
    private let notices = Notices()
    private let volume = VolumeWatcher()
    private let power = BatteryWatcher()
    private let agenda = Agenda()
    private let artwork = ArtworkLoader()
    private var coverKey: String?
    private var coverTask: Task<Void, Never>?
    private var coastTimer: Task<Void, Never>?
    private var refreshed = Date.distantPast

    init() {
        showMusic = !defaults.bool(forKey: "noMusic")
        musicWings = !defaults.bool(forKey: "noMusicWings")
        showFiles = !defaults.bool(forKey: "noFiles")
        showAgenda = !defaults.bool(forKey: "noAgenda")
        showMirror = !defaults.bool(forKey: "noMirror")
        showBattery = !defaults.bool(forKey: "noBattery")
        showLevels = !defaults.bool(forKey: "noLevels")
        openOnHover = !defaults.bool(forKey: "openOnClick")
        showDock = !defaults.bool(forKey: "noDock")
        showCover = !defaults.bool(forKey: "noCover")
        onlineCover = !defaults.bool(forKey: "noOnlineCover")
        followSound = !defaults.bool(forKey: "noSound")
        quietInFullScreen = !defaults.bool(forKey: "noQuiet")
        coverStyle = defaults.string(forKey: "coverStyle").flatMap(CoverStyle.init) ?? .turntable
        spectrumStyle = defaults.string(forKey: "spectrumStyle").flatMap(SpectrumStyle.init) ?? .bars
        shelf = (defaults.stringArray(forKey: "shelf") ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Commence à suivre le Mac.
    func start() {
        notices.level = { [weak self] found in self?.showLevel(found) }
        notices.music = { [weak self] found, source in self?.musicChanged(found, source) }
        notices.start()
        volume.changed = { [weak self] value in
            self?.showLevel(LevelNotice(kind: .volume, value: value))
        }
        volume.start()
        meter.volume = { [weak self] in self?.volume.current ?? 1 }
        power.changed = { [weak self] found in self?.batteryChanged(found) }
        power.start()
        refresh()
        // Musique joue peut-être déjà : on n'attend pas le morceau suivant.
        Task { [weak self] in
            guard let found = await self?.artwork.currentTrack(), self?.track == nil else { return }
            self?.musicChanged(found, found.source)
        }
    }

    /// Relit ce qui a pu changer, pour la fenêtre des réglages.
    func refreshSettings() {
        openAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    /// Relit ce qui a pu changer pendant que l'encoche était fermée.
    func refresh() {
        refreshed = Date()
        canPressKeys = AXIsProcessTrusted()
        let present = shelf.filter { FileManager.default.fileExists(atPath: $0.path) }
        if present.count != shelf.count { shelf = present }
        refreshAgenda()
    }

    /// À appeler avant d'ouvrir : lire l'agenda pendant l'animation la faisait accrocher.
    func prepare() {
        if Date().timeIntervalSince(refreshed) > 2 { refresh() }
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        if open {
            hovering = false
            prepare()
        } else if mirrorOn {
            // La caméra s'arrête une fois le panneau rentré : l'éteindre tout de suite
            // changeait la carte en pleine fermeture.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Springs.tuck * 1_000_000_000))
                if let self, !self.isOpen { self.mirrorOn = false }
            }
        }
        update()
    }

    /// Vrai quand il faut se faire oublier : plein écran, et réglage activé.
    var hushed: Bool { fullScreen && quietInFullScreen }

    /// La forme dessinée, un peu plus grande sous la souris.
    var shapeSize: CGSize {
        let base = geometry.size(for: state)
        guard hovering, state != .open else { return base }
        return CGSize(width: base.width + NotchGeometry.peek.width,
                      height: base.height + NotchGeometry.peek.height)
    }

    private func update() {
        let playing = showMusic && track?.playing == true
        spin(playing)
        // Les barres ne tournent que si on peut les voir.
        let heard = playing && ((musicWings && !hushed) || isOpen)
        meter.run(heard ? (track?.source == "Spotify" ? "com.spotify.client" : "com.apple.Music") : nil,
                  listen: followSound)
        let next = NotchRules.activity(level: level, charge: charge, musicPlaying: playing && musicWings,
                                       hushed: hushed)
        if let next = next, next != lastActivity { lastActivity = next }
        if next != activity { activity = next }
        let wanted = NotchRules.state(open: isOpen, activity: next)
        if wanted != state {
            leaving = state == .open
            state = wanted
            stateChanged()
        }
    }

    private func spin(_ on: Bool) {
        guard on != platter.spinning else { return }
        platter.set(spinning: on, at: Date().timeIntervalSinceReferenceDate)
        coastTimer?.cancel()
        if on {
            discTurning = true
            return
        }
        // Le temps que le disque s'arrête de lui-même.
        coastTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.discTurning = false
        }
    }

    // MARK: Réglages affichés à côté de l'encoche

    func showLevel(_ found: LevelNotice) {
        guard showLevels else { return }
        lookForFullScreen()
        level = found
        levelTimer?.cancel()
        levelTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.level = nil
            self?.update()
        }
        update()
    }

    private func batteryChanged(_ found: BatteryState) {
        let plugged = NotchRules.plugChanged(from: battery, to: found)
        battery = found
        guard plugged, showBattery else { return }
        charge = found
        chargeTimer?.cancel()
        chargeTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.charge = nil
            self?.update()
        }
        update()
    }

    // MARK: Musique

    private func musicChanged(_ found: NowPlaying?, _ source: String) {
        track = NowPlaying.merge(current: track, new: found, source: source)
        loadCover()
        update()
    }

    /// Va chercher la pochette quand le morceau change. L'ancienne reste affichée
    /// en attendant la nouvelle, pour éviter un clignotement.
    private func loadCover() {
        guard showMusic, showCover, let track = track else {
            coverTask?.cancel()
            coverKey = nil
            setCover(nil)
            return
        }
        let key = ArtworkLoader.key(track)
        guard key != coverKey else { return }
        coverKey = key
        coverTask?.cancel()
        coverTask = Task { [weak self] in
            guard let self = self else { return }
            let found = await self.artwork.load(track, online: self.onlineCover)
            guard !Task.isCancelled, self.coverKey == key else { return }
            self.musicRefused = self.artwork.refused
            if found == nil { self.coverKey = nil }   // on réessaiera à la prochaine annonce
            self.setCover(found)
        }
    }

    private func setCover(_ found: ArtworkLoader.Found?) {
        cover = found?.image
        tint = found?.tint ?? Palette.neutral
    }

    /// Pour l'essai automatique : donne d'avance la pochette d'un morceau inventé.
    func rememberCover(_ found: ArtworkLoader.Found, for track: NowPlaying) {
        artwork.remember(found, for: track)
    }

    func press(_ key: MediaKey) {
        canPressKeys = AXIsProcessTrusted()
        if canPressKeys { key.press() }
    }

    /// Retire la ligne de Lucarne, et elle seule, de la liste Accessibilité.
    /// Après une mise à jour, l'ancienne reste cochée mais ne vaut plus.
    static func forgetAccessibility(then done: @escaping @MainActor @Sendable (Int32) -> Void) {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "local.lucarne.app"]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        reset.terminationHandler = { finished in
            let code = finished.terminationStatus
            Task { @MainActor in done(code) }
        }
        do { try reset.run() } catch { done(-1) }
    }

    /// Demande à macOS d'afficher sa fenêtre d'autorisation.
    func askForKeys() {
        guard !AXIsProcessTrusted() else { canPressKeys = true; return }
        Self.forgetAccessibility { [weak self] _ in
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            self?.canPressKeys = AXIsProcessTrusted()
        }
    }

    // MARK: Fichiers

    func add(_ urls: [URL]) {
        shelf = Shelf.adding(urls.map { URL(fileURLWithPath: $0.path) }, to: shelf)
        saveShelf()
    }

    func remove(_ url: URL) {
        shelf.removeAll { $0 == url }
        saveShelf()
    }

    func clearShelf() {
        shelf = []
        saveShelf()
    }

    private func saveShelf() {
        defaults.set(shelf.map { $0.path }, forKey: "shelf")
    }

    func airDrop() {
        guard !shelf.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: shelf) else { NSSound.beep(); return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: shelf)
    }

    // MARK: Agenda

    func refreshAgenda() {
        agendaAccess = agenda.authorized ? .granted : (agenda.refused ? .refused : .unknown)
        event = showAgenda ? agenda.next() : nil
    }

    func askAgenda() {
        NSApp.activate(ignoringOtherApps: true)
        agenda.request { [weak self] in
            self?.agenda.reload()
            self?.refreshAgenda()
        }
    }

    // MARK: Système

    func openPrivacySettings(_ pane: String) {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    func setOpenAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            _ = NSAlert(error: error).runModal()
        }
        openAtLogin = service.status == .enabled
    }
}
