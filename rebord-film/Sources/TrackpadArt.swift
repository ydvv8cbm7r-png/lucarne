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
    let swapped: Bool
    let video: Bool
    let keyboard: Bool
    @ObservedObject var film = RebordFilm.shared

    private static let width: CGFloat = 264
    private static let height: CGFloat = 162

    /// Un instant de l'exemple animé.
    private struct Demo {
        let edge: TrackpadEdge
        let finger: CGPoint
    }

    var body: some View {
        if film.on {
            picture(demo(at: Date(timeIntervalSinceReferenceDate: 0)))
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !live.panelOpen)) { timeline in
                picture(demo(at: timeline.date))
            }
        }
    }

    private func demo(at date: Date) -> Demo {
        var edges: [TrackpadEdge] = [.right, .left]
        if keyboard { edges.append(.top) }
        if video { edges.append(.bottom) }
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
                band(.left, active: active == .left)
                band(.right, active: active == .right)
                if keyboard { band(.top, active: active == .top) }
                if video { band(.bottom, active: active == .bottom) }
                icons(active: active)
                dot.position(x: finger.x * Self.width, y: (1 - finger.y) * Self.height)
                    .opacity(film.on ? film.touch : 1)
            }
            .frame(width: Self.width, height: Self.height)

            Text(caption(active))
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: Self.width, height: 30)
        }
    }

    private var pad: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [Color.primary.opacity(0.05), Color.primary.opacity(0.13)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.18), lineWidth: 1))
    }

    private func kind(_ edge: TrackpadEdge) -> LevelKind {
        (edge == .right) != swapped ? .volume : .brightness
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
            .fill(active ? Color.accentColor : Color.primary.opacity(0.16))
            .frame(width: size.width, height: size.height)
            .position(center)
    }

    private func icons(active: TrackpadEdge?) -> some View {
        ZStack {
            Image(systemName: kind(.left).symbol(for: 0.6))
                .foregroundColor(tint(active == .left))
                .position(x: 46, y: Self.height / 2)
            Image(systemName: kind(.right).symbol(for: 0.6))
                .foregroundColor(tint(active == .right))
                .position(x: Self.width - 46, y: Self.height / 2)
            if keyboard {
                Image(systemName: "keyboard")
                    .foregroundColor(tint(active == .top))
                    .position(x: Self.width / 2, y: 34)
            }
            if video {
                HStack(spacing: 18) {
                    Image(systemName: "gobackward")
                    Image(systemName: "goforward")
                }
                .foregroundColor(tint(active == .bottom))
                .position(x: Self.width / 2, y: Self.height - 34)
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
        switch edge {
        case .bottom:
            return "Bas : glisse à droite pour avancer la vidéo, à gauche pour reculer."
        case .top:
            return "Haut : glisse à droite pour éclairer le clavier, à gauche pour baisser."
        case .left, .right:
            let side = edge == .left ? "Gauche" : "Droite"
            let target = kind(edge) == .volume ? "le son" : "la luminosité"
            return "\(side) : monte pour augmenter \(target), descends pour baisser."
        }
    }
}
