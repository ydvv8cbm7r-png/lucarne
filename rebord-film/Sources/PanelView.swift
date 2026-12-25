import AppKit
import SwiftUI

/// Le panneau qui se déroule depuis l'icône de la barre des menus.
struct PanelView: View {
    @ObservedObject var model: AppModel
    let live: LiveTouch
    @ObservedObject var updater: Updater

    /// L'icône lue dans l'app elle-même : la demander à macOS peut figer la fenêtre.
    private static let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? NSImage()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Picker("Onglet", selection: $model.tab) {
                Text("Contrôles").tag(PanelTab.controls)
                Text("Réglages").tag(PanelTab.settings)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if model.tab == .controls {
                controls
            } else {
                settings
            }
            footer
        }
        .padding(16)
        .frame(width: 320)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: Self.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("Rebord").font(.system(size: 17, weight: .bold, design: .rounded))
                Text(status)
                    .font(.caption)
                    .foregroundColor(model.trackpadFound ? .secondary : .red)
            }
            Spacer()
            Toggle("Activé", isOn: $model.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var status: String {
        if !model.trackpadFound { return "Aucun trackpad intégré détecté" }
        return model.enabled ? "Activé" : "En pause"
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Card {
                TrackpadArt(live: live, edgeWidth: model.edgeWidth, swapped: model.swapped,
                            video: model.video, keyboard: model.keyboardEdge)
            }
            if model.video && !model.canPressKeys {
                permissionCard
            }
            Card {
                HStack(spacing: 22) {
                    controlSlider(.volume)
                    controlSlider(.brightness)
                    controlSlider(.keyboard)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var permissionCard: some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                GlassCircle(symbol: "lock.shield", size: 30)
                Text("Pour les vidéos, clique sur « Autoriser… » puis active Rebord dans la liste. À refaire après chaque mise à jour.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Autoriser…") { model.askForAccessibility() }
                    .buttonStyle(.borderedProminent)
                Button("Ouvrir les réglages") { model.openAccessibilitySettings() }
            }
            .controlSize(.small)
        }
    }

    private func controlSlider(_ kind: LevelKind) -> some View {
        let level = model.level(kind)
        return ControlSlider(title: kind.title, value: level, symbol: kind.symbol(for: level)) {
            model.setLevel(kind, to: $0)
        }
    }

    private var settings: some View {
        VStack(spacing: 10) {
            Card {
                settingSlider("Sensibilité son et lumière", value: $model.sensitivity, in: 0.5...2.5,
                              text: "×" + model.sensitivity.formatted(.number.precision(.fractionLength(2))))
                settingSlider("Largeur des bords", value: $model.edgeWidth, in: 0.02...0.10,
                              text: percent(model.edgeWidth))
                settingSlider("Vitesse de la vidéo", value: $model.videoSteps, in: 5...25,
                              text: "\(Int(model.videoSteps.rounded())) sauts")
                    .disabled(!model.video)
            }
            Card {
                switchRow("Clavier sur le bord du haut", $model.keyboardEdge)
                switchRow("Vidéo sur le bord du bas", $model.video)
                switchRow("Position dans la vidéo YouTube", $model.showPosition)
                    .disabled(!model.video)
                switchRow("Inverser les côtés", $model.swapped)
                switchRow("Afficher à l'écran", $model.showHUD)
                switchRow("Pas de bulle de son en plein écran", $model.quietFullScreen)
                    .disabled(!model.showHUD)
                Picker("Emplacement", selection: $model.hudPosition) {
                    Text("Haut droite").tag(HUDPosition.topRight)
                    Text("Haut").tag(HUDPosition.top)
                    Text("Bas").tag(HUDPosition.bottom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!model.showHUD)
                notchRows
                switchRow("Ouvrir au démarrage", Binding(get: { model.openAtLogin },
                                                         set: { model.setOpenAtLogin($0) }))
                // Groupés : une carte accepte dix éléments au plus avec d'anciens outils.
                Group {
                    switchRow("Icône dans le Dock", $model.showDock)
                    Button("Redétecter le trackpad") { model.redetect() }
                        .controlSize(.small)
                }
            }
        }
    }

    private var notchRows: some View {
        VStack(alignment: .leading, spacing: 3) {
            switchRow("Dans l'encoche de Lucarne", $model.useNotch)
            Text(model.notchRunning
                 ? "Lucarne est ouverte : les réglages s'affichent dans son encoche."
                 : "Avec Lucarne ouverte, les réglages vont dans l'encoche plutôt que dans la bulle.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func settingSlider(_ title: String, value: Binding<Double>,
                               in range: ClosedRange<Double>, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text)
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func switchRow(_ title: String, _ isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            updateStatus
            HStack {
                Text("Rebord \(version)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Mettre à jour") { updater.start() }
                    .controlSize(.small)
                    .disabled(updater.busy)
                    .help("Installe la dernière version publiée sur GitHub")
                Button("Quitter") { NSApp.terminate(nil) }
                    .controlSize(.small)
                    .help("Pour relancer : Cmd + Espace, puis « Rebord »")
            }
        }
    }

    /// Où en est la mise à jour.
    @ViewBuilder private var updateStatus: some View {
        switch updater.status {
        case .idle:
            EmptyView()
        case .working(let step):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(step).font(.caption)
            }
        case .upToDate:
            Label("Tu as déjà la dernière version.", systemImage: "checkmark.circle.fill").font(.caption)
        case .installed:
            Label("Rebord \(version) vient d'être installé.", systemImage: "checkmark.circle.fill").font(.caption)
        case .failed(let why):
            HStack(alignment: .firstTextBaseline) {
                Text(why).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Détail") { NSWorkspace.shared.open(updater.log) }.controlSize(.small)
            }
        }
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }
}
