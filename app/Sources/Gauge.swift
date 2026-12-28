import AppKit

/// Le volume (ou la lumière) pendant l'écran d'ambiance : une jauge au bord gauche, comme sur iPhone.
/// Rien que des calques, animés par macOS : l'encoche, elle, ferait tout redessiner par-dessus l'image animée.
@MainActor
final class GaugeView: LayerView {
    static let size = CGSize(width: 46, height: 176)
    private let plate = CALayer()
    private let fill = CALayer()
    private let icon = CALayer()
    private var icons: [String: CGImage] = [:]
    private var drawn = ""
    private var leaving: Task<Void, Never>?
    private(set) var notice: LevelNotice?

    override init(frame: NSRect) {
        super.init(frame: frame)
        plate.cornerRadius = 17
        plate.cornerCurve = .continuous
        plate.masksToBounds = true
        plate.backgroundColor = NSColor(white: 0.08, alpha: 0.55).cgColor
        plate.borderColor = NSColor(white: 1, alpha: 0.2).cgColor
        plate.borderWidth = 0.75
        plate.opacity = 0
        fill.backgroundColor = NSColor(white: 1, alpha: 0.92).cgColor
        icon.contentsGravity = .resizeAspect
        plate.addSublayer(fill)
        plate.addSublayer(icon)
        layer?.addSublayer(plate)
    }

    required init?(coder: NSCoder) { nil }

    override func arrange() {
        Self.still {
            plate.frame = CGRect(x: 26, y: (bounds.height - Self.size.height) / 2,
                                 width: Self.size.width, height: Self.size.height)
            icon.frame = CGRect(x: 12, y: Self.size.height - 36, width: 22, height: 22)
            fill.frame = area(notice?.value ?? 0)
        }
    }

    private func area(_ value: Double) -> CGRect {
        let high = Self.size.height * CGFloat(value)
        return CGRect(x: 0, y: Self.size.height - high, width: Self.size.width, height: high)
    }

    func show(_ found: LevelNotice) {
        let fresh = notice == nil || notice?.kind != found.kind
        notice = found
        paint(found)
        if fresh {
            Self.still { fill.frame = area(found.value) }
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.09)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
            fill.frame = area(found.value)
            CATransaction.commit()
        }
        fade(to: 1, 0.15)
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        leaving?.cancel()
        notice = nil
        fade(to: 0, 0.35)
    }

    private func fade(to opacity: Float, _ duration: Double) {
        guard plate.opacity != opacity else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        plate.opacity = opacity
        CATransaction.commit()
    }

    /// Le symbole, foncé quand la jauge blanche passe derrière lui.
    private func paint(_ found: LevelNotice) {
        let dark = found.value > 0.14
        let key = "\(found.symbol) \(dark)"
        guard key != drawn else { return }
        drawn = key
        if icons[key] == nil { icons[key] = Self.draw(found.symbol, dark ? NSColor(white: 0.25, alpha: 1) : .white, pixels) }
        Self.still {
            icon.contentsScale = pixels
            icon.contents = icons[key]
        }
    }

    private static func draw(_ name: String, _ color: NSColor, _ scale: CGFloat) -> CGImage? {
        let look = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look),
              let context = CGContext(data: nil, width: Int(22 * scale), height: Int(22 * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let fit = min(1, 22 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: (22 - size.width) / 2, y: (22 - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
