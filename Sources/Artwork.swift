import AppKit
import CoreServices

/// Le droit de Lucarne à interroger Musique.
enum MusicPermission {
    static let refused: OSStatus = -1743

    /// Avec `ask`, macOS affiche sa fenêtre la première fois et cet appel attend
    /// la réponse : ne jamais le faire sur le fil principal.
    static func status(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Music")
        guard let address = target.aeDesc else { return -600 }
        return AEDeterminePermissionToAutomateTarget(
            address, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }
}

/// Va chercher la pochette du morceau : d'abord dans Musique, sinon chez Apple.
@MainActor
final class ArtworkLoader {
    struct Found {
        let image: NSImage
        let tint: RGB

        init?(_ image: NSImage) {
            guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            self.image = image
            tint = Palette.accent(pixels: Palette.pixels(of: picture))
        }
    }

    /// Musique a refusé à Lucarne le droit de lire la pochette.
    private(set) var refused = false
    private var memory: [String: Found] = [:]
    private var order: [String] = []

    static func key(_ track: NowPlaying) -> String {
        "\(track.source)|\(track.artist)|\(track.album)|\(track.title)"
    }

    func load(_ track: NowPlaying, online: Bool) async -> Found? {
        let key = Self.key(track)
        if let found = memory[key] { return found }
        var image: NSImage?
        if track.source == "Musique" && Self.musicIsRunning {
            image = await fromMusic(title: track.title)
            if image == nil && !refused {
                // Au changement de morceau, Musique n'a pas toujours la pochette tout de suite.
                try? await Task.sleep(nanoseconds: 900_000_000)
                if !Task.isCancelled { image = await fromMusic(title: track.title) }
            }
        }
        if image == nil && online && !Task.isCancelled {
            image = await Self.fromStore(track)
        }
        guard let image = image, let found = Found(image) else { return nil }
        remember(found, for: track)
        return found
    }

    /// Garde les vingt dernières pochettes, pour ne pas les redemander.
    func remember(_ found: Found, for track: NowPlaying) {
        let key = Self.key(track)
        if memory[key] == nil { order.append(key) }
        memory[key] = found
        if order.count > 20 { memory[order.removeFirst()] = nil }
    }

    /// Le morceau en cours, si Musique joue déjà et que Lucarne a déjà le droit de demander.
    func currentTrack() async -> NowPlaying? {
        guard Self.musicIsRunning,
              await Task.detached(operation: { MusicPermission.status(ask: false) }).value == noErr,
              let answer = Self.run("""
                  if application "Music" is not running then return {}
                  with timeout of 3 seconds
                      tell application "Music"
                          try
                              if player state is stopped then return {}
                              set piste to current track
                              return {name of piste, artist of piste, album of piste, player state is playing}
                          on error
                              return {}
                          end try
                      end tell
                  end timeout
                  """),
              answer.numberOfItems == 4, let title = answer.atIndex(1)?.stringValue else { return nil }
        return NowPlaying(title: title, artist: answer.atIndex(2)?.stringValue ?? "",
                          album: answer.atIndex(3)?.stringValue ?? "",
                          playing: answer.atIndex(4)?.booleanValue ?? false, source: "Musique")
    }

    /// Ne jamais envoyer d'ordre à une app fermée : macOS l'ouvrirait.
    private static var musicIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
    }

    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        let answer: NSAppleEventDescriptor? = script.executeAndReturnError(&error)
        return error == nil ? answer : nil
    }

    private func fromMusic(title: String) async -> NSImage? {
        // La fenêtre d'autorisation attend la réponse : on patiente hors du fil principal.
        let status = await Task.detached(operation: { MusicPermission.status(ask: true) }).value
        refused = status == MusicPermission.refused
        guard status == noErr, !Task.isCancelled,
              let answer = Self.run("""
                  if application "Music" is not running then return {}
                  with timeout of 3 seconds
                      tell application "Music"
                          try
                              set piste to current track
                              return {name of piste, raw data of artwork 1 of piste}
                          on error
                              return {}
                          end try
                      end tell
                  end timeout
                  """),
              answer.numberOfItems == 2, answer.atIndex(1)?.stringValue == title,
              let data = answer.atIndex(2)?.data, !data.isEmpty else { return nil }
        return NSImage(data: data)
    }

    /// Envoie le titre et l'artiste à la recherche d'Apple, et rapporte la pochette.
    static func fromStore(_ track: NowPlaying) async -> NSImage? {
        let country = Locale.current.region?.identifier.lowercased() ?? "fr"
        guard let search = StoreSearch.url(title: track.title, artist: track.artist, country: country),
              let (answer, _) = try? await URLSession.shared.data(from: search),
              let address = StoreSearch.artwork(in: answer, title: track.title, artist: track.artist,
                                                album: track.album),
              let (data, _) = try? await URLSession.shared.data(from: address) else { return nil }
        return NSImage(data: data)
    }
}
