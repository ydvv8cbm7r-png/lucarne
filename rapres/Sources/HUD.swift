import AppKit
import SwiftUI

/// Ce que l'affichage à l'écran doit montrer.
enum HUDContent {
    case level(LevelKind, Double?)
    case video(jumps: Int, position: VideoPosition?)   // sauts < 0 : recul
    case track(forward: Bool)
    case needsPermission
}

let hudSize = CGSize(width: 300, height: 70)

final class HUDModel: ObservableObject {
    @Published var content = HUDContent.needsPermission
    /// Le doigt pousse au-delà de 0 ou de 100 %.
    @Published var stretch = 0.0
}

/// Affichage à la façon d'Apple : verre, symboles unis et curseur à pastille.
struct HUDView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        content
            .padding(.horizontal, 18)
            .frame(width: hudSize.width, height: hudSize.height)
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case let .level(kind, value):
            level(kind, value)
        case let .video(jumps, position):
            video(jumps, position)
        case let .track(forward):
            track(forward)
        case .needsPermission:
            permission
        }
    }

    private func level(_ kind: LevelKind, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(kind.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(value.map(percent) ?? "indisponible")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 9) {
                Image(systemName: kind.endSymbols.low)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 16)
                    .modifier(Pushed(by: min(0, model.stretch)))
                GlassTrack(value: value ?? 0, stretch: model.stretch)
                Image(systemName: kind.endSymbols.high)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 22)
                    .modifier(Pushed(by: max(0, model.stretch)))
            }
        }
    }

    private func video(_ jumps: Int, _ position: VideoPosition?) -> some View {
        let forward = jumps >= 0
        // Sur YouTube (position lue), une flèche vaut 5 secondes.
        let unit = abs(jumps) > 1 ? "sauts" : "saut"
        let amount = position == nil ? "\(abs(jumps)) \(unit)" : "\(abs(jumps) * 5) s"
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: forward ? "goforward" : "gobackward")
                    .font(.system(size: 14, weight: .semibold))
                Text(forward ? "Avance" : "Recul")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text((forward ? "+" : "−") + amount)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }
            if let position = position {
                HStack(spacing: 9) {
                    Text(clock(position.current))
                    GlassTrack(value: position.current / position.duration)
                    Text(clock(position.duration))
                        .foregroundColor(.secondary)
                }
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
            } else {
                Text(forward ? "La vidéo avance" : "La vidéo recule")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
    }

    private func track(_ forward: Bool) -> some View {
        HStack(spacing: 12) {
            GlassCircle(symbol: forward ? "forward.end.fill" : "backward.end.fill", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(forward ? "Morceau suivant" : "Morceau précédent").font(.system(size: 13, weight: .semibold))
                Text("Lève le doigt pour recommencer").font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private var permission: some View {
        HStack(spacing: 12) {
            GlassCircle(symbol: "lock.shield", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("Une autorisation manque").font(.system(size: 13, weight: .semibold))
                Text("Clique sur l'icône Rebord")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }
}

/// Le symbole du bout, bousculé par la barre qui s'étire.
private struct Pushed: ViewModifier {
    let push: Double

    init(by push: Double) { self.push = push }

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 + 0.16 * abs(push))
            .offset(x: 6 * push)
            .animation(.spring(response: 0.32, dampingFraction: 0.5), value: push)
    }
}

/// Petite fenêtre flottante, insensible aux clics, qui s'efface toute seule.
@MainActor
final class HUD: NSObject {
    private let model = HUDModel()
    private lazy var panel: NSPanel = makePanel()
    private(set) var isVisible = false
    private let pace = RateHold()
    private var target: NSPoint?

    /// `right` : la jauge du bord se pose à droite, sinon à gauche.
    func show(_ content: HUDContent, at wanted: HUDPosition, stretch: Double = 0, right: Bool = true) {
        var position = wanted
        if wanted == .side {
            if case let .level(kind, value?) = content {
                if isVisible { dismiss() }
                gauge.show(kind, value, stretch: stretch, right: right, on: builtInScreen())
                hideLater()
                return
            }
            position = .top       // ce qui n'est pas un niveau garde la bulle
        }
        gauge.hide(quick: true)
        model.content = content
        if model.stretch != stretch { model.stretch = stretch }
        let screen = builtInScreen()
        pace.hold(on: screen)
        let arriving = !isVisible && panel.alphaValue < 0.05
        if let area = screen?.visibleFrame {
            let centered = area.midX - hudSize.width / 2
            let top = area.maxY - hudSize.height - 10
            let origin: NSPoint
            switch position {
            case .topRight: origin = NSPoint(x: area.maxX - hudSize.width - 12, y: top)
            case .top, .side: origin = NSPoint(x: centered, y: top)
            case .bottom: origin = NSPoint(x: centered, y: area.minY + 90)
            }
            arrive(at: origin, from: position == .bottom ? -14 : 14, sliding: arriving)
        }
        panel.orderFrontRegardless()
        isVisible = true

        hideLater()
    }

    let gauge = EdgeGauge()

    private func hideLater() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hide), object: nil)
        perform(#selector(hide), with: nil, afterDelay: 1.4, inModes: [.common])
    }

    /// Elle glisse depuis le bord de l'écran ; déjà là, elle ne bouge plus.
    private func arrive(at origin: NSPoint, from shift: CGFloat, sliding: Bool) {
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if sliding && !calm {
            panel.setFrameOrigin(NSPoint(x: origin.x, y: origin.y + shift))
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                self.panel.animator().setFrame(NSRect(origin: origin, size: hudSize), display: true)
                self.panel.animator().alphaValue = 1
            }
            target = origin
            return
        }
        if target != origin {
            panel.setFrameOrigin(origin)
            target = origin
        }
        guard !isVisible else { return }
        // Elle s'effaçait : elle revient tout de suite.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = calm ? 0 : 0.08
            self.panel.animator().alphaValue = 1
        }
    }

    /// Le doigt est levé : la barre étirée reprend sa forme.
    func relax() {
        if model.stretch != 0 { model.stretch = 0 }
        gauge.relax()
    }

    /// Efface tout de suite la bulle : l'encoche de Lucarne affiche à sa place.
    func dismiss() {
        gauge.hide(quick: true)
        guard isVisible else { return }
        isVisible = false
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hide), object: nil)
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    @objc private func hide() {
        gauge.hide()
        guard isVisible else { return }
        isVisible = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            self.panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Même invisible, une fenêtre de verre posée sur l'écran a un coût : elle s'en va.
            MainActor.assumeIsolated {
                guard let self = self, !self.isVisible else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: hudSize),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)  // devant notre panneau aussi
        panel.isOpaque = false
        panel.alphaValue = 0      // la première fois aussi, elle arrive en glissant
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false  // reste visible même si l'app est masquée (⌘H)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let content = NSHostingView(rootView: HUDView(model: model))
        content.frame = NSRect(origin: .zero, size: hudSize)
        content.autoresizingMask = [.width, .height]
        panel.contentView = background(for: content)
        return panel
    }

    /// Liquid Glass sur macOS 26 et plus, fond flou sinon.
    /// La classe est cherchée à l'exécution pour compiler aussi avec d'anciens outils.
    private func background(for content: NSView) -> NSView {
        let frame = NSRect(origin: .zero, size: hudSize)
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSObject.Type,
           let glass = glassClass.init() as? NSView,
           glass.responds(to: NSSelectorFromString("setContentView:")),
           glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
            glass.frame = frame
            glass.setValue(content, forKey: "contentView")
            glass.setValue(26.0, forKey: "cornerRadius")
            return glass
        }
        let blur = NSVisualEffectView(frame: frame)
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = roundedMask(radius: 26)
        blur.addSubview(content)
        return blur
    }

    /// Masque aux coins arrondis pour le fond flou.
    private func roundedMask(radius: CGFloat) -> NSImage {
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

    private func builtInScreen() -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let builtIn = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[key] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        return builtIn ?? NSScreen.main
    }
}
