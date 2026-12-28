import AVFoundation
import CryptoKit

/// Une vidéo en boucle, sans le son, choisie pour un album.
@MainActor
final class AlbumFilm {
    let url: URL
    private(set) var started = false      // une première image est sortie
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private var outputs: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]

    init(_ url: URL) {
        self.url = url
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    }

    func play() { player.play() }
    func pause() { player.pause() }

    /// L'image du moment, si elle a changé depuis la dernière fois.
    func next() -> CVPixelBuffer? {
        guard let item = player.currentItem else { return nil }
        // La boucle enchaîne plusieurs copies de la vidéo : chacune a sa sortie.
        let output = outputs[ObjectIdentifier(item)] ?? {
            let made = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            item.add(made)
            outputs[ObjectIdentifier(item)] = made
            return made
        }()
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time) else { return nil }
        let frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        if frame != nil { started = true }
        return frame
    }

    // MARK: Où elles sont rangées

    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Lucarne/Vidéos", isDirectory: true)

    /// Le même nom pour tous les morceaux d'un album.
    static func name(_ track: NowPlaying) -> String {
        let album = track.album.isEmpty ? track.title : track.album
        return digest("\(track.mainArtist)|\(album)")
    }

    nonisolated static func digest(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.lowercased().utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func find(_ track: NowPlaying) -> URL? {
        let start = name(track) + "."
        let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return found?.first { $0.lastPathComponent.hasPrefix(start) }
    }

    static func remove(for track: NowPlaying) {
        while let old = find(track), (try? FileManager.default.removeItem(at: old)) != nil {}
    }

    /// Copie la vidéo : l'original peut ensuite bouger ou disparaître.
    static func keep(_ source: URL, for track: NowPlaying) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fresh = folder.appendingPathComponent("copie-" + UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: fresh)
        remove(for: track)
        try FileManager.default.moveItem(at: fresh, to: folder.appendingPathComponent(name(track) + "." + source.pathExtension.lowercased()))
    }
}
