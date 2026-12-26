import AppKit
import SwiftUI

/// Un panneau qui se déroule sous une icône. Contrairement à une fenêtre ou à un popover, il
/// s'affiche aussi par-dessus une app en plein écran, sans quitter celle-ci : il ne met pas
/// notre app au premier plan (macOS changerait alors de bureau).
@MainActor
final class DropPanel: NSObject {
    private final class Panel: NSPanel {
        var cancelled: () -> Void = {}
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func cancelOperation(_ sender: Any?) { cancelled() }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    /// Les boutons répondent dès le premier clic.
    private final class Host<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private static let radius: CGFloat = 24
    private let panel: Panel
    private let size: CGSize
    private var watchers: [Any] = []
    private weak var anchorWindow: NSWindow?
    private(set) var isShown = false
    /// Appelé à l'ouverture et à la fermeture.
    var changed: () -> Void = {}

    var content: NSView? { panel.contentView }

    init<Content: View>(size: CGSize, _ view: Content) {
        self.size = size
        panel = Panel(contentRect: NSRect(origin: .zero, size: size),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.cancelled = { [weak self] in self?.close() }

        let back = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        back.material = .popover
        back.blendingMode = .behindWindow
        back.state = .active
        back.maskImage = Self.mask()
        let host = Host(rootView: view)
        host.sizingOptions = []
        host.frame = back.bounds
        host.autoresizingMask = [.width, .height]
        back.addSubview(host)
        panel.contentView = back
    }

    /// Sous `anchor` (en coordonnées de l'écran), sans déborder de l'écran.
    func show(under anchor: NSRect, on screen: NSScreen, from window: NSWindow? = nil) {
        anchorWindow = window
        let area = screen.frame.insetBy(dx: 10, dy: 10)
        let height = min(size.height, max(240, anchor.minY - 6 - area.minY))
        let x = min(area.maxX - size.width, max(area.minX, anchor.midX - size.width / 2))
        let frame = NSRect(x: x.rounded(), y: (anchor.minY - 6 - height).rounded(),
                           width: size.width, height: height)
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(calm ? frame : frame.offsetBy(dx: 0, dy: 10), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = calm ? 0.1 : 0.24
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().alphaValue = 1
            if !calm { panel.animator().setFrame(frame, display: true) }
        }
        panel.invalidateShadow()
        guard !isShown else { return }
        isShown = true
        watch()
        changed()
    }

    func close() {
        guard isShown else { return }
        isShown = false
        watchers.forEach { NSEvent.removeMonitor($0) }
        watchers = []
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.13
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self, !self.isShown { self.panel.orderOut(nil) }
            }
        })
        changed()
    }

    /// macOS le montre-t-il vraiment, sur le bureau affiché en ce moment ?
    var isOnScreen: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber }
    }

    /// Un clic ailleurs, ou un changement de bureau, le referme.
    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { watchers.append(outside) }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                // L'icône elle-même s'en occupe : la fermer ici la rouvrirait aussitôt.
                if let self, event.window !== self.panel, event.window !== self.anchorWindow { self.close() }
            }
            return event
        }) { watchers.append(inside) }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    @objc private func spaceChanged() { close() }

    private static func mask() -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
