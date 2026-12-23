import SwiftUI

/// La fenêtre de l'app : ce que montre l'encoche, et comment elle s'ouvre.
struct SettingsView: View {
    @ObservedObject var model: NotchModel

    private static let icon: NSImage? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let icon = Self.icon {
                    Image(nsImage: icon).resizable().frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lucarne").font(.system(size: 20, weight: .bold))
                    Text("Version \(Self.version) · passe la souris sur l'encoche")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            Form {
                Section("Dans l'encoche") {
                    Toggle("Musique", isOn: $model.showMusic)
                    Toggle("Animation autour de l'encoche pendant la musique", isOn: $model.musicWings)
                        .disabled(!model.showMusic)
                    Toggle("Fichiers et AirDrop", isOn: $model.showFiles)
                    Toggle("Prochain rendez-vous", isOn: $model.showAgenda)
                    Toggle("Miroir (caméra)", isOn: $model.showMirror)
                    Toggle("Batterie et chargeur", isOn: $model.showBattery)
                    Toggle("Volume et réglages", isOn: $model.showLevels)
                }
                Section("Fonctionnement") {
                    Toggle("S'ouvrir au survol (sinon au clic)", isOn: $model.openOnHover)
                    Toggle("Icône dans le Dock", isOn: $model.showDock)
                    Toggle("Ouvrir au démarrage du Mac", isOn: Binding(
                        get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                }
                Section("Rebord") {
                    Text("Lucarne sait déjà recevoir les réglages de Rebord. La liaison reste à activer du côté de Rebord.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Essayer l'affichage dans l'encoche") {
                        model.showLevel(LevelNotice(kind: .brightness, value: 0.65))
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Quitter Lucarne") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .frame(width: 440, height: 640)
    }
}
