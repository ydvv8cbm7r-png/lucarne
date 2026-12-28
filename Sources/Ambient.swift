import AppKit
import Combine
import SwiftUI

/// Ce que l'écran d'ambiance montre en ce moment.
@MainActor
final class AmbientState: ObservableObject {
    private var link: AnyCancellable?

    /// Essai : comme avant, tout ce qui change dans l'app.
    func follow(everything model: NotchModel) {
        link = model.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    /// Ne suit que ce que l'écran d'ambiance montre. Le reste (le volume qui glisse, l'encoche, l'agenda)
    /// ne doit pas lui faire refaire toute son interface pendant qu'il dessine.
    func follow(_ model: NotchModel) {
        let news: [AnyPublisher<Void, Never>] = [
            model.$track.map { _ in }.eraseToAnyPublisher(), model.$tint.map { _ in }.eraseToAnyPublisher(),
            model.$cover.map { _ in }.eraseToAnyPublisher(), model.$playback.map { _ in }.eraseToAnyPublisher(),
            model.$ambientStyle.map { _ in }.eraseToAnyPublisher(), model.$ambientInk.map { _ in }.eraseToAnyPublisher(),
            model.$ambientSky.map { _ in }.eraseToAnyPublisher(), model.$events.map { _ in }.eraseToAnyPublisher(),
            model.$spectrumStyle.map { _ in }.eraseToAnyPublisher(), model.$coverStyle.map { _ in }.eraseToAnyPublisher(),
        ]
        link = Publishers.MergeMany(news).sink { [weak self] in self?.objectWillChange.send() }
    }

    /// Les boutons sont là : la souris vient de bouger.
    @Published var controls = false
    @Published var shown = false
    @Published var minute = Date()
}

/// L'écran d'ambiance : la pochette en plein écran, l'heure et le lecteur.
/// Il se pose par-dessus tout, mais ne verrouille pas le Mac.
@MainActor
final class AmbientController: NSObject {
    private final class Panel: NSPanel {
        var key: (NSEvent) -> Bool = { _ in false }
        var moved: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func keyDown(with event: NSEvent) { if !key(event) { super.keyDown(with: event) } }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override func sendEvent(_ event: NSEvent) {
            if [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel].contains(event.type) { moved() }
            super.sendEvent(event)
        }
    }

    private let model: NotchModel
    let state = AmbientState()
    private var panel: Panel?
    private(set) var backdrop: BackdropView?
    private lazy var clock = FrameClock { [weak self] elapsed in self?.tick(elapsed) }
    private var fading: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var picture: Int?
    private var spot = NSPoint.zero
    private var words: (at: Date, time: String, date: String)?
    private var safeTop: CGFloat = 24
    let gauge = GaugeView(frame: .zero)
    private var ready: (mark: Int, family: Int, art: AmbientArt, awake: Bool)?
    private var cooking: Task<Void, Never>?
    private var filmKey: String?
    private var sky: (slot: Int, art: AmbientArt)?
    private var painting: Int?
    /// Essai : une autre heure que la vraie.
    var pretend: SkyMoment? { didSet { picture = nil } }
    private var moment: SkyMoment { pretend ?? SkyMoment(state.minute) }
    /// Rien ne joue : le paysage prend la place de la pochette.
    private var skyward: Bool { model.track == nil && model.ambientSky }
    private var shownStyle: AmbientStyle { skyward ? .stretched : model.ambientStyle }
    private var shownInk: RGB? {
        guard model.ambientInk else { return nil }
        return skyward ? moment.ink : model.tint
    }
    private var vigil: NSObjectProtocol?
    private var alone = false          // ouvert de lui-même : le moindre geste le referme
    private var openedAt = 0.0
    private var start = NSPoint.zero
    /// Ouvert ou fermé.
    var changed: (Bool) -> Void = { _ in }

    init(model: NotchModel) {
        self.model = model
        super.init()
        watchIdle()
        model.coverReady = { [weak self] in self?.prepare() }
        warmUp()
    }

    // MARK: Prête d'avance

    /// L'écran d'ambiance a déjà servi : il vaut la peine de le préparer.
    private var useful: Bool { ["ambientUsed", "ambientStyle", "ambientMotion"].contains { UserDefaults.standard.object(forKey: $0) != nil } || model.ambientIdle > 0 }

    /// Au calme, après le lancement : les programmes de la carte graphique, puis l'écran lui-même.
    private func warmUp() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            // Sans cela, la première ouverture bloquait l'app près d'une seconde.
            await Task.detached(priority: .utility) { _ = Engine.shared }.value
            guard let self = self, self.useful, self.panel == nil, !self.model.isOpen else { return }
            self.panel = self.make()
        }
    }

    /// Dès qu'une pochette arrive, elle est mise au format de la carte graphique, puis analysée.
    private func prepare() {
        guard let source = model.coverLarge, useful || isOpen else { return }
        let mark = model.coverMark, family = model.coverFamily, slow = !isOpen
        // La même, en plus grand : celle qui bouge déjà reste à l'écran jusqu'à ce que la nouvelle soit tout à fait prête.
        let lively = ready?.family == family && ready?.awake == true
        cooking?.cancel()
        cooking = Task { [weak self] in
            // On laisse passer l'animation du changement de morceau.
            if slow { try? await Task.sleep(nanoseconds: 900_000_000) }
            guard !Task.isCancelled else { return }
            if !lively {
                let first = await Task.detached(priority: .userInitiated) { AmbientArt(source, asleep: true) }.value
                guard !Task.isCancelled, let first = first else { return }
                self?.keep(first, mark, family, awake: false)
            }
            // Batterie basse : l'analyse attendra l'ouverture.
            guard let plan = self?.model.plan, plan < .minimal || self?.isOpen == true else { return }
            let full = await Task.detached(priority: slow ? .utility : .userInitiated) { AmbientArt(source) }.value
            guard !Task.isCancelled, let full = full else { return }
            self?.keep(full, mark, family, awake: true)
        }
    }

    private func keep(_ art: AmbientArt, _ mark: Int, _ family: Int, awake: Bool) {
        ready = (mark, family, art, awake)
        guard isOpen, picture == mark, backdrop?.film?.started != true else { return }
        backdrop?.show(art)
    }

    /// La pochette du moment est prête à s'afficher sans attendre.
    var prepared: Bool { ready?.mark == model.coverMark }
    /// Et l'analyse est finie : elle bouge.
    var lively: Bool { prepared && ready?.awake == true }

    var isOpen: Bool { state.shown }
    var frames: Int { backdrop?.frames ?? 0 }

    func toggle() { isOpen ? close() : open() }

    func open(byItself: Bool = false) {
        guard !isOpen, let screen = NotchController.screen() else { return }
        UserDefaults.standard.set(true, forKey: "ambientUsed")
        alone = byItself
        openedAt = ProcessInfo.processInfo.systemUptime
        start = NSEvent.mouseLocation
        spot = start
        let shown = panel ?? make()
        panel = shown
        shown.setFrame(screen.frame, display: true)
        safeTop = max(screen.safeAreaInsets.top, 24)
        backdrop?.moving = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        state.minute = Date()
        backdrop?.style = shownStyle
        backdrop?.force = model.ambientMotion.force
        backdrop?.tint = shownInk
        economize()
        filmKey = nil
        picture = nil
        refreshArt(at: true)
        backdrop?.layoutSubtreeIfNeeded()
        backdrop?.settle()
        state.shown = true
        state.controls = false
        if ready?.mark != model.coverMark || ready?.awake != true { prepare() }
        model.ambient = true
        if !byItself || model.ambientAwake { hold() }
        shown.alphaValue = 0
        shown.makeKeyAndOrderFront(nil)
        shown.orderFrontRegardless()
        clock.start(on: screen)
        model.meter.led = true
        NSAnimationContext.runAnimationGroup { $0.duration = 0.6; shown.animator().alphaValue = 1 }
        if byItself { NSCursor.setHiddenUntilMouseMoves(true) } else { showControls() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        changed(true)
    }

    /// Suit la batterie : moins d'images et un calcul plus petit.
    func economize() {
        clock.cap = model.plan.ambientRate
        backdrop?.fineness = model.plan.ambientHeight
        if model.asleep { close() }
        if isOpen { if weak { letSleep() } else if !away { hold() } }
    }

    func close() {
        guard isOpen, let panel = panel else { return }
        state.shown = false
        state.controls = false
        gauge.dismiss()
        fading?.cancel()
        model.meter.led = false
        model.ambient = false
        letSleep()
        NotificationCenter.default.removeObserver(self)
        NSCursor.setHiddenUntilMouseMoves(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; panel.animator().alphaValue = 0 }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, !self.isOpen else { return }
                self.clock.stop()
                self.backdrop?.film?.pause()
                self.backdrop?.film = nil
                panel.orderOut(nil)
            }
        })
        changed(false)
    }

    @objc private func screensChanged() { close() }

    private func make() -> Panel {
        let made = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.isFloatingPanel = true
        // Au-dessus des menus et du Dock, juste sous l'encoche : ses alertes restent visibles.
        made.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        made.backgroundColor = .black
        made.isOpaque = true
        made.hasShadow = false
        made.hidesOnDeactivate = false
        made.isReleasedWhenClosed = false
        made.acceptsMouseMovedEvents = true
        made.appearance = NSAppearance(named: .darkAqua)
        made.key = { [weak self] event in self?.pressed(event) ?? false }
        made.moved = { [weak self] in self?.pointerMoved() }
        let back = BackdropView(frame: .zero)
        back.beat = { [weak self] in
            guard let bars = self?.model.meter.bars, self?.model.track?.playing == true else { return 0 }
            return (bars[0] + bars[1]) / 2
        }
        state.follow(model)
        model.ambientLevel = { [weak self] in self?.gauge.show($0) }
        let host = NSHostingView(rootView: AmbientView(model: model, state: state, metal: back.ready,
                                                       close: { [weak self] in self?.close() }))
        host.sizingOptions = []
        let box = NSView()
        for view in [back, host, gauge] {
            view.autoresizingMask = [.width, .height]
            box.addSubview(view)
        }
        made.contentView = box
        backdrop = back
        return made
    }

    // MARK: Le fil des images

    private func tick(_ elapsed: Double) {
        guard let backdrop = backdrop else { return }
        model.meter.lead(elapsed)
        backdrop.style = shownStyle
        backdrop.force = model.ambientMotion.force
        backdrop.tint = shownInk
        refreshFilm()
        refreshArt(at: false)
        let now = Date()
        if Calendar.current.component(.minute, from: now) != Calendar.current.component(.minute, from: state.minute) { state.minute = now }
        // L'heure ne s'écrit qu'une fois par minute, pas à chaque image.
        if words?.at != state.minute { words = (state.minute, AmbientText.time(state.minute), AmbientText.date(state.minute)) }
        if let words = words {
            backdrop.setClock(time: words.time, date: words.date, top: safeTop + backdrop.bounds.height * 0.035)
        }
        backdrop.step(elapsed)
    }

    /// La vidéo rangée pour cet album, s'il y en a une.
    private func refreshFilm() {
        let key = "\(model.track?.mainArtist ?? "")|\(model.track?.album ?? "")|\(model.track?.title ?? "")|\(model.filmChanges)"
        guard key != filmKey else { return }
        filmKey = key
        // « Réduire les animations » : la pochette seule, posée.
        let url = backdrop?.moving == true ? model.film : nil
        guard url != backdrop?.film?.url || url == nil else { return }
        let had = backdrop?.film != nil
        backdrop?.film?.pause()
        backdrop?.film = url.map { AlbumFilm($0) }
        backdrop?.film?.play()
        if had, url == nil { picture = nil }      // la pochette revient
    }

    /// Prépare la pochette hors du fil principal quand elle change.
    private func refreshArt(at once: Bool) {
        if skyward { refreshSky(at: once); return }
        let cover = model.coverLarge
        let identity = cover == nil ? -1 : model.coverMark
        guard identity != picture else { return }
        picture = identity
        if let ready = ready, ready.mark == identity, backdrop?.film?.started != true {
            backdrop?.show(ready.art, at: once)
            return
        }
        // Pas encore prête : sa couleur en attendant, et la préparation continue.
        if (once || cover == nil), let plain = AmbientArt.plain(model.tint) { backdrop?.show(plain, at: once) }
    }

    /// Le paysage de l'instant ; il change toutes les dix minutes, en fondu.
    private func refreshSky(at once: Bool) {
        let now = moment, identity = -1000 - now.slot
        guard identity != picture else { return }
        if let sky = sky, sky.slot == now.slot {
            picture = identity
            backdrop?.show(sky.art, at: once)
            return
        }
        if once, let plain = AmbientArt.plain(now.colors.middle) { backdrop?.show(plain, at: true) }
        guard painting != now.slot else { return }
        painting = now.slot
        Task { [weak self] in
            let art = await Task.detached(priority: .userInitiated) { AmbientArt.sky(now) }.value
            guard let self = self, let art = art else { return }
            self.sky = (now.slot, art)
            self.painting = nil
        }
    }

    /// Pour l'essai : le paysage est à l'écran.
    var skyShown: Bool { skyward && sky?.slot == moment.slot && picture == -1000 - moment.slot }

    // MARK: Clavier et souris

    private func pressed(_ event: NSEvent) -> Bool {
        if alone { close(); return true }
        switch event.keyCode {
        case 53: close()                              // Échap
        case 49: model.press(.playPause)              // espace
        case 123: model.press(.previous)              // flèches
        case 124: model.press(.next)
        default: return false
        }
        return true
    }

    private func pointerMoved() {
        guard isOpen, ProcessInfo.processInfo.systemUptime - openedAt > 0.7 else { return }
        let now = NSEvent.mouseLocation
        // Rebord retient la souris pendant un glissement : ces frémissements ne sont pas un vrai mouvement.
        guard !model.sliding else { spot = now; return }
        if alone {
            if hypot(now.x - start.x, now.y - start.y) > 12 { close() }
            return
        }
        guard hypot(now.x - spot.x, now.y - spot.y) > 3 else { return }
        spot = now
        hold()          // quelqu'un est là : l'écran reste allumé
        showControls()
    }

    /// Essai : comme si la souris frémissait.
    func rehearsePointer() { pointerMoved() }

    /// Les boutons restent trois secondes après le dernier geste, puis tout s'efface, souris comprise.
    private func showControls() {
        if !state.controls { state.controls = true }
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self = self, self.isOpen else { return }
            if self.model.seeking { self.showControls(); return }
            self.state.controls = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    // MARK: Veille

    private func hold() {
        guard vigil == nil, model.ambientAwake, !weak else { return }
        vigil = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled],
                                                      reason: "Écran d'ambiance")
    }

    private func letSleep() {
        if let running = vigil { ProcessInfo.processInfo.endActivity(running) }
        vigil = nil
    }

    /// Sur batterie, l'écran reste allumé vingt minutes après le dernier geste, puis s'éteint comme d'habitude :
    /// allumé pour personne, c'est lui qui viderait le plus vite la batterie. La musique, elle, continue.
    static let patience = 20.0 * 60
    private var away: Bool { model.battery.map { !$0.plugged } ?? false }

    /// Personne depuis `idle` secondes.
    func stillThere(_ idle: Double) {
        if isOpen, away, idle >= Self.patience { letSleep() }
    }
    /// L'écran est tenu allumé, pour l'essai.
    var holding: Bool { vigil != nil }

    /// Sur batterie faible, l'écran s'éteint comme d'habitude.
    private var weak: Bool { model.plan == .minimal || model.battery.map { !$0.plugged && $0.percent <= 20 } ?? false }

    /// S'ouvre de lui-même quand la musique joue et que personne ne touche au Mac.
    private func watchIdle() {
        watching = Task { [weak self] in
            while !Task.isCancelled {
                // Réglage coupé ou écran éteint : un regard toutes les 30 secondes suffit.
                let useful = (self?.model.ambientIdle ?? 0) > 0 && self?.model.asleep == false
                try? await Task.sleep(for: .seconds(useful ? 5 : 30), tolerance: .seconds(useful ? 1 : 5))
                guard let self = self else { return }
                guard !self.model.asleep else { continue }
                if self.isOpen, self.weak { self.letSleep() }
                guard self.isOpen || self.model.ambientIdle > 0, let any = CGEventType(rawValue: ~0) else { continue }
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
                self.stillThere(idle)
                guard self.model.ambientIdle > 0, !self.isOpen, !self.model.isOpen, self.model.track?.playing == true,
                      !self.model.fullScreen else { continue }
                if idle >= Double(self.model.ambientIdle) * 60 { self.open(byItself: true) }
            }
        }
    }
}

enum AmbientText {
    private static func text(_ date: Date, _ format: String) -> String {
        let made = DateFormatter()
        made.locale = Locale(identifier: "fr_FR")
        made.dateFormat = format
        return made.string(from: date)
    }
    static func time(_ date: Date) -> String { text(date, "HH:mm") }
    static func date(_ date: Date) -> String {
        let found = text(date, "EEEE d MMMM")
        return found.prefix(1).uppercased() + found.dropFirst()
    }
}

/// Ce qui se pose sur le fond : la pochette, le titre, le lecteur et les boutons.
struct AmbientView: View {
    let model: NotchModel       // suivi par `state`, qui trie
    @ObservedObject var state: AmbientState
    /// Le fond animé est dessiné dessous ; sinon, une version simple.
    let metal: Bool
    let close: () -> Void

    var body: some View {
        GeometryReader { space in
            let high = space.size.height
            ZStack {
                if !metal { plain(space.size) }
                switch model.track == nil && model.ambientSky && metal ? .stretched : model.ambientStyle {
                case .stretched:
                    VStack { Spacer(); player.padding(.bottom, high * 0.055) }
                        .transition(.opacity)
                case .framed:
                    VStack(spacing: high * 0.04) {
                        time
                        AmbientCover(model: model, meter: model.meter, size: high * 0.46, square: true)
                        player
                    }
                    .padding(.top, high * 0.04)
                    .transition(.opacity)
                case .colors:
                    HStack(spacing: high * 0.09) {
                        AmbientCover(model: model, meter: model.meter, size: high * 0.5, square: false)
                        VStack(alignment: .leading, spacing: high * 0.03) {
                            time
                            titles(size: high * 0.05, alignment: .leading)
                            Equalizer(meter: model.meter, style: model.spectrumStyle, tint: model.tint.lighter(0.35),
                                      moving: state.shown && model.track?.playing == true, height: 26, large: true)
                                .scaleEffect(2.4, anchor: .leading)
                                .frame(height: 66)
                            controls.opacity(state.controls ? 1 : 0)
                        }
                        .frame(width: high * 0.62, alignment: .leading)
                    }
                    .transition(.opacity)
                }
                toolbar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, max(40, model.geometry.notch.height + 12)).padding(.leading, 26)
                    .opacity(state.controls ? 1 : 0)
            }
            .frame(width: space.size.width, height: high)
            .foregroundStyle(.white)
            .animation(.easeInOut(duration: 0.5), value: model.ambientStyle)
            .animation(.easeInOut(duration: 0.35), value: state.controls)
        }
        .ignoresSafeArea()
        .environment(\.locale, Locale(identifier: "fr_FR"))
    }

    private var time: some View {
        HStack(spacing: 10) {
            Text(AmbientText.time(state.minute)).fontWeight(.bold)
            Text(AmbientText.date(state.minute)).opacity(0.85)
        }
        .font(.system(size: 19).monospacedDigit())
        // Ces deux styles ont un fond assombri : une nuance claire suffit.
        .foregroundStyle(model.ambientInk ? Color(model.tint.lighter(0.4)) : .white)
        .animation(.easeInOut(duration: 0.8), value: model.tint)
        .shadow(color: .black.opacity(0.35), radius: 6)
    }

    /// Sans musique : un mot selon l'heure, et le prochain rendez-vous s'il y en a un.
    private var idle: (title: String, detail: String) {
        guard model.ambientSky else { return ("Lance un morceau", "Musique ou Spotify") }
        let hello = SkyMoment(state.minute).greeting
        guard model.showAgenda, let next = model.events.first(where: { $0.end > state.minute }) else { return (hello, "Rien ne joue pour le moment") }
        return (hello, "\(AgendaText.soon(start: next.start, end: next.end, now: state.minute)) : \(next.title)")
    }

    private func titles(size: CGFloat, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: size * 0.12) {
            Text(model.track?.title ?? "Lance un morceau").font(.system(size: size, weight: .bold)).lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(model.track?.artist ?? "Musique ou Spotify").font(.system(size: size * 0.6, weight: .medium)).opacity(0.75).lineLimit(1)
        }
        .shadow(color: .black.opacity(0.3), radius: 8)
        .animation(.easeInOut(duration: 0.5), value: model.track?.title)
    }

    /// La plaque de verre : le titre, et les boutons quand la souris bouge.
    private var player: some View {
        VStack(spacing: 10) {
            VStack(spacing: 1) {
                Text(model.track?.title ?? idle.title).font(.system(size: 16, weight: .semibold))
                Text(model.track?.artist ?? idle.detail).font(.system(size: 13)).opacity(0.75)
            }
            .lineLimit(1)
            if state.controls { controls.transition(.opacity.combined(with: .move(edge: .bottom))) }
        }
        .frame(width: 320)
        .padding(.horizontal, 22).padding(.vertical, 14)
        // Un verre clair plutôt qu'un flou de macOS, qui ne voit pas le fond dessiné par la carte graphique.
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [Color.white.opacity(0.24), Color.white.opacity(0.11)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let playback = model.playback, model.track != nil { SeekBar(model: model, playback: playback) }
            HStack(spacing: 18) {
                RoundButton(symbol: "backward.fill", help: "Précédent", size: 36) { model.press(.previous) }
                RoundButton(symbol: model.track?.playing == true ? "pause.fill" : "play.fill",
                            help: "Lecture ou pause", size: 46, tint: model.tint.lighter(0.3)) { model.press(.playPause) }
                RoundButton(symbol: "forward.fill", help: "Suivant", size: 36) { model.press(.next) }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            tool("xmark", "Fermer (Échap)", on: false, close)
            Divider().frame(height: 18).padding(.horizontal, 4)
            ForEach(AmbientStyle.allCases) { style in
                tool(style.symbol, style.name, on: model.ambientStyle == style) { model.ambientStyle = style }
            }
        }
        .padding(5)
        .background(Capsule().fill(Color.white.opacity(0.17)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.75))
    }

    private func tool(_ symbol: String, _ help: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .frame(width: 38, height: 32)
                .background(Capsule().fill(Color.white.opacity(on ? 0.28 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(LivelyButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    /// Sans carte graphique : la pochette floutée, immobile.
    private func plain(_ size: CGSize) -> some View {
        ZStack {
            if let cover = model.cover {
                Image(nsImage: cover).resizable().scaledToFill().frame(width: size.width, height: size.height)
                    .blur(radius: model.ambientStyle == .colors ? 90 : 24, opaque: true)
            } else {
                LinearGradient(colors: [Color(model.tint), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Color.black.opacity(0.3)
        }
        .clipped()
    }
}

/// La grande pochette, qui respire avec les graves.
private struct AmbientCover: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var meter: LevelMeter
    let size: CGFloat
    let square: Bool

    var body: some View {
        let playing = model.track?.playing == true
        let bass = playing ? CGFloat(meter.bars.first ?? 0) : 0
        CoverArt(model: model, size: size, style: square ? .square : model.coverStyle)
            .shadow(color: .black.opacity(0.45), radius: 40, y: 22)
            .scaleEffect((playing || !square ? 1 : 0.92) + 0.018 * bass)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: playing)
    }
}
