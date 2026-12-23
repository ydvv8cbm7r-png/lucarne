import SwiftUI

/// Les mouvements de Lucarne : l'ouverture a un léger élan, la fermeture est nette.
enum Springs {
    static let open = Animation.spring(response: 0.42, dampingFraction: 0.76)
    static let close = Animation.spring(response: 0.32, dampingFraction: 1)
    static let wings = Animation.spring(response: 0.38, dampingFraction: 0.8)
    static let peek = Animation.spring(response: 0.25, dampingFraction: 0.65)
    static let content = Animation.spring(response: 0.34, dampingFraction: 0.86)
    /// Une image de l'écoute à l'autre (30 par seconde) : l'écran comble l'intervalle.
    static let frame = Animation.linear(duration: 1.0 / 30)
}

/// Ce qui change à côté de l'encoche se précise en descendant, sans flou : le flou
/// coûte cher à dessiner et faisait accrocher l'ouverture.
struct Materialize: ViewModifier {
    let hidden: Bool
    let reduced: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .scaleEffect(hidden && !reduced ? 0.88 : 1, anchor: .top)
    }

    private static func change(_ reduced: Bool) -> AnyTransition {
        .modifier(active: Materialize(hidden: true, reduced: reduced),
                  identity: Materialize(hidden: false, reduced: reduced))
    }

    /// Apparaît un peu après la forme, disparaît avant elle.
    static func appear(delay: Double, reduced: Bool) -> AnyTransition {
        .asymmetric(insertion: change(reduced).animation(Springs.content.delay(delay)),
                    removal: change(reduced).animation(.easeIn(duration: 0.12)))
    }
}

/// Une taille, ancrée en haut : le panneau sort de l'encoche et y rentre.
struct Shrunk: ViewModifier {
    let scale: CGFloat

    func body(content: Content) -> some View {
        content.scaleEffect(scale, anchor: .top)
    }
}

extension AnyTransition {
    /// Le panneau suit la forme : il grandit avec elle à l'ouverture, et à la fermeture il
    /// rentre avec elle dans l'encoche, au lieu de s'effacer sur place.
    static func intoNotch(reduced: Bool) -> AnyTransition {
        if reduced { return AnyTransition.opacity.animation(.easeOut(duration: 0.15)) }
        func scale(_ value: CGFloat) -> AnyTransition {
            .modifier(active: Shrunk(scale: value), identity: Shrunk(scale: 1))
        }
        return .asymmetric(
            insertion: scale(0.86).animation(Springs.open),
            removal: scale(0.36).animation(Springs.close)
                .combined(with: AnyTransition.opacity.animation(.easeOut(duration: 0.18))))
    }
}

/// Comme `@State`. Avec le SDK de macOS 27, `@State` passe par une extension que seul Xcode
/// fournit : sur un Mac avec les seuls outils Apple, l'app ne compilait plus.
@propertyWrapper
struct LocalState<Value>: DynamicProperty {
    private var state: State<Value>
    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }
    var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }
}

/// Les cartes du panneau arrivent l'une après l'autre, de gauche à droite.
struct Reveal: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @LocalState private var shown = false

    func body(content: Content) -> some View {
        let waiting = !shown && !reduceMotion
        return content
            .opacity(shown ? 1 : 0)
            .offset(y: waiting ? -8 : 0)
            .onAppear {
                withAnimation(Springs.content.delay(0.06 + 0.04 * Double(order))) { shown = true }
            }
    }
}

/// Un bouton vivant : il s'éclaire au survol et s'enfonce au clic.
struct LivelyButtonStyle: ButtonStyle {
    var grow: CGFloat = 1.07

    func makeBody(configuration: Configuration) -> some View {
        Lively(configuration: configuration, grow: grow)
    }

    private struct Lively: View {
        let configuration: ButtonStyleConfiguration
        let grow: CGFloat
        @LocalState private var hovering = false

        var body: some View {
            configuration.label
                .brightness(hovering ? 0.09 : 0)
                .scaleEffect(configuration.isPressed ? 0.88 : hovering ? grow : 1)
                .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}
