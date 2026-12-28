import SwiftUI

/// Position du doigt en direct, pour le dessin du panneau.
final class LiveTouch: ObservableObject {
    @Published var finger: CGPoint? = nil      // 0...1, origine en bas à gauche
    @Published var edge: TrackpadEdge? = nil
    @Published var panelOpen = false
}

/// Dessin du trackpad : montre les bords et anime un exemple, ou suit ton doigt.
struct TrackpadArt: View {
    @ObservedObject var live: LiveTouch
    let edgeWidth: Double
    let actions: [TrackpadEdge: EdgeAction]
    /// Le bord en cours de réglage : l'exemple ne montre que lui.
    var selected: TrackpadEdge? = nil
    var select: (TrackpadEdge) -> Void = { _ in }

    private static let width: CGFloat = 264
    private static let height: CGFloat = 162

    /// Un instant de l'exemple animé.
    private struct Demo {
        let edge: TrackpadEdge
        let finger: CGPoint
    }

    var body: some View {
        TimelineView(.animation(paused: !live.panelOpen)) { timeline in
            picture(demo(at: timeline.date))
        }
    }

    private func demo(at date: Date) -> Demo {
        var edges = [TrackpadEdge.right, .left, .top, .bottom].filter { on($0) }
        if let selected = selected { edges = [selected] }
        if edges.isEmpty { edges = [.right] }
        let time = date.timeIntervalSinceReferenceDate / 2.6
        let edge = edges[Int(time.truncatingRemainder(dividingBy: Double(edges.count)))]
        // Aller-retour fluide : 0, puis 1, puis 0.
        let wave = (1 - cos(time.truncatingRemainder(dividingBy: 1) * 2 * Double.pi)) / 2
        let along = CGFloat(0.22 + 0.56 * wave)
        let inset = CGFloat(edgeWidth) / 2 + 0.02
        switch edge {
        case .left: return Demo(edge: edge, finger: CGPoint(x: inset, y: along))
        case .right: return Demo(edge: edge, finger: CGPoint(x: 1 - inset, y: along))
        case .bottom: return Demo(edge: edge, finger: CGPoint(x: along, y: inset * 1.5))
        case .top: return Demo(edge: edge, finger: CGPoint(x: along, y: 1 - inset * 1.5))
        }
    }

    private func picture(_ demo: Demo) -> some View {
        let finger = live.finger ?? demo.finger
        let active: TrackpadEdge? = live.finger == nil ? demo.edge : live.edge
        return VStack(spacing: 8) {
            ZStack {
                pad
                ForEach(TrackpadEdge.allCases, id: \.self) { edge in band(edge, active: active == edge) }
                icons(active: active)
                dot.position(x: finger.x * Self.width, y: (1 - finger.y) * Self.height)
                    .opacity(active.map(on) == false ? 0.35 : 1)
                    .allowsHitTesting(false)
                ForEach(TrackpadEdge.allCases, id: \.self) { edge in zone(edge) }
            }
            .frame(width: Self.width, height: Self.height)

            Text(caption(active))
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: Self.width + 24, height: 30)
        }
    }

    private var pad: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [Color.primary.opacity(0.05), Color.primary.opacity(0.13)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.18), lineWidth: 1))
    }

    private func action(_ edge: TrackpadEdge) -> EdgeAction { actions[edge] ?? EdgeAction.none }
    private func on(_ edge: TrackpadEdge) -> Bool { action(edge) != EdgeAction.none }

    /// La partie du dessin qui choisit ce bord d'un clic, plus large que la bande.
    private func zone(_ edge: TrackpadEdge) -> some View {
        let flat = edge.isHorizontal
        let size = flat ? CGSize(width: Self.width - 120, height: 54) : CGSize(width: 58, height: Self.height)
        let x: CGFloat = flat ? Self.width / 2 : (edge == .left ? 29 : Self.width - 29)
        let y: CGFloat = !flat ? Self.height / 2 : (edge == .top ? 27 : Self.height - 27)
        return Button { select(edge) } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .frame(width: size.width, height: size.height)
            .position(x: x, y: y)
            .help("\(edge.title) : choisir ce qu'il règle")
            .accessibilityLabel("\(edge.title), \(action(edge).name)")
    }

    /// Bande de départ, à la largeur réglée.
    private func band(_ edge: TrackpadEdge, active: Bool) -> some View {
        let side = max(9, Self.width * CGFloat(edgeWidth))
        let bottom = max(9, Self.height * CGFloat(edgeWidth) * 1.5)
        let size: CGSize
        let center: CGPoint
        switch edge {
        case .left:
            size = CGSize(width: side, height: Self.height - 14)
            center = CGPoint(x: side / 2 + 4, y: Self.height / 2)
        case .right:
            size = CGSize(width: side, height: Self.height - 14)
            center = CGPoint(x: Self.width - side / 2 - 4, y: Self.height / 2)
        case .bottom:
            size = CGSize(width: Self.width - 2 * side - 18, height: bottom)
            center = CGPoint(x: Self.width / 2, y: Self.height - bottom / 2 - 4)
        case .top:
            size = CGSize(width: Self.width - 2 * side - 18, height: bottom)
            center = CGPoint(x: Self.width / 2, y: bottom / 2 + 4)
        }
        return Capsule()
            .fill(active ? Color.accentColor.opacity(on(edge) ? 1 : 0.35) : Color.primary.opacity(on(edge) ? 0.16 : 0.06))
            .frame(width: size.width, height: size.height)
            .position(center)
    }

    private func icons(active: TrackpadEdge?) -> some View {
        ZStack {
            ForEach(TrackpadEdge.allCases, id: \.self) { edge in
                let place: CGPoint = {
                    switch edge {
                    case .left: return CGPoint(x: 46, y: Self.height / 2)
                    case .right: return CGPoint(x: Self.width - 46, y: Self.height / 2)
                    case .top: return CGPoint(x: Self.width / 2, y: 36)
                    case .bottom: return CGPoint(x: Self.width / 2, y: Self.height - 36)
                    }
                }()
                Image(systemName: action(edge).symbol)
                    .id(action(edge))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .foregroundColor(tint(active == edge))
                    .opacity(on(edge) ? 1 : 0.4)
                    .position(place)
            }
        }
        .font(.system(size: 18, weight: .semibold))
    }

    private func tint(_ active: Bool) -> Color {
        active ? Color.accentColor : Color.primary.opacity(0.7)
    }

    private var dot: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.35)).frame(width: 30, height: 30)
            Circle().fill(Color.white).frame(width: 16, height: 16)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        }
    }

    private func caption(_ edge: TrackpadEdge?) -> String {
        guard let edge = edge else { return "Pose un doigt sur un bord coloré, puis glisse." }
        let more = edge.isHorizontal ? "à droite" : "vers le haut", less = edge.isHorizontal ? "à gauche" : "vers le bas"
        switch action(edge) {
        case .none: return "\(edge.title) : il ne fait rien. Clique dessus pour lui donner un rôle."
        case .video: return "\(edge.title) : glisse \(more) pour avancer la vidéo, \(less) pour reculer."
        case .track: return "\(edge.title) : glisse \(more) pour le morceau suivant, \(less) pour le précédent."
        case .tabs: return "\(edge.title) : glisse \(more) pour l'onglet suivant, \(less) pour le précédent."
        case .volume: return "\(edge.title) : glisse \(more) pour monter le son, \(less) pour le baisser."
        case .brightness: return "\(edge.title) : glisse \(more) pour éclairer l'écran, \(less) pour l'assombrir."
        case .keyboard: return "\(edge.title) : glisse \(more) pour éclairer le clavier, \(less) pour l'assombrir."
        }
    }
}
