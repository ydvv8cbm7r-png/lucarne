import AppKit
import SwiftUI

/// La fenêtre posée sur l'encoche : sans bordure, au-dessus de la barre des menus,
/// présente sur tous les bureaux, et qui ne vole jamais le clavier.
final class NotchPanel: NSPanel {
    init(contentSize: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: contentSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        canHide = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Sans cela, macOS repousse la fenêtre sous la barre des menus.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Les boutons répondent dès le premier clic.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    /// Reçoit les balayages à deux doigts ; vrai quand il s'en sert.
    var scrolled: (NSEvent) -> Bool = { _ in false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func scrollWheel(with event: NSEvent) {
        if !scrolled(event) { super.scrollWheel(with: event) }
    }
}

/// Voit la souris entrer et sortir, et reçoit les fichiers qu'on glisse.
final class NotchContainer: NSView {
    var entered: () -> Void = {}
    var exited: () -> Void = {}
    var dragBegan: () -> Bool = { false }
    var dragLeft: () -> Void = {}
    var dropped: ([URL]) -> Bool = { _ in false }
    /// La forme visible, dans la fenêtre : seule elle réagit à la souris.
    var hotRect = NSRect.zero {
        didSet { if hotRect != oldValue { updateTrackingAreas() } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("jamais chargé depuis un fichier") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: hotRect, options: [.mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { entered() }
    override func mouseExited(with event: NSEvent) { exited() }

    private func files(_ info: NSDraggingInfo) -> [URL] {
        let found = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return found as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        !files(sender).isEmpty && dragBegan() ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        files(sender).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dragLeft() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { dropped(files(sender)) }
}

/// Place la fenêtre sur l'encoche, la redimensionne et décide quand l'ouvrir.
@MainActor
final class NotchController: NSObject {
    private let model: NotchModel
    private let panel = NotchPanel(contentSize: CGSize(width: 200, height: 32))
    private let container = NotchContainer(frame: NSRect(x: 0, y: 0, width: 200, height: 32))
    private var openTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var watch: Timer?
    private var outside = 0
    private let fullScreen = FullScreenWatcher()
    private let pace = RateHold()
    private var swipe = SwipeReader()
    private var swiping = false
    /// Jusque-là, la souris restée sur l'encoche ne la rouvre pas (fermée d'un balayage).
    private var restUntil = 0.0
    /// Faux pendant l'essai automatique, où la souris n'est pas là.
    var followsPointer = true

    var frame: NSRect { panel.frame }
    var isVisible: Bool { panel.isVisible }
    var hotRect: NSRect { container.hotRect }
    var windowNumber: Int { panel.windowNumber }
    var content: NSView { container }

    init(model: NotchModel) {
        self.model = model
        super.init()
        let hosting = NotchHostingView(rootView: NotchView(model: model))
        hosting.sizingOptions = []
        // Le contenu occupe toute la fenêtre, encoche comprise.
        hosting.safeAreaRegions = []
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        hosting.scrolled = { [weak self] event in self?.scrolled(event) ?? false }
        model.meter.screen = { NotchController.screen() }

        container.entered = { [weak self] in self?.pointerEntered() }
        container.exited = { [weak self] in self?.pointerExited() }
        container.dragBegan = { [weak self] in self?.dragBegan() ?? false }
        container.dragLeft = { [weak self] in self?.dragLeft() }
        container.dropped = { [weak self] files in self?.dropped(files) ?? false }
        model.stateChanged = { [weak self] in self?.stateChanged() }
        model.journal = { NotchController.journal($0) }

        NotificationCenter.default.addObserver(
            self, selector: #selector(place),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(place), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Pour les essais : suit le plein écran et les annonces dans un fichier, quand on le demande.
    static func journal(_ line: String) {
        guard let path = ProcessInfo.processInfo.environment["LUCARNE_JOURNAL"] else { return }
        let url = URL(fileURLWithPath: path)
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// L'écran à encoche s'il y en a un, sinon l'écran principal.
    static func screen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    @objc func place() {
        guard let screen = Self.screen() else { return }
        // Essai : les Mac de test n'ont pas d'encoche, on fait comme s'ils en avaient une.
        let pretend: CGFloat? = ProcessInfo.processInfo.environment["LUCARNE_ENCOCHE"] == nil ? nil : (screen.frame.width - 185) / 2
        model.geometry = NotchGeometry.make(
            screen: screen.frame, safeTop: pretend == nil ? screen.safeAreaInsets.top : 32,
            leftArea: pretend ?? screen.auxiliaryTopLeftArea?.width,
            rightArea: pretend ?? screen.auxiliaryTopRightArea?.width,
            menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
        // La fenêtre ne change de taille que si l'écran change : la redimensionner pendant
        // une animation la faisait sauter.
        panel.setFrame(model.geometry.frame(model.geometry.windowSize), display: true)
        container.hotRect = model.geometry.hotRect(for: model.state, banner: model.banner != nil)
        applyQuiet()
        model.meter.retime()
        if !hidden { panel.orderFrontRegardless() }
    }

    private func stateChanged() {
        // Seule la zone qui réagit à la souris suit la forme : la marge reste transparente,
        // et macOS laisse passer les clics à travers.
        container.hotRect = model.geometry.hotRect(for: model.state, banner: model.banner != nil)
        shapedAt = ProcessInfo.processInfo.systemUptime
        pace.hold(on: Self.screen())
        applyQuiet()
        updateWatch()
        if fullScreen.started { listenPlan() }
        if model.state == .open { NotchController.journal("encoche ouverte") }
    }

    /// Sans vraie encoche, la forme noire serait posée sur la vidéo : en plein écran, on l'efface.
    private var hidden: Bool { aside || (model.hushed && !model.geometry.real && !model.isOpen) }

    private func applyQuiet() {
        // Ne jamais toucher à `ignoresMouseEvents` : macOS cesserait de laisser passer
        // les clics à travers les parties transparentes.
        if aside, !idle { comeBack(); return }
        if hidden { panel.orderOut(nil) } else if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Suit le plein écran sur l'écran de l'encoche.
    func watchFullScreen() {
        fullScreen.screen = { NotchController.screen() }
        fullScreen.changed = { [weak self] on in
            NotchController.journal("plein écran : \(on ? "oui" : "non")")
            self?.model.fullScreen = on
        }
        fullScreen.looked = { [weak self] in
            guard let self = self, self.aside || self.idle else { return }
            self.stepAside(FullScreenWatcher.screenHeld())
        }
        model.lookForFullScreen = { [weak self] in self?.fullScreen.check() }
        NotchController.journal("suivi du plein écran démarré")
        fullScreen.start()
        listenPlan()
    }

    /// Écran éteint, ou rien à cacher en plein écran : inutile de regarder les fenêtres. Au repos, sous une vraie
    /// encoche, de loin en loin suffit : macOS annonce les changements de bureau, et on revérifie avant de montrer quoi que ce soit.
    func listenPlan() {
        guard !model.asleep, model.quietInFullScreen else { fullScreen.pause = nil; return }
        let showing = model.state == .activity || fullScreen.active || !model.geometry.real
        fullScreen.pause = showing ? model.plan.fullScreenPause : 10
    }

    // MARK: Vidéo en plein écran

    /// Une vidéo ou un jeu occupe tout l'écran et l'encoche n'a rien à dire : la fenêtre s'en va pour de bon.
    /// macOS peut alors envoyer l'image droit à l'écran, sans la recomposer avec la nôtre à chaque fois.
    private(set) var aside = false
    private var scout: Any?
    private var shapedAt = 0.0

    private var idle: Bool {
        model.hushed && model.geometry.real && model.state == .closed && model.banner == nil && !model.hovering
    }

    /// `held` : une app garde l'écran allumé, signe qu'une vidéo passe.
    func stepAside(_ held: Bool) {
        guard held else { comeBack(); return }
        // Le panneau finit de rentrer dans l'encoche avant.
        guard !aside, idle, ProcessInfo.processInfo.systemUptime - shapedAt > 1 else { return }
        // La souris qui monte à l'encoche est alors guettée autrement. Pendant un film elle ne bouge pas :
        // ce guet ne coûte rien.
        scout = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.scouted(NSEvent.mouseLocation) }
        }
        guard scout != nil else { return }
        aside = true
        NotchController.journal("fenêtre écartée")
        applyQuiet()
    }

    func scouted(_ spot: NSPoint) {
        guard aside, model.geometry.frame(model.geometry.closedSize).insetBy(dx: -4, dy: -4).contains(spot) else { return }
        comeBack()
        pointerEntered()
    }

    private func comeBack() {
        guard aside else { return }
        aside = false
        if let scout = scout { NSEvent.removeMonitor(scout) }
        scout = nil
        NotchController.journal("fenêtre revenue")
        applyQuiet()
    }

    // MARK: Ouverture

    /// Pour l'essai automatique : comme si la souris venait d'entrer.
    func hover() { pointerEntered() }

    private var pointerInside: Bool {
        model.geometry.frame(model.shapeSize).insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
    }

    /// Sur l'encoche elle-même, pas sur la bande qui annonce : là seulement, le survol ouvre.
    /// La souris qui passe dans la barre d'un navigateur n'ouvre pas le panneau.
    private var pointerOnNotch: Bool {
        model.geometry.frame(model.geometry.size(for: model.state)).insetBy(dx: -4, dy: -4)
            .contains(NSEvent.mouseLocation)
    }

    private func pointerEntered() {
        closeTask?.cancel()
        guard !model.isOpen, ProcessInfo.processInfo.systemUptime >= restUntil else { return }
        model.hovering = true
        if fullScreen.started, model.state == .closed { fullScreen.check() }
        model.prepare()
        pace.hold(on: Self.screen(), for: 0.5)
        updateWatch()
        guard model.openOnHover else { return }
        openTask?.cancel()
        // En plein écran, on attend davantage : la souris monte souvent chercher la barre des menus.
        let delay: UInt64 = model.hushed ? 500_000_000 : 130_000_000
        openTask = Task { [weak self] in
            // Un court délai : on ne s'ouvre pas pour une souris qui ne fait que passer.
            try? await Task.sleep(nanoseconds: delay)
            // Arrivée par la bande : on attend qu'elle monte jusqu'à l'encoche.
            // Des doigts qui balaient : on attend de savoir ce qu'ils veulent.
            while !Task.isCancelled, self?.pointerInside == true,
                  self?.pointerOnNotch == false || self?.swiping == true {
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            guard !Task.isCancelled, let self = self, self.pointerOnNotch else { return }
            // Un petit déclic sous le doigt au moment où ça s'ouvre.
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            self.model.setOpen(true)
        }
    }

    private func pointerExited() {
        openTask?.cancel()
        swiping = false
        model.hovering = false
        guard model.isOpen else { return }
        closeTask?.cancel()
        closeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, let self = self,
                  !self.pointerInside, !self.model.dropping, !self.model.seeking else { return }
            self.model.setOpen(false)
        }
    }

    /// Filet de sécurité tant que l'encoche est ouverte (ou grossie) : macOS n'annonce pas
    /// toujours la sortie de la souris (après un glisser-déposer, par exemple).
    private func updateWatch() {
        if (model.isOpen || model.hovering) && followsPointer {
            guard watch == nil else { return }
            outside = 0
            let timer = Timer(timeInterval: 0.3, target: self, selector: #selector(checkPointer),
                              userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            watch = timer
        } else {
            watch?.invalidate()
            watch = nil
        }
    }

    @objc private func checkPointer() {
        if NSEvent.pressedMouseButtons == 0 {
            if model.dropping { model.dropping = false }
            model.seeking = false
        }
        if pointerInside || model.dropping || model.seeking {
            outside = 0
            return
        }
        outside += 1
        if outside >= 2 {
            openTask?.cancel()
            model.hovering = false
            model.setOpen(false)
            updateWatch()
        }
    }

    // MARK: Balayages à deux doigts

    private func scrolled(_ event: NSEvent) -> Bool {
        guard model.swipes, event.hasPreciseScrollingDeltas else { return false }
        if event.phase.contains(.began) {
            swipe.begin()
            swiping = true
        }
        if !event.phase.isDisjoint(with: [.ended, .cancelled]) { swiping = false }
        // L'élan qui suit le geste ne compte pas.
        guard event.momentumPhase.isEmpty, event.phase.contains(.began) || event.phase.contains(.changed)
        else { return true }
        // macOS donne le sens du défilement ; on veut celui des doigts.
        let way = event.isDirectionInvertedFromDevice ? 1.0 : -1.0
        if let move = swipe.add(Double(event.scrollingDeltaX) * way, Double(event.scrollingDeltaY) * way) {
            act(on: move)
        }
        return true
    }

    /// Vers la gauche : morceau suivant, comme on tourne une page. Vers le bas, on ouvre.
    func act(on move: SwipeReader.Move) {
        switch move {
        case .left, .right:
            guard model.showMusic, model.track != nil else { return }
            model.press(move == .left ? .next : .previous)
        case .down:
            guard !model.isOpen else { return }
            openTask?.cancel()
            model.setOpen(true)
        case .up:
            guard model.isOpen else { return }
            restUntil = ProcessInfo.processInfo.systemUptime + 0.8
            model.setOpen(false)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Referme sans que la souris, encore dessus, ne rouvre aussitôt.
    func dismiss() {
        openTask?.cancel()
        restUntil = ProcessInfo.processInfo.systemUptime + 0.8
        model.setOpen(false)
    }

    // MARK: Fichiers glissés

    private func dragBegan() -> Bool {
        guard model.showFiles else { return false }
        closeTask?.cancel()
        model.timerOpen = false     // les fichiers reprennent leur place
        model.dropping = true
        model.setOpen(true)
        return true
    }

    private func dragLeft() {
        guard model.dropping else { return }
        model.dropping = false
        pointerExited()
    }

    private func dropped(_ files: [URL]) -> Bool {
        model.dropping = false
        guard model.showFiles, !files.isEmpty else { return false }
        model.add(files)
        return true
    }
}
