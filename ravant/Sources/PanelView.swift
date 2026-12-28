import AppKit
import SwiftUI

/// Le panneau de Rebord : régler tout de suite, choisir ce que fait chaque bord, puis l'affichage.
struct PanelView: View {
    @ObservedObject var model: AppModel
    let live: LiveTouch
    @ObservedObject var updater: Updater
    /// Dans une vraie fenêtre, on laisse la place des boutons rouge et jaune.
    var inWindow = false

    static let size = CGSize(width: 348, height: 640)

    /// L'icône lue dans l'app elle-même : la demander à macOS peut figer la fenêtre.
    private static let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? NSImage()

    var body: some View {
        VStack(spacing: 12) {
            header
            TabStrip(items: [
                .init(tab: .controls, title: "Contrôles", symbol: "slider.horizontal.3"),
                .init(tab: .edges, title: "Bords", symbol: "hand.draw.fill"),
                .init(tab: .display, title: "Affichage", symbol: "macwindow"),
                .init(tab: .general, title: "Général", symbol: "gearshape.fill"),
            ], selection: $model.tab)
            if model.tab == .controls || model.tab == .edges {
                // Le même dessin pour les deux onglets : il reste en place quand on passe de l'un à l'autre.
                TrackpadArt(live: live, edgeWidth: model.edgeWidth, actions: model.actions,
                            selected: model.tab == .edges ? model.selectedEdge : nil,
                            select: { edge in
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                                    model.selectedEdge = edge
                                    model.tab = .edges
                                }
                            })
                    .transition(.opacity)
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) { page }
                    .padding(.bottom, 16)
                    .modifier(PageChange(page: model.tab))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, inWindow ? 30 : 16)
        .frame(width: Self.size.width)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var page: some View {
        switch model.tab {
        case .controls: controls
        case .edges: edges
        case .display: display
        case .general: general
        }
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 11) {
            Image(nsImage: Self.icon).resizable().interpolation(.high).frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("Rebord").font(.system(size: 18, weight: .bold))
                status.font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer(minLength: 6)
            if case .failed = updater.status {
                HeaderButton(symbol: "doc.text", help: "Voir le détail de l'échec") { NSWorkspace.shared.open(updater.log) }
            }
            HeaderButton(symbol: "arrow.down.circle", help: updater.available.map { "Installer la version \($0)" } ?? "Mettre à jour Rebord") { updater.start() }
                .disabled(updater.busy)
                .overlay(alignment: .topTrailing) { UpdateDot(shown: updater.available != nil, size: 9) }
            HeaderButton(symbol: "power", help: "Quitter Rebord") { NSApp.terminate(nil) }
            Toggle("Rebord activé", isOn: $model.enabled).toggleStyle(.switch).labelsHidden()
                .help(model.enabled ? "Mettre Rebord en pause" : "Réactiver Rebord")
        }
    }

    @ViewBuilder private var status: some View {
        switch updater.status {
        case .idle where updater.available != nil, .installed where updater.available != nil:
            Text("Version \(updater.available ?? "") prête").lineLimit(1).foregroundColor(Color(nsColor: .systemBlue))
        case .working(let step):
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(step) }
        case .upToDate: Text("Version \(version), la plus récente")
        case .installed: Text("Version \(version) installée")
        case .failed(let why): Text(why).foregroundColor(.orange).lineLimit(3)
        case .idle:
            if !model.trackpadFound {
                Text("Aucun trackpad intégré détecté").foregroundColor(.red)
            } else {
                Text(model.enabled ? "Version \(version)" : "En pause")
            }
        }
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    // MARK: Contrôles

    @ViewBuilder private var controls: some View {
        permission
        HStack(spacing: 24) {
            controlSlider(.volume)
            controlSlider(.brightness)
            controlSlider(.keyboard)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.055)))
    }

    private func controlSlider(_ kind: LevelKind) -> some View {
        let level = model.level(kind)
        return ControlSlider(title: kind.title, value: level, symbol: kind.symbol(for: level)) {
            model.setLevel(kind, to: $0)
        }
    }

    @ViewBuilder private var permission: some View {
        if model.needsKeys && !model.canPressKeys {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 11) {
                    RowIcon(symbol: "lock.shield.fill", color: .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Une autorisation pour ces bords").font(.system(size: 13, weight: .semibold))
                        Text("Clique sur « Autoriser », puis active Rebord dans la liste. À refaire après chaque mise à jour.")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Autoriser") { model.askForAccessibility() }.buttonStyle(.borderedProminent)
                    Button("Ouvrir les réglages") { model.openAccessibilitySettings() }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.13)))
        }
    }

    // MARK: Bords

    @ViewBuilder private var edges: some View {
        RowGroup("\(model.selectedEdge.title) : que fait-il ?") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(EdgeAction.allCases, id: \.self) { action in actionCard(action) }
            }
            .padding(10)
        }
        permission
        RowGroup("Sous le doigt") {
            sliderRow("arrow.left.and.right", .blue, "Largeur des bords", $model.edgeWidth, 0.02...0.10, percent(model.edgeWidth))
            sliderRow("dial.medium.fill", .purple, "Sensibilité", $model.sensitivity, 0.5...2.5,
                      "× " + model.sensitivity.formatted(.number.precision(.fractionLength(2))))
            if model.video {
                sliderRow("goforward", .red, "Vitesse de la vidéo", $model.videoSteps, 5...25,
                          "\(Int(model.videoSteps.rounded())) sauts")
            }
            SwitchRow(symbol: "scope", color: .teal, title: "Réglage fin",
                      note: "Plus précis quand tu glisses doucement", isOn: $model.fineTouch)
            SwitchRow(symbol: "hand.tap.fill", color: .orange, title: "Crans et butées",
                      note: "Une petite vibration à 0, à 100 % et à chaque saut", isOn: $model.haptics)
        }
        Button("Revenir aux bords d'origine") {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { model.actions = EdgeAction.usual }
        }
        .disabled(model.actions == EdgeAction.usual)
    }

    private func actionCard(_ action: EdgeAction) -> some View {
        let chosen = model.actions[model.selectedEdge] == action
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.actions[model.selectedEdge] = action }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: action.symbol).font(.system(size: 16, weight: .semibold)).frame(height: 20)
                Text(action.name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundColor(chosen ? .white : .primary)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(chosen ? Color.accentColor : Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle())
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    private func sliderRow(_ symbol: String, _ color: Color, _ title: String, _ value: Binding<Double>,
                           _ range: ClosedRange<Double>, _ text: String) -> some View {
        VStack(spacing: 2) {
            Row(symbol, color, title) {
                Text(text).font(.system(size: 12).monospacedDigit()).foregroundColor(.secondary)
            }
            Slider(value: value, in: range).controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(title)
                .padding(.leading, 51).padding(.trailing, 12).padding(.bottom, 10).padding(.top, -6)
        }
    }

    // MARK: Affichage

    @ViewBuilder private var display: some View {
        RowGroup("Où s'affiche le réglage ?") {
            HStack(spacing: 8) {
                screenCard("Côté doigt", .side)
                screenCard("À droite", .topRight)
                screenCard("En haut", .top)
                screenCard("En bas", .bottom)
            }
            .padding(10)
            .opacity(model.showHUD ? 1 : 0.4)
            .disabled(!model.showHUD)
        }
        RowGroup("L'affichage") {
            SwitchRow(symbol: "eye.fill", color: .blue, title: "Afficher à l'écran",
                      note: "Sinon, un petit texte près de l'icône", isOn: $model.showHUD)
            SwitchRow(symbol: "menubar.rectangle", color: .indigo, title: "Dans l'encoche de Lucarne",
                      note: model.notchRunning ? "Lucarne est ouverte : elle remplace la bulle"
                          : "Quand Lucarne est ouverte, elle remplace la bulle", isOn: $model.useNotch)
            if model.showHUD {
                SwitchRow(symbol: "play.rectangle.fill", color: .purple, title: "Volume discret en plein écran",
                          note: "Le son change sans bulle posée sur ton film", isOn: $model.quietFullScreen)
            }
            if model.video {
                SwitchRow(symbol: "clock.fill", color: .red, title: "Position sur YouTube",
                          note: "Où tu en es dans la vidéo, et sa durée", isOn: $model.showPosition)
            }
        }
    }

    /// Un petit écran, avec la bulle à sa place ; un clic l'y met et la montre pour de vrai.
    private func screenCard(_ name: String, _ position: HUDPosition) -> some View {
        let chosen = model.hudPosition == position
        let corner: Alignment = position == .side ? .trailing : position == .topRight ? .topTrailing : position == .top ? .top : .bottom
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.hudPosition = position }
            model.tryHUD()
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.4), Color(red: 0.93, green: 0.27, blue: 0.4)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 58)
                    .overlay(alignment: corner) {
                        if position == .side {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.45))
                                .frame(width: 11, height: 34)
                                .overlay(alignment: .bottom) { Color.white.frame(height: 21) }
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .padding(.trailing, 6)
                        } else {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white)
                                .frame(width: 30, height: 11)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.black.opacity(0.55)).frame(width: 16, height: 3).padding(.leading, 5)
                                }
                                .padding(7)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: chosen ? 2.5 : 0))
                Text(name).font(.system(size: 11, weight: chosen ? .semibold : .regular)).lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundColor(chosen ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle())
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    // MARK: Général

    @ViewBuilder private var general: some View {
        permission
        RowGroup("L'app") {
            SwitchRow(symbol: "power", color: .green, title: "Ouvrir au démarrage du Mac",
                      isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
            SwitchRow(symbol: "dock.rectangle", color: .indigo, title: "Icône dans le Dock", isOn: $model.showDock)
            SwitchRow(symbol: "arrow.down.circle.fill", color: .blue, title: "Prévenir des mises à jour",
                      note: "Un point bleu quand une version est prête", isOn: $updater.notifies)
        }
        RowGroup("Le trackpad") {
            Row("rectangle.and.hand.point.up.left.fill", .orange,
                model.trackpadFound ? "Trackpad détecté" : "Trackpad introuvable",
                note: "Si les bords ne répondent plus") {
                Button("Redétecter") { model.redetect() }.controlSize(.small)
            }
        }
    }
}
