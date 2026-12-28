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
    @Published var showLevels = true { didSet { defaults.set(!showLevels, forKey: "noLevels"); update() } }
    /// Le titre descend un instant sous l'encoche quand le morceau change.
    @Published var announceTracks = true {
        didSet {
            defaults.set(!announceTracks, forKey: "noAnnounce")
            if !announceTracks { announcement = nil; update() }
        }
    }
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
        didSet { defaults.set(!quietInFullScreen, forKey: "noQuiet"); update(); stateChanged(); planChanged() }
    }
    /// Une lumière aux couleurs de la pochette bat autour de l'encoche avec les graves.
    @Published var halo = true { didSet { defaults.set(!halo, forKey: "noHalo") } }
    @Published var showTimer = true {
        didSet {
            defaults.set(!showTimer, forKey: "noTimer")
            if !showTimer { timerOpen = false; stopTimer() }
        }
    }
    /// L'encoche prévient cinq minutes avant un rendez-vous.
    @Published var remind = true { didSet { defaults.set(!remind, forKey: "noRemind") } }
    /// Balayer l'encoche à deux doigts : morceau suivant ou précédent, ouvrir, fermer.
    @Published var swipes = true { didSet { defaults.set(!swipes, forKey: "noSwipes") } }
    /// Toute la vitesse de l'écran (120 images par seconde sur ProMotion), sinon 60.
    @Published var fullRate = true {
        didSet {
            defaults.set(!fullRate, forKey: "noFullRate")
            FrameClock.fullRate = fullRate
            meter.retime()
        }
    }
    @Published var saving = PowerSaving.auto {
        didSet { defaults.set(saving.rawValue, forKey: "powerSaving"); replan() }
    }
    /// Ce que la batterie permet en ce moment.
    @Published private(set) var plan = PowerPlan.full
    var planChanged: () -> Void = {}
    /// L'écran est éteint ou verrouillé : rien ne se voit, rien ne tourne.
    private(set) var asleep = false
    private var screenOff = false { didSet { sleepChanged() } }
    private var locked = false { didSet { sleepChanged() } }

    /// L'écran d'ambiance : son dessin, l'écran gardé allumé, et l'ouverture automatique (en minutes ; 0 : jamais).
    @Published var ambientStyle = AmbientStyle.stretched {
        didSet { defaults.set(ambientStyle.rawValue, forKey: "ambientStyle") }
    }
    @Published var ambientMotion = AmbientMotion.alive {
        didSet { defaults.set(ambientMotion.rawValue, forKey: "ambientMotion") }
    }
    /// Une vidéo est rangée pour l'album en cours ; le compteur change à chaque ajout ou retrait.
    @Published private(set) var filmChanges = 0
    var film: URL? { track.flatMap { AlbumFilm.find($0) } }

    func keepFilm(_ url: URL, for track: NowPlaying) throws {
        try AlbumFilm.keep(url, for: track)
        filmChanges += 1
    }

    func removeFilm(for track: NowPlaying) {
        AlbumFilm.remove(for: track)
        filmChanges += 1
    }

    var chooseFilm: () -> Void = {}
    /// Panneau ouvert : la pochette remplit toute la carte de la musique.
    @Published var coverFull = true { didSet { defaults.set(!coverFull, forKey: "noCoverFull") } }
    /// L'heure prend la couleur de la pochette ; sinon, blanche.
    @Published var ambientInk = true { didSet { defaults.set(!ambientInk, forKey: "noAmbientInk") } }
    @Published var ambientAwake = true { didSet { defaults.set(!ambientAwake, forKey: "noAmbientAwake") } }
    @Published var ambientIdle = 0 { didSet { defaults.set(ambientIdle, forKey: "ambientIdle") } }
    /// Il est affiché : la musique est déjà en grand, l'encoche ne garde que les alertes.
    var ambient = false {
        didSet {
            guard ambient != oldValue else { return }
            announcement = nil
            update()
            if ambient { followPlayback(after: 0.1) }
        }
    }
    /// Pause café : le Mac reste éveillé. Pas gardé d'un lancement à l'autre, pour ne pas vider la batterie.
    @Published var awake = false {
        didSet {
            guard awake != oldValue else { return }
            if let running = vigil { ProcessInfo.processInfo.endActivity(running) }
            vigil = awake ? ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Pause café") : nil
        }
    }
    private var vigil: NSObjectProtocol?
    @Published private(set) var openAtLogin = false

    /// Les réglages tout prêts changent tout cela d'un coup.
    var choice: Choice {
        get {
            Choice(music: showMusic, wings: showMusic && musicWings, halo: showMusic && musicWings && halo,
                   titles: showMusic && musicWings && announceTracks,
                   files: showFiles, agenda: showAgenda, mirror: showMirror, timer: showTimer)
        }
        set {
            showMusic = newValue.music
            // Sans musique, on garde ses préférences pour le jour où elle revient.
            if newValue.music {
                musicWings = newValue.wings
                if newValue.wings { halo = newValue.halo; announceTracks = newValue.titles }
            }
            showFiles = newValue.files
            showAgenda = newValue.agenda
            showMirror = newValue.mirror
            showTimer = newValue.timer
            refreshAgenda()
        }
    }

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
    /// La dernière alerte : son contour garde sa couleur pendant qu'il s'efface.
    @Published private(set) var lastAlert: Activity? = nil
    @Published private(set) var countdown: Countdown? = nil
    /// La carte du minuteur est ouverte, à la place des fichiers.
    @Published var timerOpen = false { didSet { if timerOpen { if mirrorOn { mirrorOn = false }; if clipsOpen { clipsOpen = false } } } }
    /// La carte des copies récentes est ouverte, à la place des fichiers.
    @Published var clipsOpen = false { didSet { if clipsOpen { if mirrorOn { mirrorOn = false }; if timerOpen { timerOpen = false } } } }
    @Published private(set) var clips: [ClipItem] = []
    /// L'élément qu'on vient de recopier : une coche le confirme.
    @Published private(set) var clipped: UUID? = nil
    /// Garder les dernières copies. Éteint au départ : c'est à chacun de le vouloir.
    @Published var showClips = false {
        didSet {
            defaults.set(showClips, forKey: "clips")
            if showClips { clipboard.start() } else { clipsOpen = false; clipboard.stop() }
        }
    }
    /// L'encoche dit quand le son change de sortie.
    @Published var showSound = true { didSet { defaults.set(!showSound, forKey: "noSoundOutput") } }
    /// Un paysage à l'heure qu'il est, quand rien ne joue sur l'écran d'ambiance.
    @Published var ambientSky = true { didSet { defaults.set(!ambientSky, forKey: "noAmbientSky") } }
    /// La lecture aléatoire ; nil tant que le lecteur ne l'a pas dit.
    @Published private(set) var shuffled: Bool? = nil
    /// Le volume montré par la carte de la musique.
    @Published private(set) var loudness = 1.0
    /// La bande descendue sous l'encoche fermée.
    @Published private(set) var banner: Banner? = nil
    /// Où en est le morceau, pour la barre d'avancement.
    @Published private(set) var playback: Playback? = nil
    /// La barre d'avancement est tenue : l'encoche reste ouverte.
    var seeking = false
    /// macOS refuse à Lucarne de commander le lecteur.
    @Published private(set) var automationRefused = false
    /// Rebord tourne : ses réglages arrivent dans l'encoche.
    @Published private(set) var rebordRunning = false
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
    @Published private(set) var events: [NextEvent] = []
    @Published private(set) var agendaAccess = AgendaAccess.unknown
    /// Accès Accessibilité accordé : un second moyen d'appuyer sur lecture et piste.
    @Published private(set) var canPressKeys = false
    /// Un fichier est en train d'être glissé au-dessus de l'encoche.
    @Published var dropping = false
    @Published var mirrorOn = false {
        didSet {
            if mirrorOn { camera.start() } else { camera.stop() }
            if mirrorOn { if timerOpen { timerOpen = false }; if clipsOpen { clipsOpen = false } }
        }
    }

    let meter = LevelMeter()
    let camera = CameraMirror()
    let thumbnails = Thumbnails()
    let clipboard = ClipboardWatcher()

    /// Fournis par l'application.
    var lookForFullScreen: () -> Void = {}
    var stateChanged: () -> Void = {}
    var dockChanged: () -> Void = {}
    @Published var updateReady = false     // une nouvelle version attend : point bleu sur la roue dentée
    var openSettings: () -> Void = {}
    var openAmbient: () -> Void = {}
    /// Pour les essais : note ce qu'une autre app vient d'envoyer.
    var journal: (String) -> Void = { _ in }

    private(set) var isOpen = false
    private(set) var level: LevelNotice?
    private var video: VideoNotice?
    private var announcement: NowPlaying?
    private var announced: String?
    private var waiting: NowPlaying?      // le titre attend sa pochette
    private var late: Task<Void, Never>?
    private var announceTimer: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var looked = Date.distantPast
    private var advertised: Bool?
    private var charge: BatteryState?
    private var sound: SoundOutput?
    private var told = (name: "", at: -100.0)
    private var soundTimer: Task<Void, Never>?
    private var clippedTimer: Task<Void, Never>?
    private var rung: Double?
    private var coming: NextEvent?
    private var warned = Set<String>()
    private var timerTask: Task<Void, Never>?
    private var ringTask: Task<Void, Never>?
    private var comingTask: Task<Void, Never>?
    private var agendaTask: Task<Void, Never>?
    private var levelTimer: Task<Void, Never>?
    private var chargeTimer: Task<Void, Never>?
    private let notices = Notices()
    private let volume = VolumeWatcher()
    private let power = BatteryWatcher()
    private let agenda = Agenda()
    /// Essai : les Mac de GitHub n'ont pas d'agenda, on leur en prête un.
    private var rehearsedEvents: [NextEvent]? = nil
    private let artwork = ArtworkLoader()
    private var coverKey: String?
    /// La pochette en grand, pour l'écran d'ambiance ; le numéro change avec elle.
    private(set) var coverLarge: CGImage?
    private(set) var coverMark = 0
    /// Ne change pas quand la même pochette arrive en plus grand.
    private(set) var coverFamily = 0
    private(set) var discs: [DiscArt.Kind: CGImage] = [:]
    private(set) var coverSheet: CGImage?
    /// Une grande pochette est arrivée : l'écran d'ambiance la prépare d'avance.
    var coverReady: () -> Void = {}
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
        announceTracks = !defaults.bool(forKey: "noAnnounce")
        openOnHover = !defaults.bool(forKey: "openOnClick")
        showDock = !defaults.bool(forKey: "noDock")
        showCover = !defaults.bool(forKey: "noCover")
        onlineCover = !defaults.bool(forKey: "noOnlineCover")
        followSound = !defaults.bool(forKey: "noSound")
        quietInFullScreen = !defaults.bool(forKey: "noQuiet")
        halo = !defaults.bool(forKey: "noHalo")
        showTimer = !defaults.bool(forKey: "noTimer")
        remind = !defaults.bool(forKey: "noRemind")
        swipes = !defaults.bool(forKey: "noSwipes")
        fullRate = !defaults.bool(forKey: "noFullRate")
        FrameClock.fullRate = fullRate
        saving = PowerSaving(rawValue: defaults.integer(forKey: "powerSaving")) ?? .auto
        ambientStyle = defaults.string(forKey: "ambientStyle").flatMap(AmbientStyle.init) ?? .stretched
        ambientMotion = (defaults.object(forKey: "ambientMotion") as? Int).flatMap(AmbientMotion.init) ?? .alive
        coverFull = !defaults.bool(forKey: "noCoverFull")
        ambientInk = !defaults.bool(forKey: "noAmbientInk")
        ambientSky = !defaults.bool(forKey: "noAmbientSky")
        showSound = !defaults.bool(forKey: "noSoundOutput")
        showClips = defaults.bool(forKey: "clips")
        ambientAwake = !defaults.bool(forKey: "noAmbientAwake")
        ambientIdle = defaults.integer(forKey: "ambientIdle")
        coverStyle = defaults.string(forKey: "coverStyle").flatMap(CoverStyle.init) ?? .turntable
        spectrumStyle = defaults.string(forKey: "spectrumStyle").flatMap(SpectrumStyle.init) ?? .bars
        shelf = (defaults.stringArray(forKey: "shelf") ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Commence à suivre le Mac.
    func start() {
        notices.level = { [weak self] found in
            self?.journal("réglage \(found.kind.rawValue) \(Int((found.value * 100).rounded()))")
            self?.showLevel(found)
        }
        notices.video = { [weak self] found in
            self?.journal("vidéo \(found.jumps)")
            self?.showVideo(found)
        }
        notices.music = { [weak self] found, source in self?.musicChanged(found, source) }
        notices.start()
        clipboard.changed = { [weak self] in self?.clips = self?.clipboard.items ?? [] }
        clipboard.resting = { [weak self] in self?.asleep == true }
        clipboard.pause = { [weak self] in [0.8, 1.5, 3][self?.plan.rawValue ?? 0] }
        if showClips { clipboard.start() }
        volume.moved = { [weak self] found in self?.soundMoved(found) }
        volume.changed = { [weak self] value in
            self?.loudness = value
            self?.showLevel(LevelNotice(kind: .volume, value: value))
        }
        volume.start()
        loudness = volume.current
        if let now = volume.output { watchCharge(of: now) }      // déjà connecté au lancement
        meter.volume = { [weak self] in self?.volume.current ?? 1 }
        power.changed = { [weak self] found in self?.batteryChanged(found) }
        power.start()
        watchPower()
        refresh()
        // Un lecteur qu'on quitte ne prévient pas toujours : son morceau s'efface avec lui.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let gone = app?.bundleIdentifier
            MainActor.assumeIsolated { self?.playerQuit(gone) }
        }
        restoreTimer()
        watchAgenda()
        update()  // dit à Rebord que l'encoche est prête
        // Musique joue peut-être déjà : on n'attend pas le morceau suivant.
        Task { [weak self] in
            guard let found = await self?.artwork.currentTrack(), self?.track == nil else { return }
            self?.musicChanged(found, found.source)
        }
    }

    // MARK: Batterie

    private func watchPower() {
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.replan() }
        }
        let desk = NSWorkspace.shared.notificationCenter
        desk.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.screenOff = true }
        }
        desk.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.screenOff = false }
        }
        let session = DistributedNotificationCenter.default()
        session.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.locked = true }
        }
        session.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.locked = false }
        }
        replan()
    }

    private func sleepChanged() {
        guard asleep != (screenOff || locked) else { return }
        asleep.toggle()
        journal("écran \(asleep ? "éteint" : "allumé")")
        update()
        planChanged()
    }

    var discTurningSoon: Bool { platter.spinning }

    /// Essai : comme si l'écran s'éteignait.
    func rehearseSleep(_ off: Bool) { screenOff = off }

    /// Adapte la vitesse à la batterie.
    func replan() {
        let next = PowerPlan.current(saving, battery: battery, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        if next != plan { plan = next }
        pacing()
        planChanged()
    }

    /// Panneau ouvert, on le regarde : les barres gardent leur vitesse, sauf batterie faible.
    private func pacing() {
        meter.clock.cap = isOpen && plan < .minimal ? nil : plan.barRate
        meter.soundStep = isOpen ? 1 : plan.soundStep
        if meter.calm != (plan > .full) { meter.calm = plan > .full }
    }

    /// Relit ce qui a pu changer, pour la fenêtre des réglages.
    func refreshSettings() {
        openAtLogin = SMAppService.mainApp.status == .enabled
        rebordRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "local.rebord.app").isEmpty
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
            announcement = nil
            prepare()
            refreshCharge()
            // Déjà connue : on la relit une fois l'ouverture terminée, pour qu'elle reste fluide.
            followPlayback(after: playback == nil ? 0.15 : 0.5)
        } else {
            if !ambient { playbackTask?.cancel() }
            seeking = false
            clippedTimer?.cancel()
            clipped = nil
            if mirrorOn {
                // La caméra s'arrête une fois le panneau rentré : l'éteindre tout de suite
                // changeait la carte en pleine fermeture.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: Springs.tuck)
                    if let self, !self.isOpen { self.mirrorOn = false }
                }
            }
        }
        update()
    }

    /// Vrai quand il faut se faire oublier : plein écran, et réglage activé.
    /// L'écran d'ambiance cache ce plein écran : l'encoche peut parler.
    var hushed: Bool { fullScreen && quietInFullScreen && !ambient }

    /// La forme dessinée, un peu plus grande sous la souris.
    var shapeSize: CGSize {
        let base = geometry.size(for: state, banner: banner != nil)
        guard hovering, state != .open else { return base }
        return CGSize(width: base.width + NotchGeometry.peek.width,
                      height: base.height + NotchGeometry.peek.height)
    }

    private func update() {
        let playing = showMusic && track?.playing == true && !asleep
        pacing()
        spin(playing)
        // Les barres ne tournent que si on peut les voir.
        let heard = playing && ((musicWings && !hushed) || isOpen || ambient)
        meter.run(heard ? (track?.source == "Spotify" ? "com.spotify.client" : "com.apple.Music") : nil,
                  listen: followSound)
        let next = NotchRules.activity(level: level, video: video, charge: charge, sound: sound,
                                       musicPlaying: playing && musicWings && !ambient, rung: rung, event: coming,
                                       timing: countdown != nil, hushed: hushed)
        if let next = next, next != lastActivity { lastActivity = next }
        if let next = next, next.isAlert, next != lastAlert { lastAlert = next }
        if next != activity { activity = next }
        let below = isOpen ? nil : NotchRules.banner(for: next, song: announcement)
        let wanted = NotchRules.state(open: isOpen, activity: next)
        if wanted != state {
            leaving = state == .open
            state = wanted
            banner = below
            stateChanged()
        } else if below != banner {
            let resized = (below == nil) != (banner == nil)
            banner = below
            if resized { stateChanged() }
        }
        advertise()
    }

    /// Dit à Rebord si l'encoche montrera ses réglages : sinon il garde sa bulle.
    private func advertise() {
        let ready = showLevels && !hushed && !isOpen
        guard ready != advertised else { return }
        advertised = ready
        defaults.set(ready, forKey: "showsRebord")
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

    /// Un glissement sur le trackpad envoie plus de cent valeurs par seconde, parfois en double
    /// (Rebord et macOS) : on en montre trente, et toujours la dernière.
    func showLevel(_ found: LevelNotice) {
        let now = ProcessInfo.processInfo.systemUptime
        slidAt = now
        guard showLevels else { return }
        if rough { place(found); return }
        if queued != nil { queued = found; return }
        let wait = placedAt + 1.0 / 30 - now
        guard wait > 0 else { place(found); return }
        queued = found
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self = self, let last = self.queued else { return }
            self.queued = nil
            self.place(last)
        }
    }

    var ambientLevel: (LevelNotice) -> Void = { _ in }
    private var queued: LevelNotice?
    private var placedAt = 0.0
    private var slidAt = -10.0
    private(set) var placed = 0      // pour l'essai
    var rough = false                // pour l'essai : sans tri, comme avant
    /// Un réglage est en train de changer : le doigt est sur le bord du trackpad, pas sur la souris.
    var sliding: Bool { ProcessInfo.processInfo.systemUptime - slidAt < 0.6 }

    private func place(_ found: LevelNotice) {
        placedAt = ProcessInfo.processInfo.systemUptime
        // Sur l'écran d'ambiance, l'encoche ne bouge pas : une jauge légère s'en charge.
        if ambient, !rough { placed += 1; ambientLevel(found); return }
        // Le même pourcentage : rien à redessiner, il reste seulement affiché.
        if let level = level, level.kind == found.kind, abs(level.value - found.value) < 0.002 { fadeNotice(); return }
        placed += 1
        lookAround()
        level = found
        video = nil
        fadeNotice()
        update()
    }

    func showVideo(_ found: VideoNotice) {
        slidAt = ProcessInfo.processInfo.systemUptime
        guard showLevels else { return }
        queued = nil
        lookAround()
        video = found
        level = nil
        fadeNotice()
        update()
    }

    private func fadeNotice() {
        levelTimer?.cancel()
        levelTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.level = nil
            self?.video = nil
            self?.update()
        }
    }

    /// Chercher le plein écran parcourt les fenêtres : pas à chaque annonce d'un glissement.
    private func lookAround() {
        // L'écran d'ambiance recouvre tout : inutile de chercher derrière.
        guard !ambient, Date().timeIntervalSince(looked) > 0.4 else { return }
        looked = Date()
        lookForFullScreen()
    }

    /// Essai seulement : les Mac d'essai n'ont pas de batterie, on fait semblant qu'elle change.
    func rehearseBattery(from old: Int, to new: Int, plugged: Bool = false, wasPlugged: Bool = false) {
        battery = BatteryState(percent: old, charging: wasPlugged, plugged: wasPlugged)
        batteryChanged(BatteryState(percent: new, charging: plugged, plugged: plugged))
    }

    private func batteryChanged(_ found: BatteryState) {
        let plugged = NotchRules.plugChanged(from: battery, to: found)
        let low = NotchRules.lowCrossed(from: battery, to: found)
        battery = found
        replan()
        if low { awake = false }     // la pause café ne vide pas la batterie
        guard plugged || low, showBattery else { return }
        charge = found
        chargeTimer?.cancel()
        chargeTimer = Task { [weak self] in
            // Une alerte reste un peu plus longtemps qu'un branchement.
            try? await Task.sleep(nanoseconds: plugged ? 3_500_000_000 : 4_500_000_000)
            guard !Task.isCancelled else { return }
            self?.charge = nil
            self?.update()
        }
        update()
    }

    /// Le casque vient de se connecter, ou le son revient au Mac.
    func soundMoved(_ found: SoundOutput) {
        journal("sortie \(found.name)")
        loudness = volume.current
        watchCharge(of: found)
        guard showSound else { return }
        // Un casque qui rouvre son micro change parfois de sortie deux fois de suite : une annonce suffit.
        let now = ProcessInfo.processInfo.systemUptime
        if told.name == found.name, now - told.at < 20 { return }
        told = (found.name, now)
        lookAround()
        sound = found
        // Un appareil Bluetooth met un instant à donner sa batterie.
        holdSound(found.link == .bluetooth ? 4.4 : 3.2)
        update()
    }

    private func holdSound(_ seconds: Double) {
        soundTimer?.cancel()
        soundTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.sound = nil
            self?.update()
        }
    }

    /// Le casque en cours, avec sa batterie : pour l'encoche ouverte.
    @Published private(set) var earphones: SoundOutput? = nil
    private var chargeTask: Task<Void, Never>?
    private var chargeRead = -1000.0

    /// macOS apprend la batterie d'un casque un instant après la connexion : on la lui demande plusieurs fois.
    private func watchCharge(of found: SoundOutput) {
        chargeTask?.cancel()
        guard found.link == .bluetooth else { earphones = nil; return }
        earphones = found
        chargeTask = Task { [weak self] in
            for (pause, deep) in [(0.25, false), (0.75, false), (0.6, true), (1.4, false), (2.5, true), (9, true)] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled else { return }
                var charge = AccessoryReader.quick(found.name)
                if charge?.level == nil, deep { charge = await AccessoryReader.thorough(found.name) }
                guard !Task.isCancelled, let self = self else { return }
                if let charge = charge, charge.level != nil { self.charged(found, charge); return }
            }
        }
    }

    func charged(_ found: SoundOutput, _ charge: AccessoryCharge) {
        var whole = found
        whole.charge = charge
        chargeRead = ProcessInfo.processInfo.systemUptime
        if earphones != whole { earphones = whole }
        // L'annonce est encore là : elle se complète, et reste le temps d'être lue.
        guard let now = sound, now.name == found.name, now.charge != charge else { return }
        sound = whole
        holdSound(3.8)
        update()
    }

    /// En ouvrant l'encoche : un chiffre d'il y a plus d'une minute est relu.
    private func refreshCharge() {
        // Un casque qui n'a jamais donné sa batterie ne la donnera pas maintenant : inutile de la redemander.
        guard let found = earphones, found.charge != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime, age = now - chargeRead
        guard age > 60 else { return }
        chargeRead = now
        chargeTask?.cancel()
        chargeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))      // l'ouverture d'abord
            guard !Task.isCancelled else { return }
            var charge = AccessoryReader.quick(found.name)
            if charge?.level == nil { charge = await AccessoryReader.thorough(found.name) }
            guard !Task.isCancelled, let self = self, let fresh = charge, fresh.level != nil else { return }
            self.charged(found, fresh)
        }
    }

    // MARK: Copies récentes

    func copyAgain(_ item: ClipItem) {
        clipboard.copy(item)
        clipped = item.id
        clippedTimer?.cancel()
        clippedTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { self?.clipped = nil }
        }
    }

    // MARK: Minuteur

    /// La musique joue à côté du minuteur : sa pochette garde sa place à gauche.
    var musicBeside: Bool { showMusic && musicWings && track?.playing == true }

    func startTimer(_ seconds: Double) {
        rung = nil
        setCountdown(Countdown(seconds: seconds, at: Self.time))
    }

    func toggleTimer() {
        guard var now = countdown else { return }
        now.toggle(at: Self.time)
        setCountdown(now)
    }

    func extendTimer() {
        guard var now = countdown else { return }
        now.add(60, at: Self.time)
        setCountdown(now)
    }

    func stopTimer() { setCountdown(nil) }

    private func setCountdown(_ next: Countdown?) {
        countdown = next
        // Gardé sur le Mac : une mise à jour de l'app ne fait pas perdre le minuteur.
        defaults.set(next?.total, forKey: "timerTotal")
        defaults.set(next?.end, forKey: "timerEnd")
        defaults.set(next?.rest, forKey: "timerRest")
        timerTask?.cancel()
        if next?.running == true {
            timerTask = Task { [weak self] in
                // Une seconde au plus à la fois : après une veille du Mac, l'heure a sauté.
                while !Task.isCancelled {
                    guard let self = self, let now = self.countdown else { return }
                    if now.done(at: Self.time) { self.ring(now.total); return }
                    let pause = min(1, max(0.02, now.left(at: Self.time)))
                    try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                }
            }
        }
        update()
    }

    private func restoreTimer() {
        guard showTimer, let total = defaults.object(forKey: "timerTotal") as? Double else { return }
        let found = Countdown(total: total, end: defaults.object(forKey: "timerEnd") as? Double,
                              rest: defaults.double(forKey: "timerRest"), at: Self.time)
        setCountdown(found)
    }

    /// Fini : l'encoche s'allume, et le Mac sonne deux fois.
    private func ring(_ total: Double) {
        rung = total
        setCountdown(nil)
        ringTask?.cancel()
        ringTask = Task { [weak self] in
            NSSound(named: "Glass")?.play()
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            NSSound(named: "Glass")?.play()
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.rung = nil
            self?.update()
        }
    }

    // MARK: Musique

    private func musicChanged(_ found: NowPlaying?, _ source: String) {
        let before = track
        track = NowPlaying.merge(current: track, new: found, source: source)
        let key = track.map(ArtworkLoader.key)
        if key != before.map(ArtworkLoader.key) {
            playback = nil
            if track?.source != before?.source { shuffled = nil }
            followPlayback(after: 0.35)
        } else if let now = track, now.playing != before?.playing {
            playback = playback?.moved(to: Self.time, playing: now.playing)
            followPlayback(after: 0.35)
        }
        // L'album ou l'invité arrivent parfois quelques secondes après le titre : c'est le même morceau.
        let song = track.map { "\($0.source)|\($0.mainArtist)|\($0.title)" }
        if let now = track, now.playing, song != announced {
            announced = song
            // Le titre et la pochette arrivent ensemble : on l'attend un peu, sans exagérer.
            late?.cancel()
            waiting = nil
            if !showCover || artwork.known(now) != nil { announce(now) } else {
                waiting = now
                late = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if !Task.isCancelled { self?.announceWaiting() }
                }
            }
        }
        loadCover()
        // Au repos, personne ne guettait le plein écran : la musique ne doit pas y apparaître, même un instant.
        if track?.playing == true, before?.playing != true { lookAround() }
        update()
    }

    private func playerQuit(_ bundle: String?) {
        guard let bundle = bundle, let player = Player(rawValue: bundle), let track = track,
              Player(source: track.source) == player else { return }
        musicChanged(nil, track.source)
    }

    private func announceWaiting() {
        guard let song = waiting else { return }
        waiting = nil
        late?.cancel()
        guard song == track || song.title == track?.title, track?.playing == true else { return }
        announce(song)
        update()
    }

    /// Le nouveau titre descend un instant sous l'encoche.
    private func announce(_ song: NowPlaying) {
        lookAround()
        guard announceTracks, showMusic, musicWings, !isOpen, !ambient, !hushed else { return }
        announcement = song
        announceTimer?.cancel()
        announceTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            self?.announcement = nil
            self?.update()
        }
    }

    // MARK: Avancement et commandes

    private static var time: Double { Date().timeIntervalSinceReferenceDate }

    /// Tant que le panneau est ouvert : la position au début, puis toutes les trois secondes.
    private func followPlayback(after delay: Double) {
        playbackTask?.cancel()
        guard isOpen || ambient, showMusic, let player = Player(source: track?.source ?? "") else { return }
        playbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            while !Task.isCancelled && player.running {
                let status = await Task.detached(operation: { player.permission(ask: true) }).value
                guard let self = self, !Task.isCancelled else { return }
                self.automationRefused = status == Player.refused
                guard status == noErr else { return }
                if !self.seeking, let found = player.readPosition(length: self.track?.length) {
                    self.playback = Playback(position: found.position, duration: found.duration,
                                             read: Self.time, playing: self.track?.playing == true)
                    if self.shuffled != found.shuffled { self.shuffled = found.shuffled }
                }
                // Écran éteint : on attend sans rien demander au lecteur.
                repeat {
                    let pause = self.isOpen ? 3 : self.plan.positionPause
                    try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                } while self.asleep && !Task.isCancelled
            }
        }
    }

    /// Saute à cet endroit du morceau.
    func seek(to seconds: Double) {
        guard let current = playback, let player = Player(source: track?.source ?? "") else { return }
        playback = Playback(position: min(current.duration, max(0, seconds)), duration: current.duration,
                            read: Self.time, playing: current.playing)
        tell(player, player.seekOrder(seconds), or: {})
    }

    func toggleShuffle() {
        guard let now = shuffled, let player = Player(source: track?.source ?? "") else { return }
        shuffled = !now
        tell(player, player.shuffleOrder(!now), or: {})
    }

    /// Le volume, depuis la carte de la musique.
    func setLoudness(_ value: Double) {
        loudness = min(1, max(0, value))
        volume.set(loudness)
    }

    /// Les boutons sont possibles : par le lecteur lui-même, ou par les touches du clavier.
    var controlsAllowed: Bool { canPressKeys || !automationRefused }

    func press(_ key: MediaKey) {
        canPressKeys = AXIsProcessTrusted()
        // Au lecteur montré dans l'encoche d'abord : la touche du clavier pourrait agir
        // sur une vidéo du navigateur à sa place.
        guard let player = Player(source: track?.source ?? ""), player.running else {
            if canPressKeys { key.press() } else if key == .playPause { openMusic() }
            return
        }
        tell(player, player.order(key), or: { key.press() })
    }

    /// Envoie un ordre au lecteur ; `fallback` si macOS le refuse et que les touches sont permises.
    private func tell(_ player: Player, _ order: String, or fallback: @escaping @MainActor () -> Void) {
        Task { [weak self] in
            let status = await Task.detached(operation: { player.permission(ask: true) }).value
            guard let self = self else { return }
            self.automationRefused = status == Player.refused
            if status == noErr {
                player.send(order)
                self.followPlayback(after: 0.4)
            } else if self.canPressKeys {
                fallback()
            }
        }
    }

    func openMusic() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Player.music.rawValue)
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Pour l'essai automatique : une position inventée, sans lecteur.
    func showPlayback(_ found: Playback, shuffled: Bool? = nil) { playback = found; self.shuffled = shuffled }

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
        // Le même album : la pochette est là avant même l'animation.
        if let same = artwork.known(track) { setCover(same) }
        coverTask = Task { [weak self] in
            guard let self = self else { return }
            var found = await self.artwork.load(track, online: self.onlineCover)
            guard !Task.isCancelled, self.coverKey == key else { return }
            self.musicRefused = self.artwork.refused
            self.setCover(found)
            // Réseau absent, ou lecteur pas encore prêt : on insiste, de moins en moins souvent.
            for pause in [2, 5, 12, 30, 90] where found == nil {
                try? await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000_000)
                guard !Task.isCancelled, self.coverKey == key else { return }
                found = await self.artwork.load(track, online: self.onlineCover)
                guard !Task.isCancelled, self.coverKey == key else { return }
                if found != nil { self.setCover(found) }
            }
            guard let small = found else { self.coverKey = nil; return }   // on réessaiera à la prochaine annonce
            guard self.onlineCover, small.side < ArtworkLoader.sharp,
                  let bigger = await self.artwork.enlarge(small, for: track),
                  !Task.isCancelled, self.coverKey == key else { return }
            // La même en plus grand : l'écran d'ambiance en profite, l'encoche ne bouge pas.
            self.setCover(bigger, quietly: small.side >= 300, same: true)
        }
    }

    /// `same` : la même pochette, dans une autre taille.
    private func setCover(_ found: ArtworkLoader.Found?, quietly: Bool = false, same: Bool = false) {
        if found?.large !== coverLarge {
            coverMark += 1
            if !same { coverFamily += 1 }
            coverLarge = found?.large
            defer { coverReady() }
        }
        guard !quietly, found?.image !== cover || found == nil else { return }
        discs = found?.discs ?? [:]     // avant `cover`, qui redessine
        coverSheet = found?.sheet
        if coverFull, let sheet = coverSheet { StretchView.prepare(sheet) }
        cover = found?.image
        tint = found?.tint ?? Palette.neutral
        if found != nil { announceWaiting() }
    }

    /// Pour l'essai automatique : la même pochette arrive en plus grand.
    func enlargeCover(_ found: ArtworkLoader.Found) { setCover(found, quietly: true, same: true) }

    /// Pour l'essai automatique.
    func knowsCover(of track: NowPlaying) -> Bool { artwork.known(track) != nil }

    /// Pour l'essai automatique : donne d'avance la pochette d'un morceau inventé.
    func rememberCover(_ found: ArtworkLoader.Found, for track: NowPlaying) {
        artwork.remember(found, for: track)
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
        if let rehearsed = rehearsedEvents {
            agendaAccess = .granted
            events = showAgenda ? rehearsed : []
            return
        }
        agendaAccess = agenda.authorized ? .granted : (agenda.refused ? .refused : .unknown)
        events = showAgenda ? agenda.upcoming() : []
    }

    func rehearseAgenda(_ found: [NextEvent]?) {
        rehearsedEvents = found
        refreshAgenda()
    }

    /// Un coup d'œil à l'agenda toutes les 30 secondes, pour prévenir à temps.
    private func watchAgenda() {
        agendaTask?.cancel()
        agendaTask = Task { [weak self] in
            while !Task.isCancelled {
                if self?.asleep != true { self?.lookAhead() }
                let pause = self?.plan.agendaPause ?? 30
                try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(pause / 6))
            }
        }
    }

    func lookAhead() {
        guard remind, showAgenda, !isOpen, agenda.authorized || rehearsedEvents != nil else { return }
        refreshAgenda()
        guard let next = Reminder.due(events, now: Date(), told: warned) else { return }
        warned.insert(next.key)
        lookAround()
        coming = next
        comingTask?.cancel()
        comingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            self?.coming = nil
            self?.update()
        }
        update()
    }

    /// Ouvre la réunion en ligne, sur un clic seulement.
    func join(_ event: NextEvent) {
        if let link = event.link { NSWorkspace.shared.open(link) }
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
