import AppKit
import CoreServices

/// Musique et Spotify, interrogés et commandés par Apple Events (autorisation « Automatisation »).
enum Player: String {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    static let refused: OSStatus = -1743

    init?(source: String) {
        switch source {
        case "Musique": self = .music
        case "Spotify": self = .spotify
        default: return nil
        }
    }

    /// Ne jamais envoyer d'ordre à une app fermée : macOS l'ouvrirait.
    var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }

    private var name: String { self == .music ? "Music" : "Spotify" }

    /// Avec `ask`, macOS affiche sa fenêtre la première fois et cet appel attend
    /// la réponse : ne jamais le faire sur le fil principal.
    func permission(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: rawValue)
        guard let address = target.aeDesc else { return -600 }
        // `address` pointe dans `target` : il doit vivre pendant tout l'appel.
        return withExtendedLifetime(target) {
            AEDeterminePermissionToAutomateTarget(
                address, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        }
    }

    /// Un ordre entouré de ses précautions : app fermée, réponse lente, erreur.
    func script(_ order: String) -> String {
        """
        if application "\(name)" is not running then return {}
        with timeout of 2 seconds
            tell application "\(name)"
                try
                    \(order)
                on error
                    return {}
                end try
            end tell
        end timeout
        """
    }

    /// Position et durée, chacune à part : pour un morceau en streaming, Musique ne
    /// donne pas toujours le morceau en cours, mais la position reste lisible.
    var positionScript: String {
        script("""
            set here to player position
            set total to 0
            try
                set total to duration of current track
            end try
            return {here, total}
            """)
    }

    func order(_ key: MediaKey) -> String {
        switch key {
        case .playPause: return "playpause"
        case .next: return "next track"
        // « back track » : comme la touche du clavier, revient d'abord au début du morceau.
        case .previous: return self == .music ? "back track" : "previous track"
        }
    }

    /// Position en secondes entières : la virgule décimale dépend de la langue du Mac.
    func seekOrder(_ seconds: Double) -> String { "set player position to \(Int(max(0, seconds).rounded()))" }

    /// Position et durée du morceau, en secondes. `known` : la durée annoncée.
    @MainActor
    func readPosition(length known: Double?) -> (position: Double, duration: Double)? {
        guard running, let answer = Self.run(positionScript), answer.numberOfItems == 2,
              let position = answer.atIndex(1)?.doubleValue else { return nil }
        // Spotify compte la durée en millisecondes.
        let read = answer.atIndex(2)?.doubleValue ?? 0
        let measured = self == .spotify ? read / 1000 : read
        let duration = measured > 0 ? measured : known ?? 0
        guard position.isFinite, duration.isFinite, duration > 0 else { return nil }
        return (position, duration)
    }

    @MainActor
    func send(_ order: String) {
        if running { _ = Self.run(script(order)) }
    }

    /// Sur le fil principal seulement : NSAppleScript l'exige.
    @MainActor
    static func run(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let answer: NSAppleEventDescriptor? = script.executeAndReturnError(&error)
        return error == nil ? answer : nil
    }
}
