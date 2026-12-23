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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Voit la souris entrer et sortir, et reçoit les fichiers qu'on glisse.
final class NotchContainer: NSView {
    var entered: () -> Void = {}
    var exited: () -> Void = {}
    var dragBegan: () -> Bool = { false }
    var dragLeft: () -> Void = {}
    var dropped: ([URL]) -> Bool = { _ in false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("jamais chargé depuis un fichier") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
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
    private var shrinkTask: Task<Void, Never>?
    private var watch: Timer?
    private var outside = 0
    /// Faux pendant l'essai automatique, où la souris n'est pas là.
    var followsPointer = true

    var frame: NSRect { panel.frame }
    var isVisible: Bool { panel.isVisible }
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

        container.entered = { [weak self] in self?.pointerEntered() }
        container.exited = { [weak self] in self?.pointerExited() }
        container.dragBegan = { [weak self] in self?.dragBegan() ?? false }
        container.dragLeft = { [weak self] in self?.dragLeft() }
        container.dropped = { [weak self] files in self?.dropped(files) ?? false }
        model.stateChanged = { [weak self] in self?.stateChanged() }

        NotificationCenter.default.addObserver(
            self, selector: #selector(place),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(place), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// L'écran à encoche s'il y en a un, sinon l'écran principal.
    private static func screen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    @objc func place() {
        guard let screen = Self.screen() else { return }
        model.geometry = NotchGeometry.make(
            screen: screen.frame, safeTop: screen.safeAreaInsets.top,
            leftArea: screen.auxiliaryTopLeftArea?.width,
            rightArea: screen.auxiliaryTopRightArea?.width,
            menuBar: screen.frame.maxY - screen.visibleFrame.maxY)
        shrinkTask?.cancel()
        panel.setFrame(model.geometry.frame(model.geometry.size(for: model.state)), display: true)
        panel.orderFrontRegardless()
    }

    private func stateChanged() {
        let target = model.geometry.frame(model.geometry.size(for: model.state))
        let now = panel.frame.size
        shrinkTask?.cancel()
        if target.width >= now.width && target.height >= now.height {
            panel.setFrame(target, display: true)
        } else {
            // La fenêtre rétrécit après l'animation, pour ne pas la couper.
            let room = CGSize(width: max(target.width, now.width), height: max(target.height, now.height))
            panel.setFrame(model.geometry.frame(room), display: true)
            shrinkTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                self?.panel.setFrame(target, display: true)
            }
        }
        updateWatch()
    }

    // MARK: Ouverture

    /// Pour l'essai automatique : comme si la souris venait d'entrer.
    func hover() { pointerEntered() }

    private var pointerInside: Bool {
        panel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
    }

    private func pointerEntered() {
        closeTask?.cancel()
        guard model.openOnHover, !model.isOpen else { return }
        openTask?.cancel()
        openTask = Task { [weak self] in
            // Un court délai : on ne s'ouvre pas pour une souris qui ne fait que passer.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self = self, self.pointerInside else { return }
            self.model.setOpen(true)
        }
    }

    private func pointerExited() {
        openTask?.cancel()
        guard model.isOpen else { return }
        closeTask?.cancel()
        closeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, let self = self,
                  !self.pointerInside, !self.model.dropping else { return }
            self.model.setOpen(false)
        }
    }

    /// Filet de sécurité tant que l'encoche est ouverte : macOS n'annonce pas
    /// toujours la sortie de la souris (après un glisser-déposer, par exemple).
    private func updateWatch() {
        if model.isOpen && followsPointer {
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
        if model.dropping && NSEvent.pressedMouseButtons == 0 { model.dropping = false }
        if pointerInside || model.dropping {
            outside = 0
            return
        }
        outside += 1
        if outside >= 2 { model.setOpen(false) }
    }

    // MARK: Fichiers glissés

    private func dragBegan() -> Bool {
        guard model.showFiles else { return false }
        closeTask?.cancel()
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
