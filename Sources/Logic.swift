import CoreGraphics
import Foundation

/// Place de l'encoche sur un écran, et taille de la fenêtre selon son état.
struct NotchGeometry: Equatable {
    /// Écran entier, en coordonnées globales (origine en bas à gauche).
    let screen: CGRect
    /// Taille de l'encoche, réelle ou simulée.
    let notch: CGSize
    /// Vrai si l'écran a une vraie encoche.
    let real: Bool

    static let virtualWidth: CGFloat = 190
    static let wing: CGFloat = 46                            // débord d'une activité, de chaque côté
    static let openArea = CGSize(width: 600, height: 176)    // panneau ouvert, sous l'encoche

    static func make(screen: CGRect, safeTop: CGFloat, leftArea: CGFloat?, rightArea: CGFloat?,
                     menuBar: CGFloat) -> NotchGeometry {
        if safeTop > 0, let left = leftArea, let right = rightArea, screen.width > left + right {
            let size = CGSize(width: screen.width - left - right, height: safeTop)
            return NotchGeometry(screen: screen, notch: size, real: true)
        }
        let size = CGSize(width: virtualWidth, height: max(24, menuBar))
        return NotchGeometry(screen: screen, notch: size, real: false)
    }

    /// Cadre d'une fenêtre de cette taille, collée en haut au centre de l'écran.
    func frame(_ size: CGSize) -> CGRect {
        CGRect(x: (screen.midX - size.width / 2).rounded(), y: screen.maxY - size.height,
               width: size.width, height: size.height)
    }

    var closedSize: CGSize { notch }
    var activitySize: CGSize { CGSize(width: notch.width + 2 * Self.wing, height: notch.height) }
    var openedSize: CGSize {
        CGSize(width: max(Self.openArea.width, notch.width + 2 * Self.wing),
               height: notch.height + Self.openArea.height)
    }
}

/// Les trois formes de l'encoche.
enum NotchState: Equatable { case closed, activity, open }

extension NotchGeometry {
    func size(for state: NotchState) -> CGSize {
        switch state {
        case .closed: return closedSize
        case .activity: return activitySize
        case .open: return openedSize
        }
    }
}

struct BatteryState: Equatable {
    var percent: Int
    var charging: Bool
    var plugged: Bool
}

/// Ce qui s'affiche de chaque côté de l'encoche fermée.
enum Activity: Equatable {
    case level(LevelNotice)
    case charge(BatteryState)
    case music
}

enum NotchRules {
    /// Du plus urgent au moins urgent : un réglage, le chargeur, la musique.
    static func activity(level: LevelNotice?, charge: BatteryState?, musicPlaying: Bool) -> Activity? {
        if let level = level { return .level(level) }
        if let charge = charge { return .charge(charge) }
        return musicPlaying ? .music : nil
    }

    static func state(open: Bool, activity: Activity?) -> NotchState {
        if open { return .open }
        return activity == nil ? .closed : .activity
    }

    /// Le chargeur vient d'être branché ou débranché (pas à la première lecture).
    static func plugChanged(from old: BatteryState?, to new: BatteryState) -> Bool {
        guard let old = old else { return false }
        return old.plugged != new.plugged
    }
}

/// Ce que Musique ou Spotify annoncent quand la lecture change.
struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String = ""
    var playing: Bool
    var source: String

    static let musicNotice = Notification.Name("com.apple.Music.playerInfo")
    static let spotifyNotice = Notification.Name("com.spotify.client.PlaybackStateChanged")

    /// nil quand la lecture est arrêtée ou que l'annonce est illisible.
    static func parse(_ info: [AnyHashable: Any], source: String) -> NowPlaying? {
        guard let state = info["Player State"] as? String, state != "Stopped",
              let title = info["Name"] as? String else { return nil }
        return NowPlaying(title: title, artist: info["Artist"] as? String ?? "",
                          album: info["Album"] as? String ?? "",
                          playing: state == "Playing", source: source)
    }

    /// Avec deux lecteurs ouverts : celui qui joue l'emporte, et un lecteur
    /// à l'arrêt n'efface pas le morceau de l'autre.
    static func merge(current: NowPlaying?, new: NowPlaying?, source: String) -> NowPlaying? {
        guard let new = new else { return current?.source == source ? nil : current }
        if new.playing || current == nil || current?.source == source { return new }
        return current
    }
}

/// Réglage annoncé par une autre app : c'est la prise prévue pour Rebord.
struct LevelNotice: Equatable {
    enum Kind: String { case volume, brightness, keyboard }
    let kind: Kind
    let value: Double

    static let name = Notification.Name("local.rebord.level")

    static func parse(_ info: [AnyHashable: Any]?) -> LevelNotice? {
        guard let info = info, let raw = info["kind"] as? String, let kind = Kind(rawValue: raw),
              let value = (info["value"] as? Double) ?? (info["value"] as? String).flatMap({ Double($0) }),
              value.isFinite else { return nil }
        return LevelNotice(kind: kind, value: min(1, max(0, value)))
    }

    /// Symbole système (SF Symbols) du réglage.
    var symbol: String {
        switch kind {
        case .volume:
            if value <= 0 { return "speaker.slash.fill" }
            if value < 0.34 { return "speaker.wave.1.fill" }
            if value < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness: return "sun.max.fill"
        case .keyboard: return "keyboard"
        }
    }
}

/// Les fichiers posés dans l'encoche (leurs emplacements, pas des copies).
enum Shelf {
    static let limit = 12

    /// Ajoute en tête, sans doublon (comparaison sur le chemin).
    static func adding(_ new: [URL], to current: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in new + current where seen.insert(url.standardizedFileURL.path).inserted {
            result.append(url)
        }
        return Array(result.prefix(limit))
    }
}
