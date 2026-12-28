import SwiftUI

/// Bloc arrondi qui regroupe des éléments.
struct Card<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

/// Rond façon verre contenant un symbole.
struct GlassCircle: View {
    let symbol: String
    var size: CGFloat = 34

    var body: some View {
        Circle()
            .fill(Color.primary.opacity(0.09))
            .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold)))
    }
}

/// Barre à pastille, comme les curseurs d'iOS.
struct GlassTrack: View {
    let value: Double
    /// Poussée au-delà du bout, de -1 à 1 : la barre s'allonge et s'affine, comme un élastique.
    var stretch: Double = 0

    var body: some View {
        GeometryReader { space in
            let knob: CGFloat = 20
            let x = knob / 2 + (space.size.width - knob) * CGFloat(min(1, max(0, value)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.18)).frame(height: 6)
                Capsule().fill(Color.primary).frame(width: x, height: 6)
                Capsule().fill(Color.white)
                    .frame(width: knob, height: 13)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .offset(x: x - knob / 2)
            }
            .frame(width: space.size.width, height: 14)
            .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.9), value: value)
        }
        .frame(height: 14)
        .scaleEffect(x: 1 + 0.045 * abs(stretch), y: 1 - 0.3 * abs(stretch),
                     anchor: stretch < 0 ? .trailing : .leading)
        .animation(.spring(response: 0.32, dampingFraction: 0.5), value: stretch)
    }
}

/// Curseur vertical comme dans le Centre de contrôle d'iOS.
struct ControlSlider: View {
    let title: String
    let value: Double?
    let symbol: String
    let change: (Double) -> Void

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { space in
                ZStack(alignment: .bottom) {
                    Rectangle().fill(Color.primary.opacity(0.11))
                    Rectangle().fill(Color.white.opacity(0.92))
                        .frame(height: space.size.height * CGFloat(value ?? 0))
                        .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.9), value: value)
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundColor((value ?? 0) > 0.2 ? Color.black.opacity(0.65) : Color.primary)
                        .padding(.bottom, 14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard value != nil else { return }
                    change(min(1, max(0, 1 - Double(drag.location.y / space.size.height))))
                })
            }
            .frame(width: 68, height: 128)

            Text(title).font(.system(size: 12, weight: .semibold))
            Text(value.map(percent) ?? "indisponible")
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(.secondary)
        }
        .opacity(value == nil ? 0.45 : 1)
    }
}
