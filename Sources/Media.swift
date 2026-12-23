import AppKit

/// Les touches multimédia du clavier, simulées : elles agissent sur le lecteur en cours.
/// macOS demande l'autorisation Accessibilité.
enum MediaKey: Int {
    case playPause = 16, next = 17, previous = 18

    func press() {
        for down in [true, false] {
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: (rawValue << 16) | ((down ? 0xA : 0xB) << 8), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
