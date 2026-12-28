import Foundation

/// Les annonces des autres apps : lecteurs de musique, et Rebord.
/// « deliverImmediately » : livrées même quand Lucarne n'est pas au premier plan,
/// ce qui est son cas presque tout le temps.
@MainActor
final class Notices: NSObject {
    var music: (NowPlaying?, String) -> Void = { _, _ in }
    var level: (LevelNotice) -> Void = { _ in }
    var video: (VideoNotice) -> Void = { _ in }

    func start() {
        let watched: [(Notification.Name, Selector)] = [
            (NowPlaying.musicNotice, #selector(musicChanged(_:))),
            (NowPlaying.spotifyNotice, #selector(spotifyChanged(_:))),
            (LevelNotice.name, #selector(levelChanged(_:))),
            (VideoNotice.name, #selector(videoChanged(_:))),
        ]
        for (name, action) in watched {
            DistributedNotificationCenter.default().addObserver(
                self, selector: action, name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
    }

    @objc private func musicChanged(_ note: Notification) { track(note, "Musique") }

    @objc private func spotifyChanged(_ note: Notification) { track(note, "Spotify") }

    private func track(_ note: Notification, _ source: String) {
        music(NowPlaying.parse(note.userInfo ?? [:], source: source), source)
    }

    @objc private func levelChanged(_ note: Notification) {
        if let found = LevelNotice.parse(note.userInfo) { level(found) }
    }

    @objc private func videoChanged(_ note: Notification) {
        if let found = VideoNotice.parse(note.userInfo) { video(found) }
    }
}
