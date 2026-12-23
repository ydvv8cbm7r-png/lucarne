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

    @Published var showMusic = true { didSet { defaults.set(!showMusic, forKey: "noMusic"); update() } }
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
    @Published private(set) var openAtLogin = false

    // MARK: État affiché

    @Published var geometry = NotchGeometry.make(
        screen: CGRect(x: 0, y: 0, width: 1440, height: 900), safeTop: 0,
        leftArea: nil, rightArea: nil, menuBar: 24)
    @Published private(set) var state = NotchState.closed
    @Published private(set) var activity: Activity? = nil
    @Published private(set) var track: NowPlaying? = nil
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

    let camera = CameraMirror()
    let thumbnails = Thumbnails()

    /// Fournis par l'application.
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
        power.changed = { [weak self] found in self?.batteryChanged(found) }
        power.start()
        refresh()
    }

    /// Relit ce qui a pu changer, pour la fenêtre des réglages.
    func refreshSettings() {
        openAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    /// Relit ce qui a pu changer pendant que l'encoche était fermée.
    func refresh() {
        canPressKeys = AXIsProcessTrusted()
        let present = shelf.filter { FileManager.default.fileExists(atPath: $0.path) }
        if present.count != shelf.count { shelf = present }
        refreshAgenda()
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        if open { refresh() } else { mirrorOn = false }
        update()
    }

    private func update() {
        let playing = showMusic && musicWings && track?.playing == true
        let next = NotchRules.activity(level: level, charge: charge, musicPlaying: playing)
        if next != activity { activity = next }
        let wanted = NotchRules.state(open: isOpen, activity: next)
        if wanted != state {
            state = wanted
            stateChanged()
        }
    }

    // MARK: Réglages affichés à côté de l'encoche

    func showLevel(_ found: LevelNotice) {
        guard showLevels else { return }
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
        update()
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
