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
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                Section("Musique") {
                    Toggle("Musique", isOn: $model.showMusic)
                    Toggle("Animation autour de l'encoche pendant la musique", isOn: $model.musicWings)
                        .disabled(!model.showMusic)
                    Toggle("Pochette de l'album et ses couleurs", isOn: $model.showCover)
                        .disabled(!model.showMusic)
                    Toggle("Chercher la pochette chez Apple si Musique ne la donne pas", isOn: $model.onlineCover)
                        .disabled(!model.showMusic || !model.showCover)
                    Toggle("Barres au rythme du son", isOn: $model.followSound)
                        .disabled(!model.showMusic)
                    LabeledContent("Pochette ou rythme absents ?") {
                        Button("Automatisation") { model.openPrivacySettings("Automation") }
                        Button("Son du système") { model.openPrivacySettings("ScreenCapture") }
                    }
                    if model.musicRefused {
                        Text("Lucarne n'est pas autorisée à lire Musique.")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                    }
                }
                Section("Dans l'encoche") {
                    Toggle("Fichiers et AirDrop", isOn: $model.showFiles)
                    Toggle("Prochain rendez-vous", isOn: $model.showAgenda)
                    Toggle("Miroir (caméra)", isOn: $model.showMirror)
                    Toggle("Batterie et chargeur", isOn: $model.showBattery)
                    Toggle("Volume et réglages", isOn: $model.showLevels)
                }
                Section("Fonctionnement") {
                    Toggle("S'ouvrir au survol (sinon au clic)", isOn: $model.openOnHover)
                    Toggle("Rien à côté de l'encoche en plein écran", isOn: $model.quietInFullScreen)
                    Toggle("Icône dans le Dock", isOn: $model.showDock)
                    Toggle("Ouvrir au démarrage du Mac", isOn: Binding(
                        get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Essayer l'affichage") {
                    model.showLevel(LevelNotice(kind: .brightness, value: 0.65))
                }
                .disabled(!model.showLevels)
                Spacer()
                Button("Quitter Lucarne") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .frame(width: 440, height: 750)
        .environment(\.locale, Locale(identifier: "fr_FR"))
    }
}
