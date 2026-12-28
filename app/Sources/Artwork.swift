import AppKit

/// Va chercher la pochette du morceau : d'abord dans Musique, sinon chez Apple.
@MainActor
final class ArtworkLoader {
    struct Found: @unchecked Sendable {
        /// Pour l'encoche et les réglages : une copie de taille raisonnable.
        let image: NSImage
        /// La même, prête pour le moteur graphique.
        let sheet: CGImage
        /// Telle qu'elle a été reçue, pour l'écran d'ambiance.
        let large: CGImage
        /// Les disques, déjà dessinés.
        let discs: [DiscArt.Kind: CGImage]
        let tint: RGB
        /// Le plus petit côté, en points d'image.
        let side: Int
        fileprivate let glance: [UInt8]

        init?(_ image: NSImage) {
            guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            large = picture
            side = min(picture.width, picture.height)
            self.image = side > 1100 ? Self.reduced(picture, to: 900) ?? image : image
            glance = Palette.pixels(of: picture)
            tint = Palette.accent(pixels: glance)
            let small = self.image.cgImage(forProposedRect: nil, context: nil, hints: nil) ?? picture, color = tint
            sheet = small
            discs = Dictionary(uniqueKeysWithValues: DiscArt.Kind.allCases.compactMap { kind in
                DiscArt.draw(kind, cover: small, tint: color).map { (kind, $0) }
            })
        }

        /// Décoder et réduire une grande image prend du temps : jamais sur le fil des animations.
        static func made(from image: NSImage) async -> Found? {
            let box = Box(image: image)
            return await Task.detached(priority: .userInitiated) { Found(box.image) }.value
        }

        private struct Box: @unchecked Sendable { let image: NSImage }

        private static func reduced(_ picture: CGImage, to side: Int) -> NSImage? {
            let scale = CGFloat(side) / CGFloat(min(picture.width, picture.height))
            let wide = Int(CGFloat(picture.width) * scale), tall = Int(CGFloat(picture.height) * scale)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: wide, height: tall))
            return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: wide, height: tall)) }
        }

        /// La même pochette, en plus ou moins grand.
        func resembles(_ other: Found) -> Bool {
            guard glance.count == other.glance.count, !glance.isEmpty else { return false }
            let gap = zip(glance, other.glance).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            return Double(gap) / Double(glance.count) < 22
        }
    }

    /// En dessous, elle serait floue étirée sur tout l'écran.
    static let sharp = 1000

    /// Musique a refusé à Lucarne le droit de lire la pochette.
    private(set) var refused = false
    private var direct = false
    private var memory: [String: Found] = [:]
    private var order: [String] = []

    static func key(_ track: NowPlaying) -> String {
        "\(track.source)|\(track.artist)|\(track.album)|\(track.title)"
    }

    func load(_ track: NowPlaying, online: Bool) async -> Found? {
        if let found = known(track) { return found }
        var image: NSImage?
        if online { image = await Self.kept(track) }     // déjà trouvée un autre jour : tout de suite
        if image == nil && track.source == "Musique" && Self.musicIsRunning {
            image = await fromMusic(title: track.title)
            if image == nil && online && !Task.isCancelled { image = await Self.fromStore(track) }
            if image == nil && !refused && !Task.isCancelled {
                // Au changement de morceau, Musique n'a pas toujours la pochette tout de suite.
                try? await Task.sleep(nanoseconds: 700_000_000)
                if !Task.isCancelled { image = await fromMusic(title: track.title) }
            }
        }
        if image == nil && track.source == "Spotify" && online { image = await fromSpotify(title: track.title) }
        if image == nil && track.source != "Musique" && online && !Task.isCancelled {
            image = await Self.fromStore(track)
        }
        guard let image = image, let found = await Found.made(from: image) else { return nil }
        remember(found, for: track)
        return found
    }

    /// La même pochette en plus grand, si celle du lecteur est petite.
    func enlarge(_ found: Found, for track: NowPlaying) async -> Found? {
        guard found.side < Self.sharp, let image = await Self.fromStore(track), let bigger = await Found.made(from: image),
              bigger.side > found.side, bigger.resembles(found) else { return nil }
        remember(bigger, for: track)
        return bigger
    }

    /// Déjà en mémoire : ce morceau, ou un autre du même album.
    func known(_ track: NowPlaying) -> Found? { memory[Self.key(track)] ?? Self.album(track).flatMap { memory[$0] } }

    private static func album(_ track: NowPlaying) -> String? {
        track.album.isEmpty || track.mainArtist.isEmpty ? nil : "\(track.source)|\(track.mainArtist)|\(track.album)"
    }

    /// Garde les douze dernières pochettes, pour ne pas les redemander.
    func remember(_ found: Found, for track: NowPlaying) {
        let key = Self.album(track) ?? Self.key(track)
        if memory[key] == nil { order.append(key) }
        memory[key] = found
        if order.count > 12 { memory[order.removeFirst()] = nil }
    }

    /// Le morceau en cours, si Musique joue déjà et que Lucarne a déjà le droit de demander.
    func currentTrack() async -> NowPlaying? {
        guard Self.musicIsRunning,
              await Task.detached(operation: { Player.music.permission(ask: false) }).value == noErr,
              let answer = Player.run("""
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
    private static var musicIsRunning: Bool { Player.music.running }

    private func fromMusic(title: String) async -> NSImage? {
        // La fenêtre d'autorisation attend la réponse : on patiente hors du fil principal.
        let status = await Task.detached(operation: { Player.music.permission(ask: true) }).value
        refused = status == Player.refused
        guard status == noErr, !Task.isCancelled else { return nil }
        if let found = await Task.detached(priority: .userInitiated, operation: { AppQuestion.musicCover() }).value {
            direct = true
            guard found.title == title else { return nil }
            return await Task.detached(priority: .userInitiated) { NSImage(data: found.data) }.value
        }
        // La question directe a déjà marché une fois : cette fois, c'est qu'il n'y a pas de pochette.
        guard !direct, !Task.isCancelled,
              let answer = Player.run("""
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

    /// La pochette rangée sur le Mac, sans rien demander à personne.
    private static func kept(_ track: NowPlaying) async -> NSImage? {
        guard let file = CoverShelf.file(for: track) else { return nil }
        return await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: file)).flatMap { NSImage(data: $0) } }.value
    }

    /// Envoie le titre, l'artiste et l'album à la recherche d'Apple, et rapporte la pochette.
    /// Elle est gardée sur le Mac : le même album n'est pas redemandé.
    static func fromStore(_ track: NowPlaying) async -> NSImage? {
        let shelf = CoverShelf.file(for: track)
        if let shelf = shelf, let kept = try? Data(contentsOf: shelf), let image = NSImage(data: kept) { return image }
        let country = Locale.current.region?.identifier.lowercased() ?? "fr"
        var second: URL?      // le bon morceau, mais sur un autre disque
        for search in StoreSearch.searches(title: track.title, artist: track.artist, main: track.mainArtist,
                                           album: track.album, country: country) {
            if Task.isCancelled { return nil }
            guard let (answer, _) = try? await URLSession.shared.data(from: search),
                  let match = StoreSearch.match(in: answer, title: track.title, artist: track.artist, album: track.album)
                    ?? StoreSearch.match(in: answer, title: track.title, artist: track.mainArtist, album: track.album) else { continue }
            guard match.exact else { second = second ?? match.address; continue }
            if let image = await fetch(match.address, keep: shelf) { return image }
        }
        guard let other = second else { return nil }
        return await fetch(other, keep: shelf)
    }

    private static func fetch(_ address: URL, keep shelf: URL?) async -> NSImage? {
        guard let (data, reply) = try? await URLSession.shared.data(from: address),
              (reply as? HTTPURLResponse)?.statusCode == 200, let image = NSImage(data: data) else { return nil }
        if let shelf = shelf { CoverShelf.keep(data, at: shelf) }
        return image
    }

    /// Spotify donne lui-même l'adresse de la pochette du morceau en cours.
    private func fromSpotify(title: String) async -> NSImage? {
        guard Player.spotify.running,
              await Task.detached(operation: { Player.spotify.permission(ask: true) }).value == noErr, !Task.isCancelled,
              let answer = Player.run(Player.spotify.script("return {name of current track, artwork url of current track}")),
              answer.numberOfItems == 2, answer.atIndex(1)?.stringValue == title,
              let text = answer.atIndex(2)?.stringValue, let address = URL(string: text), address.scheme == "https" else { return nil }
        return await Self.fetch(address, keep: nil)
    }
}

/// Les pochettes déjà trouvées chez Apple, gardées sur le Mac.
enum CoverShelf {
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("local.lucarne.app/Pochettes", isDirectory: true)

    static func file(for track: NowPlaying) -> URL? {
        let album = track.album.isEmpty ? track.title : track.album
        guard !track.mainArtist.isEmpty else { return nil }
        return folder?.appendingPathComponent(AlbumFilm.digest("\(track.mainArtist)|\(album)"))
    }

    static func keep(_ data: Data, at url: URL) {
        guard let folder = folder else { return }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        // Cent cinquante albums au plus : les plus anciens s'en vont.
        let kept = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard kept.count > 150 else { return }
        func age(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for old in kept.sorted(by: { age($0) < age($1) }).prefix(kept.count - 150) { try? files.removeItem(at: old) }
    }
}
