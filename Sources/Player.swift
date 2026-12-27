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
            set mixed to 0
            try
                if \(shuffleWord) then set mixed to 1
            end try
            return {here, total, mixed}
            """)
    }

    private var shuffleWord: String { self == .music ? "shuffle enabled" : "shuffling" }

    func shuffleOrder(_ on: Bool) -> String { "set \(shuffleWord) to \(on)" }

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
    func readPosition(length known: Double?) -> (position: Double, duration: Double, shuffled: Bool)? {
        guard running, let answer = Self.run(positionScript), answer.numberOfItems == 3,
              let position = answer.atIndex(1)?.doubleValue else { return nil }
        // Spotify compte la durée en millisecondes.
        let read = answer.atIndex(2)?.doubleValue ?? 0
        let measured = self == .spotify ? read / 1000 : read
        let duration = measured > 0 ? measured : known ?? 0
        guard position.isFinite, duration.isFinite, duration > 0 else { return nil }
        return (position, duration, answer.atIndex(3)?.int32Value == 1)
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

/// Une question posée directement à une app, sans passer par un script : contrairement à lui,
/// elle peut attendre la réponse loin du fil des animations.
enum AppQuestion {
    static func code(_ text: String) -> OSType { text.utf8.reduce(0) { $0 << 8 + OSType($1) } }

    /// « telle propriété de tel objet » ; sans objet, celle de l'app.
    static func property(_ name: String, of object: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor? {
        specifier("prop", "prop", NSAppleEventDescriptor(typeCode: code(name)), object)
    }

    /// « le premier de tel genre dans tel objet ».
    static func first(_ kind: String, of object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        specifier(kind, "indx", NSAppleEventDescriptor(int32: 1), object)
    }

    private static func specifier(_ want: String, _ form: String, _ data: NSAppleEventDescriptor,
                                  _ object: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let made = NSAppleEventDescriptor.record()
        made.setDescriptor(NSAppleEventDescriptor(typeCode: code(want)), forKeyword: code("want"))
        made.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        made.setDescriptor(data, forKeyword: code("seld"))
        made.setDescriptor(object, forKeyword: code("from"))
        return made.coerce(toDescriptorType: code("obj "))
    }

    /// L'app doit être ouverte et l'autorisation déjà donnée. Ne jamais appeler sur le fil principal.
    static func ask(_ bundle: String, _ object: NSAppleEventDescriptor?) -> NSAppleEventDescriptor? {
        guard let object = object else { return nil }
        let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("getd"),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundle),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(object, forKeyword: code("----"))
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 3),
              (reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0) == 0 else { return nil }
        return reply.paramDescriptor(forKeyword: code("----"))
    }

    /// Le titre du morceau en cours dans Musique, et les données de sa pochette.
    static func musicCover() -> (title: String, data: Data)? {
        let music = Player.music.rawValue
        guard Player.music.running, let track = property("pTrk"),
              let art = first("cArt", of: track),
              let data = ask(music, property("pRaw", of: art))?.data, data.count > 100,
              // Le titre après l'image : si le morceau a changé entre-temps, on le voit.
              let title = ask(music, property("pnam", of: track))?.stringValue else { return nil }
        return (title, data)
    }
}
