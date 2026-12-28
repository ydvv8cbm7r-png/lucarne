/// Quel bord du trackpad est utilisé.
enum TrackpadEdge: String, CaseIterable {
    case left, right, bottom, top
    /// En haut et en bas, on glisse de gauche à droite.
    var isHorizontal: Bool { self == .bottom || self == .top }
}

/// Un doigt posé, en coordonnées 0...1 (0,0 = coin en bas à gauche).
struct Finger {
    let id: Int32
    let x: Float
    let y: Float
}

/// Reconnaît un glissement à un doigt qui COMMENCE sur un bord :
/// vertical sur les côtés, horizontal en haut et en bas.
/// Aucune dépendance à macOS : ce fichier est testé seul.
struct EdgeGesture {
    var edgeWidth: Float = 0.05                  // bande de départ sur les côtés (réglable)
    var enabled = Set(TrackpadEdge.allCases)     // les bords qui servent à quelque chose
    static let barRatio: Float = 1.5             // le trackpad est moins haut que large
    static let maxDrift: Float = 0.15            // au-delà, ce n'est plus un côté
    static let barDrift: Float = 0.25            // au-delà, ce n'est plus le haut ou le bas
    static let startDistance: Float = 0.03       // évite les déclenchements par simple contact
    static let barStartDistance: Float = 0.04
    static let shape: Float = 0.625              // hauteur du trackpad / largeur

    private enum State {
        case idle
        case armed(side: TrackpadEdge?, bar: TrackpadEdge?, id: Int32, startX: Float, startY: Float)
        case sliding(edge: TrackpadEdge, id: Int32, last: Float)
        case ignored // jusqu'à ce que tous les doigts soient levés
    }
    private var state = State.idle

    var activeEdge: TrackpadEdge? {
        if case let .sliding(edge, _, _) = state { return edge }
        return nil
    }
    var isSliding: Bool { activeEdge != nil }

    mutating func reset() { state = .idle }

    /// Renvoie le déplacement le long du bord depuis l'image précédente, ou nil.
    mutating func update(_ fingers: [Finger]) -> (edge: TrackpadEdge, delta: Float)? {
        update(fingers.first, count: fingers.count)
    }

    /// `count` : le nombre de doigts posés.
    mutating func update(_ finger: Finger?, count: Int) -> (edge: TrackpadEdge, delta: Float)? {
        guard let f = finger else { state = .idle; return nil }
        guard count == 1 else { state = .ignored; return nil }

        switch state {
        case .idle:
            var side: TrackpadEdge? = f.x <= edgeWidth ? .left : (f.x >= 1 - edgeWidth ? .right : nil)
            if let found = side, !enabled.contains(found) { side = nil }
            let height = edgeWidth * Self.barRatio
            var bar: TrackpadEdge?
            if enabled.contains(.bottom) && f.y <= height { bar = .bottom }
            if enabled.contains(.top) && f.y >= 1 - height { bar = .top }
            if side == nil && bar == nil {
                state = .ignored
            } else {
                state = .armed(side: side, bar: bar, id: f.id, startX: f.x, startY: f.y)
            }
            return nil

        case let .armed(side, bar, id, startX, startY):
            guard id == f.id else { state = .ignored; return nil }
            let dx = f.x - startX
            let dy = f.y - startY
            // Distances comparables : le trackpad est moins haut que large.
            let horizontal = abs(dx)
            let vertical = abs(dy) * Self.shape

            // Dans un coin, c'est la direction du mouvement qui décide.
            if let side = side, Self.isNear(side, f), abs(dy) >= Self.startDistance,
               bar == nil || vertical >= horizontal {
                state = .sliding(edge: side, id: id, last: f.y)
                return nil
            }
            if let bar = bar, Self.isNear(bar, f), horizontal >= Self.barStartDistance,
               horizontal >= 1.5 * vertical {
                state = .sliding(edge: bar, id: id, last: f.x)
                return (bar, dx)
            }
            // Mouvement vertical depuis le haut ou le bas : on déplace simplement le curseur.
            if side == nil && vertical >= Self.barStartDistance && vertical > horizontal {
                state = .ignored
                return nil
            }
            let stillSide = side.map { Self.isNear($0, f) } ?? false
            let stillBar = bar.map { Self.isNear($0, f) } ?? false
            if !stillSide && !stillBar { state = .ignored }
            return nil

        case let .sliding(edge, id, last):
            guard id == f.id, Self.isNear(edge, f) else { state = .ignored; return nil }
            let position = edge.isHorizontal ? f.x : f.y
            state = .sliding(edge: edge, id: id, last: position)
            return (edge, position - last)

        case .ignored:
            return nil
        }
    }

    private static func isNear(_ edge: TrackpadEdge, _ f: Finger) -> Bool {
        switch edge {
        case .left: return f.x <= maxDrift
        case .right: return f.x >= 1 - maxDrift
        case .bottom: return f.y <= barDrift
        case .top: return f.y >= 1 - barDrift
        }
    }
}

/// Ce que l'app doit savoir d'une mesure du trackpad.
struct TouchNews {
    let finger: Finger?
    let edge: TrackpadEdge?      // le bord sur lequel un doigt glisse
    let delta: Float?            // de combien, depuis la mesure d'avant
}

/// Reconnaît les gestes là où les mesures arrivent : plus de cent par seconde, dès qu'un doigt touche le trackpad.
/// Déplacer la souris ou faire défiler une page ne regarde pas l'app : elle continue de dormir.
struct TouchGate {
    var gesture = EdgeGesture()
    /// Faux : Rebord est en pause.
    var active = true
    /// Le panneau est ouvert et dessine le doigt : il lui faut tout.
    var watched = false
    private var slid = false

    /// nil : rien qui la concerne.
    mutating func read(_ finger: Finger?, count: Int) -> TouchNews? {
        if !active { gesture.reset() }
        let move = active ? gesture.update(finger, count: count) : nil
        let edge = gesture.activeEdge
        defer { slid = edge != nil }
        // La fin d'un glissement compte aussi : c'est là que la dernière valeur s'écrit.
        guard edge != nil || slid || watched else { return nil }
        return TouchNews(finger: finger, edge: edge, delta: move?.delta)
    }
}

/// Transforme un déplacement continu en crans : un cran = une pression sur une flèche.
/// Un seul changement par glissement, une fois le doigt assez loin : on ne saute pas trois morceaux d'un coup.
struct OneShot {
    private var moved: Float = 0
    private var fired = false

    /// 1 vers la droite ou le haut, -1 dans l'autre sens, 0 tant qu'il ne se passe rien.
    mutating func add(_ delta: Float, reach: Float) -> Int {
        guard !fired else { return 0 }
        moved += delta
        guard abs(moved) >= reach else { return 0 }
        fired = true
        return moved > 0 ? 1 : -1
    }
}

struct StepCounter {
    private var rest: Float = 0

    /// Renvoie le nombre de crans franchis (négatif vers la gauche).
    mutating func add(_ delta: Float, step: Float) -> Int {
        rest += delta
        let steps = Int(rest / step)
        rest -= Float(steps) * step
        return steps
    }
}

/// Le bout de la course, à 0 ou à 100 % : on le sent sous le doigt, et la barre s'étire un peu.
struct EdgeStop {
    /// Ce que le doigt a poussé au-delà du bout : négatif en bas, positif en haut.
    private(set) var over: Float = 0

    /// Ajoute `delta` à `value` ; `hit` : on vient de toucher le bout.
    mutating func apply(_ value: Float, _ delta: Float) -> (value: Float, hit: Bool) {
        let wanted = value + delta
        let next = min(1, max(0, wanted))
        let beyond = wanted - next
        guard beyond != 0 else { over = 0; return (next, false) }
        let hit = over == 0
        over = (over > 0) == (beyond > 0) ? over + beyond : beyond
        return (next, hit)
    }

    /// L'étirement à l'écran, de -1 à 1 : il résiste de plus en plus.
    var stretch: Double {
        let pushed = Double(abs(over))
        return (over < 0 ? -1 : 1) * (1 - 1 / (1 + pushed * 3))
    }
}

/// Doigt lent : réglage fin. Doigt rapide : toute la course, comme avant.
struct FineTouch {
    static let finest: Float = 0.4       // part du mouvement gardée quand on va très doucement
    static let slow: Float = 0.12        // en trackpads par seconde
    static let fast: Float = 0.55
    private var speed: Float?

    /// La part du mouvement à garder. `elapsed` : secondes depuis l'image précédente.
    mutating func gain(_ delta: Float, elapsed: Float) -> Float {
        let now = abs(delta) / min(0.1, max(0.004, elapsed))
        // Moyenne courte : deux images du trackpad arrivent parfois presque ensemble.
        speed = speed.map { $0 + (now - $0) * 0.25 } ?? now
        let part = min(1, max(0, ((speed ?? now) - Self.slow) / (Self.fast - Self.slow)))
        return Self.finest + (1 - Self.finest) * part * part * (3 - 2 * part)
    }
}

/// Ce que règle un bord du trackpad.
enum EdgeAction: String, CaseIterable {
    case volume, brightness, keyboard, video, track, tabs, none

    static let usual: [TrackpadEdge: EdgeAction] = [.right: .volume, .left: .brightness, .top: .keyboard, .bottom: .video]

    /// Les choix enregistrés ; à défaut, ceux des versions d'avant (côtés inversés, bords coupés).
    static func restore(_ saved: [String: String]?, swapped: Bool, keyboard: Bool, video: Bool) -> [TrackpadEdge: EdgeAction] {
        var result = usual
        if let saved = saved {
            for edge in TrackpadEdge.allCases {
                if let action = saved[edge.rawValue].flatMap(EdgeAction.init(rawValue:)) { result[edge] = action }
            }
            return result
        }
        if swapped { result[.right] = .brightness; result[.left] = .volume }
        if !keyboard { result[.top] = EdgeAction.none }
        if !video { result[.bottom] = EdgeAction.none }
        return result
    }
}
