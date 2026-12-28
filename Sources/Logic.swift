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
    static let wing: CGFloat = 52                            // débord d'une activité, de chaque côté, évasement compris
    static let bannerHeight: CGFloat = 26                    // la bande qui descend sous l'encoche
    static let openArea = CGSize(width: 600, height: 176)    // panneau ouvert, sous l'encoche
    static let shadowRoom = CGSize(width: 48, height: 32)    // marge du panneau ouvert, pour son ombre
    static let peek = CGSize(width: 8, height: 3)            // l'encoche grossit sous la souris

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
    /// `banner` : la bande est descendue sous l'encoche fermée.
    func size(for state: NotchState, banner: Bool = false) -> CGSize {
        switch state {
        case .closed: return closedSize
        case .activity:
            guard banner else { return activitySize }
            return CGSize(width: activitySize.width, height: activitySize.height + Self.bannerHeight)
        case .open: return openedSize
        }
    }

    /// La fenêtre garde toujours cette taille : la redimensionner pendant une animation la
    /// faisait sauter. Elle a la place du panneau ouvert, de son élan et de son ombre ;
    /// sa partie transparente laisse passer les clics.
    var windowSize: CGSize {
        CGSize(width: openedSize.width + Self.shadowRoom.width, height: openedSize.height + Self.shadowRoom.height)
    }

    /// Place de la forme dans la fenêtre (origine en bas à gauche) : la zone qui réagit à la souris.
    func hotRect(for state: NotchState, banner: Bool = false) -> CGRect {
        let shape = size(for: state, banner: banner)
        return CGRect(x: (windowSize.width - shape.width) / 2, y: windowSize.height - shape.height,
                      width: shape.width, height: shape.height + 2)
    }
}

struct BatteryState: Equatable {
    var percent: Int
    var charging: Bool
    var plugged: Bool
}

/// Le réglage « Économie de batterie ».
enum PowerSaving: Int, CaseIterable, Identifiable {
    case auto = 0, always, never
    var id: Int { rawValue }
    var name: String { ["Automatique", "Toujours", "Jamais"][rawValue] }
}

/// Ce que Lucarne s'autorise selon la batterie. Les ouvertures et les alertes restent à pleine vitesse :
/// elles durent moins d'une seconde. Ce qui bouge en continu, lui, ralentit.
enum PowerPlan: Int, Comparable {
    case full = 0, saver, minimal
    static func < (a: PowerPlan, b: PowerPlan) -> Bool { a.rawValue < b.rawValue }

    static func current(_ setting: PowerSaving, battery: BatteryState?, lowPower: Bool) -> PowerPlan {
        if setting == .never { return .full }
        let away = battery.map { !$0.plugged } ?? false
        if lowPower || (away && (battery?.percent ?? 100) <= 20) { return .minimal }
        return away || setting == .always ? .saver : .full
    }

    /// Images par seconde des barres, du disque et de la lumière, encoche fermée. nil : la vitesse de l'écran.
    /// Chaque image fait recomposer l'écran par macOS : c'est ce nombre qui décide de la consommation.
    /// Des diviseurs de 60, sinon l'écran arrondit au-dessus (24 donnait 30).
    var barRate: Int? { [nil, 20, 15][rawValue] }
    /// L'écran d'ambiance : sa cadence, et la hauteur à laquelle il est calculé.
    var ambientRate: Int? { [nil, 30, 20][rawValue] }
    var ambientHeight: Int { [1000, 800, 600][rawValue] }
    /// Analyses du son : une sur combien.
    var soundStep: Int { [1, 3, 6][rawValue] }
    /// Secondes entre deux regards : plein écran, position du morceau, agenda.
    var fullScreenPause: Double { [1, 2.5, 5][rawValue] }
    var positionPause: Double { [3, 8, 15][rawValue] }
    var agendaPause: Double { [30, 60, 60][rawValue] }
}

/// Ce qui s'affiche de chaque côté de l'encoche fermée.
enum Activity: Equatable {
    case level(LevelNotice)
    case video(VideoNotice)
    case charge(BatteryState)
    /// Le son sort ailleurs : casque, enceinte, Mac.
    case sound(SoundOutput)
    /// Le minuteur vient de sonner ; sa durée, en secondes.
    case rung(Double)
    /// Un rendez-vous commence bientôt.
    case event(NextEvent)
    /// Le minuteur tourne (la pochette reste à gauche si la musique joue).
    case timer
    case music

    /// Ce qui mérite le contour lumineux autour de l'encoche.
    var isAlert: Bool {
        switch self {
        case .charge, .rung, .event: return true
        case .sound(let sound): return sound.charge?.level != nil
        default: return false
        }
    }
}

/// La bande qui descend sous l'encoche fermée, le temps de dire quelque chose.
enum Banner: Equatable {
    case song(title: String, artist: String)
    case note(title: String, detail: String)
    case video(current: Double, duration: Double)
}

enum NotchRules {
    /// Du plus urgent au moins urgent : un réglage ou la vidéo, le chargeur, le minuteur qui
    /// sonne, le rendez-vous qui approche, le minuteur qui tourne, la musique.
    static func activity(level: LevelNotice?, video: VideoNotice? = nil, charge: BatteryState?, sound: SoundOutput? = nil,
                         musicPlaying: Bool, rung: Double? = nil, event: NextEvent? = nil,
                         timing: Bool = false, hushed: Bool = false) -> Activity? {
        // En plein écran, rien ne dépasse de l'encoche.
        if hushed { return nil }
        if let level = level { return .level(level) }
        if let video = video { return .video(video) }
        if let charge = charge { return .charge(charge) }
        if let sound = sound { return .sound(sound) }
        if let rung = rung { return .rung(rung) }
        if let event = event { return .event(event) }
        if timing { return .timer }
        return musicPlaying ? .music : nil
    }

    /// La bande accompagne ce qui est à côté de l'encoche : la position dans la vidéo,
    /// ou le titre qui vient de changer.
    static func banner(for activity: Activity?, song: NowPlaying?) -> Banner? {
        switch activity {
        case .rung(let seconds)?:
            return .note(title: "C'est l'heure !", detail: Countdown.name(seconds))
        case .event(let event)?:
            return .note(title: event.title, detail: "")
        case .sound(let sound)?:
            return .note(title: sound.name, detail: sound.detail)
        case .video(let video)?:
            guard let current = video.current, let duration = video.duration, duration > 1 else { return nil }
            return .video(current: current, duration: duration)
        case .music?, .timer?:
            return song.map { .song(title: $0.title, artist: $0.artist) }
        default:
            return nil
        }
    }

    /// La batterie vient de passer sous un seuil d'alerte (chargeur débranché).
    static func lowCrossed(from old: BatteryState?, to new: BatteryState) -> Bool {
        guard let old = old, !new.plugged else { return false }
        return [20, 10].contains { old.percent > $0 && new.percent <= $0 }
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

/// Plein écran : ce que macOS dit des bureaux, et des fenêtres qui couvrent tout.
enum FullScreenRule {
    /// Type d'un bureau réservé à une app en plein écran (ou à deux, côte à côte).
    static let fullScreenSpace = 4

    /// nil quand la liste ne permet pas de savoir.
    static func spaceIsFullScreen(_ displays: [[String: Any]], display: String?) -> Bool? {
        let named = { (name: String?) in
            displays.first { ($0["Display Identifier"] as? String) == name && name != nil }
        }
        // « Main » : réglage « les écrans ont des bureaux distincts » désactivé.
        let mine = named(display) ?? named("Main") ?? (displays.count == 1 ? displays.first : nil)
        guard let current = mine?["Current Space"] as? [String: Any],
              let type = current["type"] as? Int else { return nil }
        return type == fullScreenSpace
    }

    /// La fenêtre couvre tout l'écran, bande de l'encoche comprise : un plein écran
    /// « maison » (certains lecteurs, jeux). Une fenêtre agrandie reste sous la barre des menus.
    static func covers(_ window: CGRect, screen: CGRect) -> Bool {
        window.minX <= screen.minX + 1 && window.minY <= screen.minY + 1
            && window.maxX >= screen.maxX - 1 && window.maxY >= screen.maxY - 1
    }

    /// Parmi ce que les apps demandent à macOS, y en a-t-il une (autre que nous) qui garde l'écran allumé ?
    static func held(_ list: [NSNumber: [[String: Any]]], except me: Int32) -> Bool {
        list.contains { owner, asks in
            owner.int32Value != me && asks.contains { ask in
                ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"].contains(ask["AssertType"] as? String ?? "")
                    && (ask["AssertLevel"] as? NSNumber)?.intValue != 0
            }
        }
    }
}

/// Un nombre d'une annonce, qu'il arrive en entier, à virgule ou en texte.
private func plainNumber(_ value: Any?) -> Double? {
    let found: Double?
    switch value {
    case let exact as Double: found = exact
    case let whole as Int: found = Double(whole)
    case let text as String: found = Double(text)
    default: found = nil
    }
    guard let number = found, number.isFinite else { return nil }
    return number
}

/// Ce que Musique ou Spotify annoncent quand la lecture change.
struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String = ""
    var playing: Bool
    var source: String
    /// Durée en secondes, quand l'annonce la donne (Musique et Spotify comptent en millisecondes).
    var length: Double? = nil

    static let musicNotice = Notification.Name("com.apple.Music.playerInfo")
    static let spotifyNotice = Notification.Name("com.spotify.client.PlaybackStateChanged")

    /// nil quand la lecture est arrêtée ou que l'annonce est illisible.
    static func parse(_ info: [AnyHashable: Any], source: String) -> NowPlaying? {
        guard let state = info["Player State"] as? String, state != "Stopped",
              let title = info["Name"] as? String else { return nil }
        let milliseconds = plainNumber(info["Total Time"]) ?? plainNumber(info["Duration"])
        return NowPlaying(title: title, artist: info["Artist"] as? String ?? "",
                          album: info["Album"] as? String ?? "",
                          playing: state == "Playing", source: source,
                          length: milliseconds.flatMap { $0 > 0 ? $0 / 1000 : nil })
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

/// Avance ou recul dans une vidéo, annoncé par Rebord.
struct VideoNotice: Equatable {
    let jumps: Int          // négatif : recul
    let current: Double?    // en secondes, quand Rebord a pu lire la barre de lecture
    let duration: Double?

    static let name = Notification.Name("local.rebord.video")

    static func parse(_ info: [AnyHashable: Any]?) -> VideoNotice? {
        guard let info = info, let jumps = plainNumber(info["jumps"]), abs(jumps) >= 1, abs(jumps) < 10_000
        else { return nil }
        let current = plainNumber(info["current"]), duration = plainNumber(info["duration"])
        let known = current != nil && (duration ?? 0) > 1
        return VideoNotice(jumps: Int(jumps), current: known ? min(duration!, max(0, current!)) : nil,
                           duration: known ? duration : nil)
    }

    var forward: Bool { jumps > 0 }
    var symbol: String { forward ? "goforward" : "gobackward" }
    /// « +15 s » quand la position est connue (YouTube : 5 s par saut), sinon le nombre de sauts.
    var amount: String {
        let sign = forward ? "+" : "−"
        return current == nil ? "\(sign)\(abs(jumps))" : "\(sign)\(abs(jumps) * 5) s"
    }
}

/// Où en est le morceau : la position lue une fois, puis avancée avec le temps.
struct Playback: Equatable {
    var position: Double
    var duration: Double
    var read: Double        // instant de la lecture de la position
    var playing: Bool

    func position(at time: Double) -> Double {
        min(duration, max(0, position + (playing ? max(0, time - read) : 0)))
    }

    /// Même position, à un autre instant : pour geler à la pause ou repartir.
    func moved(to time: Double, playing now: Bool) -> Playback {
        Playback(position: position(at: time), duration: duration, read: time, playing: now)
    }
}

/// « 1:05 » ou « 1:02:03 ».
func playClock(_ seconds: Double) -> String {
    let total = Int(max(0, seconds.isFinite ? seconds : 0))
    let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
    let tail = String(format: "%02d", rest)
    return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(tail)" : "\(minutes):\(tail)"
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

/// Les façons de montrer la pochette.
enum CoverStyle: String, CaseIterable, Identifiable {
    case turntable, vinyl, square

    var id: String { rawValue }
    var name: String {
        switch self {
        case .turntable: return "Tourne-disque"
        case .vinyl: return "Vinyle"
        case .square: return "Pochette"
        }
    }
    /// Le style d'après, pour changer d'un clic.
    var next: CoverStyle { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }
}

/// Les façons de dessiner le spectre du son.
enum SpectrumStyle: String, CaseIterable, Identifiable {
    case bars, pulse, wave, dots

    var id: String { rawValue }
    var name: String {
        switch self {
        case .bars: return "Barres"
        case .pulse: return "Pulsation"
        case .wave: return "Onde"
        case .dots: return "Points"
        }
    }
    var next: SpectrumStyle { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }
}

/// La rotation du disque : 33 tours, avec l'élan d'une vraie platine au départ et à l'arrêt.
struct Platter: Equatable {
    static let speed = 200.0       // degrés par seconde : 33 tours un tiers par minute
    static let inertia = 0.4       // constante de temps de l'élan, en secondes

    private(set) var spinning = false
    private var changed = 0.0      // instant du dernier départ ou arrêt
    private var startAngle = 0.0   // angle à cet instant
    private var startSpeed = 0.0   // vitesse à cet instant

    private var goal: Double { spinning ? Self.speed : 0 }

    func speed(at time: Double) -> Double {
        goal + (startSpeed - goal) * exp(-max(0, time - changed) / Self.inertia)
    }

    func angle(at time: Double) -> Double {
        let elapsed = max(0, time - changed)
        return startAngle + goal * elapsed
            + (startSpeed - goal) * Self.inertia * (1 - exp(-elapsed / Self.inertia))
    }

    mutating func set(spinning on: Bool, at time: Double) {
        guard on != spinning else { return }
        startAngle = angle(at: time).truncatingRemainder(dividingBy: 360)
        startSpeed = speed(at: time)
        changed = time
        spinning = on
    }
}

/// Ce que dit le journal du script de mise à jour (`maj.sh`).
enum UpdateLog {
    enum Step: Equatable { case working(String), upToDate, failed(String) }

    static func read(_ text: String) -> Step? {
        var step: Step?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("ETAPE ") { step = .working(String(line.dropFirst(6))) }
            else if line == "AJOUR" { step = .upToDate }
            else if line.hasPrefix("ECHEC ") { return .failed(String(line.dropFirst(6))) }
        }
        return step
    }
}

// MARK: La place des cartes

/// Les cartes du panneau ouvert se partagent toute sa largeur, selon celles qu'on garde.
/// Une largeur nulle : pas de carte.
struct PanelLayout: Equatable {
    var music: CGFloat = 0
    var middle: CGFloat = 0     // les fichiers, ou le miroir quand il est ouvert
    var side: CGFloat = 0       // l'agenda et le bouton du miroir

    static let gap: CGFloat = 10
    static let compactMusic: CGFloat = 216
    static let narrowSide: CGFloat = 132

    var isEmpty: Bool { music == 0 && middle == 0 && side == 0 }

    static func make(width: CGFloat, music: Bool, middle: Bool, agenda: Bool, mirror: Bool) -> PanelLayout {
        var plan = PanelLayout()
        if agenda || mirror {
            if !music && !middle {
                plan.side = width                           // tout est pour elle
            } else {
                // Sans musique, l'agenda récupère la place qu'elle prenait.
                plan.side = !music && agenda ? compactMusic : narrowSide
            }
        }
        let rest = max(0, width - (plan.side > 0 ? plan.side + gap : 0))
        if music { plan.music = middle ? compactMusic : rest }
        if middle { plan.middle = music ? rest - plan.music - gap : rest }
        return plan
    }
}

/// Dans combien de temps commence un rendez-vous.
enum AgendaText {
    static func soon(start: Date, end: Date, now: Date, calendar: Calendar = .current) -> String {
        if start <= now && now < end { return "En cours" }
        let minutes = max(1, Int((start.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "Dans \(minutes) min" }
        if calendar.isDate(start, inSameDayAs: now) {
            let rest = minutes % 60
            let spare = rest == 0 ? "" : String(format: " %02d", rest)
            return "Dans \(minutes / 60) h" + spare
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(start, inSameDayAs: tomorrow) { return "Demain" }
        return "Après-demain"
    }
}

/// Un rendez-vous de l'agenda.
struct NextEvent: Equatable {
    let title: String
    let start: Date
    let end: Date
    /// La réunion en ligne, quand le rendez-vous en contient l'adresse.
    var link: URL? = nil

    var key: String { "\(title)|\(start.timeIntervalSinceReferenceDate)" }

    /// « Rejoindre » apparaît un quart d'heure avant, et reste pendant la réunion.
    func joinable(at now: Date) -> Bool {
        link != nil && start.timeIntervalSince(now) <= 15 * 60 && now < end
    }
}

enum Reminder {
    static let ahead = 5.0 * 60

    /// Le premier rendez-vous qui commence dans les cinq minutes et n'a pas encore été annoncé.
    static func due(_ events: [NextEvent], now: Date, told: Set<String>) -> NextEvent? {
        events.first {
            let wait = $0.start.timeIntervalSince(now)
            return wait > 0 && wait <= ahead && !told.contains($0.key)
        }
    }

    static func minutes(to event: NextEvent, now: Date) -> Int {
        max(1, Int((event.start.timeIntervalSince(now) / 60).rounded(.up)))
    }
}

/// L'adresse d'une réunion en ligne, cherchée dans le lien, le lieu et les notes du rendez-vous.
enum MeetingLink {
    private static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                "webex.com", "whereby.com", "facetime.apple.com", "meet.jit.si"]

    static func find(_ texts: [String?]) -> URL? {
        for case let text? in texts {
            var rest = text[...]
            while let start = rest.range(of: "https://", options: .caseInsensitive) {
                let tail = rest[start.lowerBound...]
                let end = tail.firstIndex { $0.isWhitespace || "<>\"'()[]{}".contains($0) } ?? tail.endIndex
                let found = String(tail[..<end]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!"))
                // L'adresse doit appartenir au service, pas seulement contenir son nom.
                if let url = URL(string: found), let host = url.host?.lowercased(),
                   hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
                   url.user == nil, url.path.count > 1 { return url }
                rest = rest[end...]
            }
        }
        return nil
    }
}

/// Le minuteur : l'instant de la fin quand il tourne, le temps restant quand il est en pause.
struct Countdown: Equatable {
    private(set) var total: Double
    private(set) var end: Double?
    private(set) var rest: Double

    init(seconds: Double, at time: Double) {
        total = seconds
        rest = seconds
        end = time + seconds
    }

    /// Repris là où il en était, après un redémarrage de l'app.
    init?(total: Double, end: Double?, rest: Double, at time: Double) {
        guard total > 0, total.isFinite, rest.isFinite, (end ?? 0).isFinite else { return nil }
        if let end = end { guard end > time, end - time <= total + 1 else { return nil } }
        else { guard rest > 0, rest <= total else { return nil } }
        self.total = total
        self.end = end
        self.rest = rest
    }

    var running: Bool { end != nil }

    func left(at time: Double) -> Double { max(0, end.map { $0 - time } ?? rest) }

    /// La part qui reste, de 1 à 0.
    func fraction(at time: Double) -> Double { total > 0 ? min(1, left(at: time) / total) : 0 }

    func done(at time: Double) -> Bool { running && left(at: time) <= 0 }

    mutating func toggle(at time: Double) {
        if running {
            rest = left(at: time)
            end = nil
        } else {
            end = time + rest
        }
    }

    mutating func add(_ seconds: Double, at time: Double) {
        let left = self.left(at: time) + seconds
        total = max(total, left)
        if running { end = time + left } else { rest = left }
    }

    /// « 4:59 » : la dernière seconde s'affiche jusqu'au bout.
    func text(at time: Double) -> String { playClock(left(at: time).rounded(.up)) }

    /// « 25 min » ou « 45 s ».
    static func name(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(seconds.rounded())) s" : "\(Int((seconds / 60).rounded())) min"
    }
}

/// Un balayage à deux doigts sur l'encoche : un seul ordre par geste.
struct SwipeReader {
    enum Move: Equatable { case left, right, up, down }

    static let distance = 45.0
    private var x = 0.0, y = 0.0
    private var spent = false

    mutating func begin() { self = SwipeReader() }

    /// Le déplacement des doigts : vers la droite et vers le bas, positifs.
    mutating func add(_ dx: Double, _ dy: Double) -> Move? {
        guard !spent else { return nil }
        x += dx
        y += dy
        // Un geste en diagonale ne veut rien dire : il faut une direction nette.
        if abs(x) >= Self.distance && abs(x) > 1.6 * abs(y) {
            spent = true
            return x < 0 ? .left : .right
        }
        if abs(y) >= Self.distance && abs(y) > 1.6 * abs(x) {
            spent = true
            return y < 0 ? .up : .down
        }
        return nil
    }
}

/// Ce que montre l'encoche, d'un seul coup d'œil.
struct Choice: Equatable {
    var music = true, wings = true, halo = true, titles = true
    var files = true, agenda = true, mirror = true, timer = true
}

/// Des réglages tout prêts.
enum Mood: String, CaseIterable, Identifiable {
    case all, music, work, quiet

    var id: String { rawValue }
    var name: String {
        switch self {
        case .all: return "Tout"
        case .music: return "Musique"
        case .work: return "Travail"
        case .quiet: return "Discret"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "sparkles"
        case .music: return "music.note"
        case .work: return "briefcase.fill"
        case .quiet: return "moon.fill"
        }
    }
    var note: String {
        switch self {
        case .all: return "Toutes les cartes et toutes les animations"
        case .music: return "Le grand lecteur, le halo et le spectre, rien d'autre"
        case .work: return "Fichiers, rendez-vous, miroir et minuteur"
        case .quiet: return "Tout reste dans l'encoche ouverte, rien autour"
        }
    }
    var choice: Choice {
        switch self {
        case .all: return Choice()
        case .music: return Choice(files: false, agenda: false, mirror: false, timer: false)
        case .work: return Choice(music: false, wings: false, halo: false, titles: false)
        case .quiet: return Choice(wings: false, halo: false, titles: false)
        }
    }
}

extension NowPlaying {
    /// L'artiste sans ses invités, pour reconnaître un album d'un morceau à l'autre.
    var mainArtist: String {
        var name = artist
        for mark in [" feat", " ft.", ", ", " & ", " (feat"] {
            if let cut = name.range(of: mark, options: .caseInsensitive) { name = String(name[..<cut.lowerBound]) }
        }
        return name.trimmingCharacters(in: .whitespaces)
    }
}

/// À quel point les pochettes bougent.
enum AmbientMotion: Int, CaseIterable, Identifiable {
    case still = 0, calm, alive, strong
    var id: Int { rawValue }
    var name: String { ["Aucun", "Calme", "Vivant", "Intense"][rawValue] }
    var force: Float { [0, 0.5, 1, 1.5][rawValue] }
}

/// Les trois dessins de l'écran d'ambiance.
enum AmbientStyle: String, CaseIterable, Identifiable {
    case stretched, framed, colors

    var id: String { rawValue }
    var name: String {
        switch self {
        case .stretched: return "Étirée"
        case .framed: return "Encadrée"
        case .colors: return "Couleurs"
        }
    }
    var symbol: String {
        switch self {
        case .stretched: return "arrow.left.and.right.square.fill"
        case .framed: return "photo.fill"
        case .colors: return "paintpalette.fill"
        }
    }
    /// Pour passer de l'un à l'autre en fondu.
    var weights: SIMD4<Float> {
        switch self {
        case .stretched: return SIMD4(1, 0, 0, 0)
        case .framed: return SIMD4(0, 1, 0, 0)
        case .colors: return SIMD4(0, 0, 1, 0)
        }
    }
}

/// L'heure derrière le sujet de la pochette, tant qu'elle reste lisible.
enum ClockDepth {
    /// Un sujet minuscule, ou qui prend toute l'image, ne donne aucun relief.
    static func useful(_ mask: [UInt8]) -> Bool {
        guard !mask.isEmpty else { return false }
        let part = Double(mask.reduce(0) { $0 + ($1 > 127 ? 1 : 0) }) / Double(mask.count)
        return part > 0.03 && part < 0.85
    }

    /// Un découpage auquel se fier : une personne, ou un seul objet plein. Sinon, des morceaux au hasard
    /// passeraient devant l'heure.
    static func trusted(_ mask: [UInt8], side: Int, pieces: Int, people: Float) -> Bool {
        guard useful(mask) else { return false }
        if people > 0.6 { return pieces <= 3 }
        guard pieces == 1 else { return false }
        var count = 0, unsure = 0, left = side, right = 0, top = side, low = 0
        for i in mask.indices where mask[i] > 40 {
            if mask[i] < 215 { unsure += 1 }
            count += 1
            left = min(left, i % side); right = max(right, i % side); top = min(top, i / side); low = max(low, i / side)
        }
        let box = (right - left + 1) * (low - top + 1)
        return Double(count) > 0.5 * Double(box) && Double(unsure) < 0.15 * Double(count)
    }

    /// Le découpage net et le même, élargi puis adouci, côte à côte pour la carte graphique.
    static func layers(_ mask: [UInt8], side: Int) -> [UInt8] {
        let reach = max(1, side / 18)
        // Deux moyennes glissantes par sens, à partir d'un sujet un peu grossi.
        var soft = mask.map { Float($0) / 255 }
        for pass in 0..<4 {
            let across = pass % 2 == 0
            var next = soft
            for line in 0..<side {
                func at(_ i: Int) -> Int { let j = min(side - 1, max(0, i)); return across ? line * side + j : j * side + line }
                var sum: Float = 0
                for i in -reach...reach { sum += soft[at(i)] }
                for i in 0..<side {
                    next[at(i)] = sum / Float(2 * reach + 1)
                    sum += soft[at(i + reach + 1)] - soft[at(i - reach)]
                }
            }
            soft = next
        }
        var result = [UInt8](repeating: 0, count: mask.count * 2)
        for i in mask.indices {
            result[2 * i] = mask[i]
            result[2 * i + 1] = UInt8(min(1, soft[i] * 1.8) * 255)
        }
        return result
    }

    /// `clock` : la place de l'heure, en parts de la hauteur d'écran (x compté depuis le milieu).
    static func behind(_ mask: [UInt8], side: Int, clock: CGRect) -> Bool {
        guard side > 0, mask.count == side * side else { return false }
        // Les chiffres occupent le milieu de leur cadre.
        let digits = CGRect(x: clock.minX + clock.width * 0.17, y: clock.minY + clock.height * 0.2,
                            width: clock.width * 0.66, height: clock.height * 0.7)
        var hidden = 0, total = 0
        for y in 0..<side {
            let v = (CGFloat(y) + 0.5) / CGFloat(side)
            guard v >= digits.minY, v <= digits.maxY else { continue }
            for x in 0..<side {
                let u = (CGFloat(x) + 0.5) / CGFloat(side) - 0.5
                guard u >= digits.minX, u <= digits.maxX else { continue }
                total += 1
                if mask[y * side + x] > 127 { hidden += 1 }
            }
        }
        return total > 0 && Double(hidden) / Double(total) < 0.4
    }
}

/// Reconnaître ce qui est copié.
enum Clip {
    /// Marques posées par les gestionnaires de mots de passe et les apps prudentes.
    static func secret(_ kinds: [String]) -> Bool {
        kinds.contains { ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
                          "com.agilebits.onepassword", "com.apple.is-sensitive", "de.petermaurer.TransientPasteboardType"].contains($0) }
    }

    static func line(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).prefix(40).joined(separator: " ")
        return String(words.prefix(160))
    }

    static func link(_ text: String) -> URL? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.contains(where: { $0.isWhitespace }), let url = URL(string: clean),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    /// « #1E90FF » ou « 1E90FF » avec son dièse seulement.
    static func color(_ text: String) -> RGB? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.hasPrefix("#"), clean.count == 7, let code = Int(clean.dropFirst(), radix: 16) else { return nil }
        return RGB(r: Double(code >> 16 & 255) / 255, g: Double(code >> 8 & 255) / 255, b: Double(code & 255) / 255)
    }
}

/// La sortie du son qui vient de changer : des AirPods qui se connectent, une enceinte, un écran.
struct SoundOutput: Equatable {
    enum Link { case builtIn, bluetooth, airPlay, screen, usb, other }
    let name: String
    let link: Link
    /// Sa batterie, dès que macOS la connaît.
    var charge: AccessoryCharge? = nil

    var symbol: String {
        let low = name.lowercased()
        if low.contains("airpods pro") { return "airpodspro" }
        if low.contains("airpods max") { return "airpodsmax" }
        if low.contains("airpods") { return "airpods" }
        if low.contains("beats") { return "beats.headphones" }
        if low.contains("homepod") { return "homepod.fill" }
        switch link {
        case .builtIn: return low.contains("casque") || low.contains("headphone") || low.contains("écouteur") ? "headphones" : "laptopcomputer"
        case .bluetooth: return "headphones"
        case .airPlay: return "airplayaudio"
        case .screen: return "tv"
        case .usb, .other: return "hifispeaker.fill"
        }
    }

    var detail: String {
        if link == .builtIn { return "" }
        return charge?.detail ?? "Connecté"
    }
}

/// La batterie d'écouteurs ou d'un casque, en pour cent.
struct AccessoryCharge: Equatable {
    var left: Int? = nil
    var right: Int? = nil
    var single: Int? = nil
    var box: Int? = nil        // le boîtier

    /// Le chiffre qui compte : l'écouteur le plus vide.
    var level: Int? { [left, right].compactMap { $0 }.min() ?? single }

    /// Le plus utile à dire de plus, en court.
    var detail: String? {
        if let left = left, let right = right, abs(left - right) >= 10 { return "G \(left) %  D \(right) %" }
        return box.map { "Boîtier \($0) %" }
    }

    /// Tout ce qu'on sait, pour l'info-bulle.
    var full: String {
        let parts: [(String, Int?)] = [("gauche", left), ("droite", right), ("batterie", single), ("boîtier", box)]
        return parts.compactMap { name, value in value.map { "\(name) \($0) %" } }.joined(separator: ", ")
    }

    /// Le son et le Bluetooth n'écrivent pas toujours le nom pareil : apostrophe droite ou courbe, espaces…
    static func same(_ a: String?, _ b: String) -> Bool {
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{A0}", with: " ")
                .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .split(separator: " ").joined(separator: " ")
        }
        guard let a = a, !a.isEmpty else { return false }
        return plain(a) == plain(b)
    }

    /// D'après la liste des batteries d'accessoires de macOS : une entrée par écouteur, une pour le boîtier.
    static func read(power list: [[String: Any]], named name: String) -> AccessoryCharge? {
        var made = AccessoryCharge()
        for one in list where same(one["Name"] as? String, name) {
            guard let now = plainNumber(one["Current Capacity"]), let full = plainNumber(one["Max Capacity"]), full > 0 else { continue }
            let percent = min(100, max(0, Int((now * 100 / full).rounded())))
            switch (one["Part Identifier"] as? String)?.lowercased() {
            case "left": made.left = percent
            case "right": made.right = percent
            case "case": made.box = percent
            default: made.single = percent
            }
        }
        return made == AccessoryCharge() ? nil : made
    }

    /// D'après le rapport Bluetooth de macOS (« system_profiler SPBluetoothDataType -json »).
    static func read(profile data: Data, named name: String) -> AccessoryCharge? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let parts = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for device in parts.flatMap({ $0["device_connected"] as? [[String: Any]] ?? [] }) {
            for (title, found) in device where same(title, name) {
                guard let facts = found as? [String: Any] else { continue }
                func percent(_ key: String) -> Int? {
                    let digits = (facts[key] as? String).map { $0.filter(\.isNumber) } ?? (facts[key] as? Int).map(String.init)
                    return digits.flatMap { Int($0) }.map { min(100, $0) }
                }
                let made = AccessoryCharge(left: percent("device_batteryLevelLeft"), right: percent("device_batteryLevelRight"),
                                           single: percent("device_batteryLevelMain"), box: percent("device_batteryLevelCase"))
                return made == AccessoryCharge() ? nil : made
            }
        }
        return nil
    }
}
