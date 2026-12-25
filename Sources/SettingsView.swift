import SwiftUI

/// La fenêtre de l'app : ce que montre l'encoche, et comment elle s'ouvre.
struct SettingsView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var updater: Updater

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
                    Text("Version \(Self.version) · survole l'encoche")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Mettre à jour") { updater.start() }
                    .disabled(updater.busy)
                    .help("Installe la dernière version publiée sur GitHub")
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            updateStatus

            Form {
                Section("Style") {
                    Picker("Pochette", selection: $model.coverStyle) {
                        ForEach(CoverStyle.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Spectre du son", selection: $model.spectrumStyle) {
                        ForEach(SpectrumStyle.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Dans l'encoche ouverte, un clic sur la pochette ou sur le spectre change aussi de style.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .disabled(!model.showMusic)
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
                    Toggle("Halo autour de l'encoche au rythme de la musique", isOn: $model.halo)
                        .disabled(!model.showMusic || !model.musicWings)
                    Toggle("Titre sous l'encoche quand le morceau change", isOn: $model.announceTracks)
                        .disabled(!model.showMusic || !model.musicWings)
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
                    Toggle("Prévenir 5 minutes avant un rendez-vous", isOn: $model.remind)
                        .disabled(!model.showAgenda)
                    Toggle("Minuteur", isOn: $model.showTimer)
                    Toggle("Miroir (caméra)", isOn: $model.showMirror)
                    Toggle("Batterie et chargeur", isOn: $model.showBattery)
                    Toggle("Volume, lumière et vidéo", isOn: $model.showLevels)
                    Text(rebordNote).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Section("Fonctionnement") {
                    Toggle("S'ouvrir au survol (sinon au clic)", isOn: $model.openOnHover)
                    Toggle("Balayer l'encoche à deux doigts", isOn: $model.swipes)
                    Text("À gauche ou à droite : change de morceau. Vers le bas : ouvre. Vers le haut : ferme.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Toggle("Animations à la vitesse maximale de l'écran", isOn: $model.fullRate)
                    Text(rateNote).font(.system(size: 11)).foregroundStyle(.secondary)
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
        .frame(width: 440, height: height)
        .environment(\.locale, Locale(identifier: "fr_FR"))
    }

    private var rateNote: String {
        let best = FrameClock.best(NotchController.screen())
        return best > 60
            ? "Cet écran affiche jusqu'à \(best) images par seconde. Sans ce réglage, Lucarne en reste à 60."
            : "Cet écran affiche \(best) images par seconde au plus : Lucarne les utilise toutes. Sur un écran 120 Hz, elle monte à 120."
    }

    private var rebordNote: String {
        model.rebordRunning
            ? "Rebord est ouvert : sa luminosité, son clavier et la vidéo s'affichent ici, sans sa bulle."
            : "Avec Rebord ouvert, sa luminosité, son clavier et la vidéo s'affichent aussi dans l'encoche."
    }

    /// Sur un écran réglé en grand, la fenêtre reste entière et la liste défile.
    private var height: CGFloat { min(750, (NSScreen.main?.visibleFrame.height ?? 800) - 40) }

    /// Où en est la mise à jour.
    @ViewBuilder private var updateStatus: some View {
        Group {
            switch updater.status {
            case .idle:
                EmptyView()
            case .working(let step):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(step)
                }
            case .upToDate:
                Label("Tu as déjà la dernière version.", systemImage: "checkmark.circle.fill")
            case .installed:
                Label("Lucarne \(Self.version) vient d'être installée.", systemImage: "checkmark.circle.fill")
            case .failed(let why):
                VStack(spacing: 4) {
                    Text(why).foregroundStyle(.orange).multilineTextAlignment(.center)
                    Button("Voir le détail") { NSWorkspace.shared.open(updater.log) }
                }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}
