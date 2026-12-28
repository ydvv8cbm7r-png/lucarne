import AppKit

/// La jauge verticale, contre le bord de l'écran, du côté du doigt : comme les boutons de volume d'un iPhone.
/// Rien que des calques : macOS les anime tout seul, le glissement reste léger.
@MainActor
final class EdgeGauge {
    static let size = CGSize(width: 54, height: 196)
    private static let margin: CGFloat = 22      // place de l'ombre et de l'élan
    private lazy var panel: NSPanel = makePanel()
    private let plate = CALayer()
    private let clip = CALayer()
    private let fill = CALayer()
    private let icon = CALayer()
    private var icons: [String: CGImage] = [:]
    private var drawn = ""
    private var right = true
    private(set) var isVisible = false

    private var area: CGSize {
        CGSize(width: Self.size.width + 2 * Self.margin, height: Self.size.height + 2 * Self.margin)
    }

    func show(_ kind: LevelKind, _ value: Double, stretch: Double, right side: Bool, on screen: NSScreen?) {
        let fresh = !isVisible || side != right
        right = side
        _ = panel
        paint(kind.symbol(for: value), dark: value > 0.16)
        let high = Self.size.height * CGFloat(min(1, max(0, value)))
        if fresh, let frame = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: side ? frame.maxX - area.width + Self.margin - 14 : frame.minX - Self.margin + 14,
                                         y: frame.midY - area.height / 2))
            Self.still {
                fill.frame = CGRect(x: 0, y: 0, width: Self.size.width, height: high)
                // Elle attend derrière le bord de l'écran.
                if plate.opacity == 0 { plate.transform = CATransform3DMakeTranslation(side ? 40 : -40, 0, 0) }
            }
            panel.orderFrontRegardless()
            CATransaction.flush()
        }
        isVisible = true
        Self.moving(0.08) { fill.frame = CGRect(x: 0, y: 0, width: Self.size.width, height: high) }
        Self.moving(0.2) {
            plate.opacity = 1
            // Poussée au-delà du bout, elle s'allonge et s'affine.
            let push = CGFloat(abs(stretch))
            plate.transform = CATransform3DConcat(
                CATransform3DMakeScale(1 - 0.07 * push, 1 + 0.06 * push, 1),
                CATransform3DMakeTranslation(0, CGFloat(stretch) * 7, 0))
        }
    }

    func relax() {
        guard isVisible else { return }
        Self.moving(0.25) { plate.transform = CATransform3DIdentity }
    }

    func hide(quick: Bool = false) {
        guard isVisible else { return }
        isVisible = false
        Self.moving(quick ? 0.01 : 0.28, then: { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, !self.isVisible else { return }
                self.panel.orderOut(nil)
            }
        }) {
            plate.opacity = 0
            plate.transform = CATransform3DMakeTranslation(right ? 40 : -40, 0, 0)
        }
    }

    private static func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private static func moving(_ duration: Double, then done: (() -> Void)? = nil, _ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        CATransaction.setAnimationDuration(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.01 : duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        change()
        CATransaction.commit()
    }

    private func paint(_ symbol: String, dark: Bool) {
        let key = "\(symbol) \(dark)"
        guard key != drawn else { return }
        drawn = key
        if icons[key] == nil { icons[key] = Self.draw(symbol, dark ? NSColor(white: 0.25, alpha: 1) : .white) }
        Self.still { icon.contents = icons[key] }
    }

    private static func draw(_ name: String, _ color: NSColor) -> CGImage? {
        let look = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 78, height: 78, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: 3, y: 3)
        let fit = min(1, 26 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: (26 - size.width) / 2, y: (26 - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private func makePanel() -> NSPanel {
        let made = NSPanel(contentRect: NSRect(origin: .zero, size: area), styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        made.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.ignoresMouseEvents = true
        made.hidesOnDeactivate = false
        made.canHide = false
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: area))
        view.wantsLayer = true
        made.contentView = view
        let round: CGFloat = 20
        Self.still {
            plate.frame = CGRect(x: Self.margin, y: Self.margin, width: Self.size.width, height: Self.size.height)
            plate.opacity = 0
            plate.shadowPath = CGPath(roundedRect: plate.bounds, cornerWidth: round, cornerHeight: round, transform: nil)
            plate.shadowOpacity = 0.3
            plate.shadowRadius = 10
            plate.shadowOffset = CGSize(width: 0, height: -4)
            clip.frame = plate.bounds
            clip.cornerRadius = round
            clip.cornerCurve = .continuous
            clip.masksToBounds = true
            clip.backgroundColor = NSColor(white: 0.1, alpha: 0.72).cgColor
            clip.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
            clip.borderWidth = 0.75
            fill.backgroundColor = NSColor(white: 1, alpha: 0.95).cgColor
            icon.frame = CGRect(x: (Self.size.width - 26) / 2, y: 13, width: 26, height: 26)
            icon.contentsGravity = .resizeAspect
            icon.contentsScale = 3
            clip.addSublayer(fill)
            clip.addSublayer(icon)
            plate.addSublayer(clip)
            view.layer?.addSublayer(plate)
        }
        return made
    }
}
