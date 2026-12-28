import SwiftUI

enum SettingsPage: Hashable { case essential, music, ambient, alerts, general }

/// L'onglet affiché, partagé entre le panneau et la fenêtre.
@MainActor
final class SettingsState: ObservableObject {
    @Published var page = SettingsPage.essential
}

/// Les réglages : un aperçu en haut, quatre onglets, et une phrase claire par réglage.
struct SettingsView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var updater: Updater
    @ObservedObject var state: SettingsState
    let meter: LevelMeter
    /// Dans une vraie fenêtre, on laisse la place des boutons rouge et jaune.
    var inWindow = false
    @LocalState private var demo = Demo.style

    static let size = CGSize(width: 392, height: 640)
    private static let icon: NSImage? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        VStack(spacing: 12) {
            header
            PreviewStage(model: model, meter: meter, demo: demo)
            TabStrip(items: [
                .init(tab: .essential, title: "Essentiel", symbol: "sparkles"),
                .init(tab: .music, title: "Musique", symbol: "music.note"),
                .init(tab: .ambient, title: "Ambiance", symbol: "sparkles.tv.fill"),
                .init(tab: .alerts, title: "Alertes", symbol: "bell.fill"),
                .init(tab: .general, title: "Général", symbol: "gearshape.fill"),
            ], selection: $state.page)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) { page }
                    .padding(.bottom, 16)
                    .modifier(PageChange(page: state.page))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, inWindow ? 30 : 16)
        .frame(width: Self.size.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: state.page) { _, page in demo = Self.first(page) }
        .environment(\.locale, Locale(identifier: "fr_FR"))
    }

    private static func first(_ page: SettingsPage) -> Demo {
        switch page {
        case .essential: return .style
        case .music: return .wings
        case .ambient: return .ambient
        case .alerts: return .battery
        case .general: return .hover
        }
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .essential: essential
        case .music: music
        case .ambient: ambient
        case .alerts: alerts
        case .general: general
        }
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 11) {
            if let icon = Self.icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Lucarne").font(.system(size: 18, weight: .bold))
                status.font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer(minLength: 6)
            if case .failed = updater.status {
                HeaderButton(symbol: "doc.text", help: "Voir le détail de l'échec") { NSWorkspace.shared.open(updater.log) }
            }
            HeaderButton(symbol: "arrow.down.circle", help: updater.available.map { "Installer la version \($0)" } ?? "Mettre à jour Lucarne") { updater.start() }
                .disabled(updater.busy)
                .overlay(alignment: .topTrailing) { UpdateDot(shown: updater.available != nil, size: 9) }
            HeaderButton(symbol: "power", help: "Quitter Lucarne") { NSApp.terminate(nil) }
        }
    }

    @ViewBuilder private var status: some View {
        switch updater.status {
        case .idle where updater.available != nil, .installed where updater.available != nil:
            Text("Version \(updater.available ?? "") prête").lineLimit(1).foregroundColor(Color(nsColor: .systemBlue))
        case .idle: Text("Version \(Self.version)")
        case .working(let step):
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(step) }
        case .upToDate: Text("Version \(Self.version), la plus récente")
        case .installed: Text("Version \(Self.version) installée")
        case .failed(let why): Text(why).foregroundColor(.orange).lineLimit(3)
        }
    }

    // MARK: Essentiel

    @ViewBuilder private var essential: some View {
        RowGroup("Réglage express") {
            HStack(spacing: 8) {
                ForEach(Mood.allCases) { mood in moodCard(mood) }
            }
            .padding(10)
        }
        RowGroup("Dans l'encoche ouverte") {
            row("music.note", .pink, "Musique", "Pochette, boutons et avancement", $model.showMusic, .style)
            row("tray.and.arrow.down.fill", .blue, "Fichiers", "À garder sous la main ou à envoyer par AirDrop", $model.showFiles, .files)
            row("calendar", .red, "Rendez-vous", "Le prochain dans les 48 heures", $model.showAgenda, .agenda)
            row("camera.fill", .green, "Miroir", "La caméra, avant une visio", $model.showMirror, .mirror)
            row("timer", .orange, "Minuteur", "De 5 à 50 minutes", $model.showTimer, .timer)
            row("doc.on.clipboard.fill", .teal, "Copies récentes", "Tes 12 dernières, gardées en mémoire seulement", $model.showClips, .clips)
        }
    }

    private func moodCard(_ mood: Mood) -> some View {
        let chosen = model.choice == mood.choice
        return Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { model.choice = mood.choice }
            demo = mood.choice.halo ? .halo : mood.choice.wings ? .wings : mood == .work ? .agenda : .dock
        } label: {
            VStack(spacing: 5) {
                Image(systemName: mood.symbol).font(.system(size: 18, weight: .semibold)).frame(height: 22)
                Text(mood.name).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundColor(chosen ? .white : .primary)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(chosen ? Color.accentColor : Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle(grow: 1.03))
        .help(mood.note)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    // MARK: Musique

    @ViewBuilder private var music: some View {
        if model.showMusic {
            RowGroup("Pochette") {
                HStack(spacing: 8) {
                    ForEach(CoverStyle.allCases) { style in
                        styleCard(style.name, chosen: model.coverStyle == style) {
                            CoverArt(model: model, size: 46, style: style)
                        } action: { model.coverStyle = style }
                    }
                }
                .padding(10)
                SwitchRow(symbol: "photo.fill", color: .pink, title: "Pochette en grand", note: "Entière, ses couleurs prolongées sur la carte", isOn: $model.coverFull)
            }
            RowGroup("Spectre du son") {
                HStack(spacing: 8) {
                    ForEach(SpectrumStyle.allCases) { style in
                        styleCard(style.name, chosen: model.spectrumStyle == style) {
                            Equalizer(meter: meter, style: style, tint: model.tint, moving: true, height: 26)
                                .scaleEffect(1.25)
                        } action: { model.spectrumStyle = style }
                    }
                }
                .padding(10)
            }
            RowGroup("Autour de l'encoche fermée") {
                row("waveform", .purple, "Pochette et spectre", "De chaque côté de l'encoche", $model.musicWings, .wings)
                if model.musicWings {
                    row("sun.max.fill", .orange, "Halo", "Une lumière qui bat avec les graves", $model.halo, .halo)
                    row("textformat", .blue, "Titre du morceau", "Il descend un instant quand il change", $model.announceTracks, .title)
                }
            }
            RowGroup("Son et couleurs") {
                row("metronome.fill", .pink, "Suivre le vrai son", "Sinon, une simple animation", $model.followSound, .wings)
                row("photo.fill", .teal, "Couleurs de la pochette", nil, $model.showCover, .style)
                if model.showCover {
                    row("magnifyingglass", .indigo, "Chercher la pochette en ligne", "Chez Apple puis Deezer, si elle manque ou si elle est floue", $model.onlineCover, .style)
                }
                Row("lock.shield.fill", .gray, "Rien ne bouge ?",
                    note: model.musicRefused ? "Lucarne n'est pas autorisée à lire Musique." : "Vérifie les deux autorisations") {
                    VStack(spacing: 5) {
                        Button("Automatisation") { model.openPrivacySettings("Automation") }
                        Button("Son du système") { model.openPrivacySettings("ScreenCapture") }
                    }
                    .controlSize(.small)
                }
            }
        } else {
            RowGroup {
                row("music.note", .pink, "Musique", "Active-la pour choisir son style", $model.showMusic, .style)
            }
        }
    }

    private func styleCard<Art: View>(_ name: String, chosen: Bool, shows: Demo = .style, @ViewBuilder art: () -> Art,
                                      action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { action() }
            demo = shows
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black)
                    art().foregroundColor(.white)
                }
                .frame(height: 62)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: chosen ? 2.5 : 0))
                Text(name).font(.system(size: 11, weight: chosen ? .semibold : .regular))
                    .foregroundColor(chosen ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle(grow: 1.03))
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    // MARK: Écran d'ambiance

    @ViewBuilder private var ambient: some View {
        Button { model.openAmbient() } label: {
            Label("Ouvrir l'écran d'ambiance", systemImage: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor))
                .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle(grow: 1.02))
        RowGroup("La pochette en plein écran") {
            HStack(spacing: 8) {
                ForEach(AmbientStyle.allCases) { style in
                    styleCard(style.name, chosen: model.ambientStyle == style, shows: .ambient) {
                        AmbientThumb(model: model, style: style, high: 62)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } action: { model.ambientStyle = style }
                }
            }
            .padding(10)
        }
        RowGroup("Le mouvement") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 11) {
                    RowIcon(symbol: "wind", color: .teal)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pochette vivante").font(.system(size: 13, weight: .medium))
                        Text("Fumée, eau, flammes et lumières s'animent").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Pochette vivante", selection: $model.ambientMotion) {
                    ForEach(AmbientMotion.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            Row("film.fill", .pink, "Ta vidéo pour cet album", note: filmNote) {
                HStack(spacing: 6) {
                    if model.film != nil, let track = model.track {
                        Button("Retirer") { model.removeFilm(for: track) }
                    }
                    Button("Choisir…") { model.chooseFilm() }.disabled(model.track == nil)
                }
                .controlSize(.small)
            }
        }
        RowGroup("Quand rien ne joue") {
            row("mountain.2.fill", .indigo, "Un paysage à l'heure qu'il est", "Aube, plein jour, couchant, nuit et vraie lune", $model.ambientSky, .ambient)
        }
        RowGroup("L'heure") {
            row("paintpalette.fill", .purple, "Aux couleurs de la pochette", "L'heure et la date, toujours lisibles", $model.ambientInk, .ambient)
        }
        RowGroup("Quand") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 11) {
                    RowIcon(symbol: "hourglass", color: .purple)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("L'ouvrir tout seul").font(.system(size: 13, weight: .medium))
                        Text("Quand la musique joue et que tu ne touches plus au Mac").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Picker("L'ouvrir tout seul", selection: $model.ambientIdle) {
                    Text("Jamais").tag(0)
                    Text("2 min").tag(2)
                    Text("5 min").tag(5)
                    Text("10 min").tag(10)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            row("sun.max.fill", .orange, "Garder l'écran allumé", "Pendant l'ambiance. Sur batterie, 20 minutes après ton dernier geste", $model.ambientAwake, .ambient)
        }
        Text("L'écran d'ambiance ne verrouille pas ton Mac. Échap le ferme.")
            .font(.system(size: 11)).foregroundColor(.secondary)
    }

    private var filmNote: String {
        guard let track = model.track else { return "Lance un morceau de l'album d'abord" }
        let album = track.album.isEmpty ? track.title : track.album
        return model.film == nil ? "En boucle, à la place de la pochette de « \(album) »" : "Une vidéo remplace la pochette de « \(album) »"
    }

    // MARK: Alertes

    @ViewBuilder private var alerts: some View {
        RowGroup("L'encoche te prévient") {
            row("battery.25", .green, "Batterie", "Chargeur, puis alertes à 20 et 10 %", $model.showBattery, .battery)
            if model.showAgenda {
                row("bell.fill", .red, "Avant un rendez-vous", "Cinq minutes avant le début", $model.remind, .reminder)
            }
            row("airpods", .gray, "Casque et enceintes", "Quand ils se connectent, avec leur batterie", $model.showSound, .sound)
            row("speaker.wave.2.fill", .blue, "Volume, lumière et vidéo",
                model.rebordRunning ? "Avec les réglages de Rebord, qui est ouvert" : "La lumière et la vidéo demandent Rebord",
                $model.showLevels, .levels)
        }
        RowGroup("Rester discret") {
            row("play.rectangle.fill", .indigo, "Rien en plein écran", "Film, jeu ou présentation sans rien autour de l'encoche", $model.quietInFullScreen, .fullScreen)
        }
        Button("Essayer l'affichage dans l'encoche") {
            model.showLevel(LevelNotice(kind: .brightness, value: 0.65))
        }
        .disabled(!model.showLevels)
    }

    // MARK: Général

    @ViewBuilder private var general: some View {
        RowGroup("Gestes") {
            row("cursorarrow.rays", .blue, "Ouvrir au survol", "Sinon, d'un clic sur l'encoche", $model.openOnHover, .hover)
            row("hand.draw.fill", .orange, "Balayer à deux doigts", "Côtés : change de morceau. Bas : ouvre. Haut : ferme.", $model.swipes, .swipe)
        }
        RowGroup("Le Mac") {
            row("cup.and.saucer.fill", .brown, "Pause café", "L'écran ne s'éteint plus, jusqu'à ce que tu la coupes", $model.awake, .coffee)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 11) {
                    RowIcon(symbol: "leaf.fill", color: .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Économie de batterie").font(.system(size: 13, weight: .medium))
                        Text(savingNote).font(.system(size: 11)).foregroundColor(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Économie de batterie", selection: $model.saving) {
                    ForEach(PowerSaving.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            row("speedometer", .pink, "Animations au maximum", rateNote, $model.fullRate, .halo)
        }
        RowGroup("L'app") {
            row("dock.rectangle", .indigo, "Icône dans le Dock", nil, $model.showDock, .dock)
            row("power", .green, "Ouvrir au démarrage du Mac", nil,
                Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }), .dock)
            row("arrow.down.circle.fill", .blue, "Prévenir des mises à jour", "Un point bleu quand une version est prête",
                $updater.notifies, .dock)
        }
    }

    private var savingNote: String {
        switch model.plan {
        case .full: return model.saving == .auto ? "Pleine vitesse, le Mac est branché" : "Pleine vitesse, même sur batterie"
        case .saver: return "En ce moment : barres et ambiance ralenties, ouvertures toujours fluides"
        case .minimal: return "En ce moment : au minimum, la batterie est basse ou en mode économie"
        }
    }

    private var rateNote: String {
        let best = FrameClock.best(NotchController.screen())
        return best > 60 ? "\(best) images par seconde, sinon 60" : "\(best) images par seconde, le maximum de cet écran"
    }

    private func row(_ symbol: String, _ color: Color, _ title: String, _ note: String?,
                     _ isOn: Binding<Bool>, _ shows: Demo) -> some View {
        SwitchRow(symbol: symbol, color: color, title: title, note: note, isOn: isOn) { demo = shows }
    }
}
