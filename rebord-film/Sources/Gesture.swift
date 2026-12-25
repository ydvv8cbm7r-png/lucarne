/// Quel bord du trackpad est utilisé.
enum TrackpadEdge {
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
    var bottomEnabled = true
    var topEnabled = true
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
        guard let f = fingers.first else { state = .idle; return nil }
        guard fingers.count == 1 else { state = .ignored; return nil }

        switch state {
        case .idle:
            let side: TrackpadEdge? = f.x <= edgeWidth ? .left : (f.x >= 1 - edgeWidth ? .right : nil)
            let height = edgeWidth * Self.barRatio
            var bar: TrackpadEdge?
            if bottomEnabled && f.y <= height { bar = .bottom }
            if topEnabled && f.y >= 1 - height { bar = .top }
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

/// Transforme un déplacement continu en crans : un cran = une pression sur une flèche.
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
