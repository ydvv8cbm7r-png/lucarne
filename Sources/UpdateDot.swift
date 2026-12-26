import AppKit
import SwiftUI

/// Le point bleu : une nouvelle version est prête.
struct UpdateDot: View {
    let shown: Bool
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(Color(nsColor: .systemBlue)).frame(width: size, height: size)
            .scaleEffect(shown ? 1 : 0.01)
            .opacity(shown ? 1 : 0)
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: shown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Le même point sur l'icône de la barre des menus, qui, elle, reste noire ou blanche.
final class MenuBarDot: NSView {
    private static let side: CGFloat = 6

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // les clics vont à l'icône

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    static func set(_ shown: Bool, on button: NSStatusBarButton?) {
        guard let button = button else { return }
        let old = button.subviews.first { $0 is MenuBarDot }
        guard shown else { old?.removeFromSuperview(); return }
        guard old == nil, let image = button.image else { return }
        // En haut à droite de l'image, où qu'elle soit dans le bouton.
        let drawn = (button.cell as? NSButtonCell)?.imageRect(forBounds: button.bounds)
            ?? NSRect(x: (button.bounds.width - image.size.width) / 2,
                      y: (button.bounds.height - image.size.height) / 2,
                      width: image.size.width, height: image.size.height)
        let top = button.isFlipped ? drawn.minY - 2 : drawn.maxY - side + 2
        let dot = MenuBarDot(frame: NSRect(x: drawn.maxX - side + 2, y: top, width: side, height: side))
        dot.autoresizingMask = [.maxXMargin, .minYMargin, .maxYMargin]
        button.addSubview(dot)
    }
}
