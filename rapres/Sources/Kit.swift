import SwiftUI

// Les pièces des réglages, les mêmes dans Lucarne et dans Rebord.

/// Des onglets avec symbole ; la pastille glisse de l'un à l'autre.
struct TabStrip<Tab: Hashable>: View {
    struct Item {
        let tab: Tab
        let title: String
        let symbol: String
    }

    let items: [Item]
    @Binding var selection: Tab

    var body: some View {
        GeometryReader { space in
            let width = space.size.width / CGFloat(max(1, items.count))
            let index = items.firstIndex { $0.tab == selection } ?? 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.primary.opacity(0.07))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: max(0, width - 6), height: 42)
                    .offset(x: 3 + width * CGFloat(index))
                HStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { place in
                        let item = items[place]
                        Button {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { selection = item.tab }
                        } label: {
                            VStack(spacing: 2) {
                                Image(systemName: item.symbol).font(.system(size: 14, weight: .semibold))
                                    .frame(height: 17)
                                Text(item.title).font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(place == index ? Color.white : Color.primary.opacity(0.7))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(place == index ? [.isSelected] : [])
                    }
                }
            }
        }
        .frame(height: 48)
    }
}

/// Un petit titre et ses lignes, dans un bloc arrondi.
struct RowGroup<Content: View>: View {
    let title: String?
    private let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title = title {
                Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 4)
            }
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.055)))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Le carré de couleur au début d'une ligne.
struct RowIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(color.gradient)
            .frame(width: 28, height: 28)
            .overlay(Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white))
    }
}

/// Une ligne : son symbole, son nom, une phrase qui l'explique, et ce qu'elle contient à droite.
struct Row<Trailing: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let note: String?
    private let trailing: Trailing

    init(_ symbol: String, _ color: Color, _ title: String, note: String? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.color = color
        self.title = title
        self.note = note
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 11) {
            RowIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let note = note {
                    Text(note).font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 46)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.leading, 51)
        }
    }
}

/// Une ligne à interrupteur : un clic n'importe où sur la ligne suffit.
struct SwitchRow: View {
    let symbol: String
    let color: Color
    let title: String
    var note: String? = nil
    @Binding var isOn: Bool
    /// La souris arrive sur la ligne : l'aperçu montre ce qu'elle change.
    var hovered: () -> Void = {}
    @LocalState private var over = false

    var body: some View {
        Row(symbol, color, title, note: note) {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .background(Color.primary.opacity(over ? 0.05 : 0))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) { isOn.toggle() } }
        .onHover { inside in
            over = inside
            if inside { hovered() }
        }
        .animation(.easeOut(duration: 0.12), value: over)
    }
}

/// Un bouton rond de l'en-tête.
struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @LocalState private var over = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.primary.opacity(over ? 0.15 : 0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Le contenu d'un onglet arrive en glissant à peine.
struct PageChange<Tab: Hashable>: ViewModifier {
    let page: Tab

    func body(content: Content) -> some View {
        content.id(page).transition(.asymmetric(
            insertion: .opacity.combined(with: .offset(y: 10)),
            removal: .opacity.animation(.easeOut(duration: 0.08))))
    }
}
