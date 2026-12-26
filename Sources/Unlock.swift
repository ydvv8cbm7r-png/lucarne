import SwiftUI

/// Le Mac vient d'être déverrouillé : un anneau cherche, se referme, puis le cadenas laisse place à une coche.
/// C'est seulement un accueil : macOS a déjà vérifié l'empreinte ou le mot de passe.
struct UnlockGlyph: View {
    var size: CGFloat = 46
    /// Dans les réglages, l'animation se rejoue sans fin.
    var loops = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var turn = 0.0
    @LocalState private var arc: CGFloat = 0.02
    @LocalState private var done = false
    @LocalState private var check: CGFloat = 0
    @LocalState private var pop: CGFloat = 0.8
    @LocalState private var ripple = false

    private static let mint = Color(red: 0.36, green: 0.92, blue: 0.62)

    var body: some View {
        let line = size * 0.075
        ZStack {
            // Une onde part de l'anneau au moment où il se referme.
            Circle().stroke(Self.mint, lineWidth: line * 0.6)
                .scaleEffect(ripple ? 1.55 : 1)
                .opacity(ripple || !done ? 0 : 0.7)
            Circle().stroke(Color.white.opacity(0.14), lineWidth: line)
            Circle().trim(from: 0, to: arc)
                .stroke(done ? Self.mint : Color.white, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(turn - 90))
            Image(systemName: "lock.fill")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(Color.white)
                .scaleEffect(done ? 0.4 : 1)
                .opacity(done ? 0 : 1)
            CheckMark().trim(from: 0, to: check)
                .stroke(Self.mint, style: StrokeStyle(lineWidth: line * 1.15, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.42, height: size * 0.32)
        }
        .frame(width: size, height: size)
        .scaleEffect(pop)
        .task { await play() }
        .accessibilityLabel("Mac déverrouillé")
    }

    @MainActor private func play() async {
        repeat {
            if reduceMotion {
                (arc, done, check, pop) = (1, true, 1, 1)
                return
            }
            (turn, arc, done, check, pop, ripple) = (0, 0.02, false, 0, 0.8, false)
            try? await Task.sleep(nanoseconds: 30_000_000)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.65)) { pop = 1 }
            withAnimation(.easeInOut(duration: 0.75)) { turn = 400; arc = 0.3 }
            try? await Task.sleep(nanoseconds: 620_000_000)
            withAnimation(.easeOut(duration: 0.32)) { arc = 1; turn = 520 }
            try? await Task.sleep(nanoseconds: 210_000_000)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.5)) { done = true; pop = 1.1 }
            withAnimation(.easeOut(duration: 0.28)) { check = 1 }
            withAnimation(.easeOut(duration: 0.6)) { ripple = true }
            try? await Task.sleep(nanoseconds: 130_000_000)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { pop = 1 }
            if loops { try? await Task.sleep(nanoseconds: 1_500_000_000) }
        } while loops && !Task.isCancelled
    }

    private struct CheckMark: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            return path
        }
    }
}
