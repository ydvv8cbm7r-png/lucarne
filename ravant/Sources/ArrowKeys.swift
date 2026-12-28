import CoreGraphics

/// Appuie sur les flèches ← et → comme au clavier, pour les lecteurs vidéo.
/// macOS exige pour cela l'autorisation Accessibilité.
enum ArrowKeys {
    /// L'onglet suivant ou précédent : Contrôle et Tabulation, comme dans Safari, Chrome ou le Finder.
    static func tab(forward: Bool, times: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        for _ in 0..<times {
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 48, keyDown: isDown)
                event?.flags = forward ? .maskControl : [.maskControl, .maskShift]
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    static func press(forward: Bool, times: Int) {
        let key: CGKeyCode = forward ? 124 : 123
        let source = CGEventSource(stateID: .hidSystemState)
        for _ in 0..<times {
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
                event?.flags = [.maskNumericPad, .maskSecondaryFn]
                event?.post(tap: .cghidEventTap)
            }
        }
    }
}
