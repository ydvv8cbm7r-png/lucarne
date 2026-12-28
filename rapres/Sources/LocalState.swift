import SwiftUI

/// Comme `@State`. Avec le SDK de macOS 27, `@State` passe par une extension que seul Xcode
/// fournit : sur un Mac avec les seuls outils Apple, l'app ne compilerait plus.
@propertyWrapper
struct LocalState<Value>: DynamicProperty {
    private var state: State<Value>
    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }
    var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }
}

/// S'enfonce un peu au clic, grossit à peine au survol.
struct LivelyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Lively(configuration: configuration) }

    private struct Lively: View {
        let configuration: ButtonStyleConfiguration
        @LocalState private var over = false

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.93 : over ? 1.03 : 1)
                .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: over)
                .onHover { over = $0 }
        }
    }
}
