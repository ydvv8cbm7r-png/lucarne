import SwiftUI

/// La silhouette de l'encoche : coins du haut évasés, coins du bas arrondis.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    /// Faux pour un contour : le bord du haut n'est pas tracé.
    var closed = true

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top, y: rect.minY + top),
                          control: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
                          control: CGPoint(x: rect.minX + top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
                          control: CGPoint(x: rect.maxX - top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - top, y: rect.minY))
        if closed { path.closeSubpath() }
        return path
    }
}

private let secondary = Color.white.opacity(0.6)

/// Vert au chargeur ; orange puis rouge quand il faut le brancher.
private func chargeColor(_ battery: BatteryState) -> Color {
    if battery.plugged { return Color.green }
    if battery.percent <= 10 { return Color.red }
    return battery.percent <= 20 ? Color.orange : Color.white
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var film = Film.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Vrai tant que le panneau est là, fermeture comprise.
    @LocalState private var lingering = false

    private var expanded: Bool { model.state == .open }

    private var shape: NotchShape {
        if let r = film.radii { return NotchShape(top: r[0], bottom: r[1]) }
        if expanded { return NotchShape(top: 10, bottom: 24) }
        return NotchShape(top: 6, bottom: model.banner == nil ? 10 : 16)
    }

    /// Une alerte de batterie est affichée à côté de l'encoche fermée.
    private var alerting: Bool {
        guard model.state == .activity, case .charge? = model.activity else { return false }
        return true
    }

    /// La bande descend et remonte avec le même élan que les ailes.
    private var drop: Animation { reduceMotion ? .easeInOut(duration: 0.2) : Springs.wings }

    /// Le panneau reste le temps de rentrer dans l'encoche, puis quitte la hiérarchie.
    @MainActor private func linger() async {
        if !expanded { try? await Task.sleep(nanoseconds: Springs.tuck) }
        if !Task.isCancelled { lingering = expanded }
    }

    /// Ouvrir, fermer et déployer les ailes n'ont pas le même caractère.
    private var morph: Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        if expanded { return Springs.open }
        return model.leaving || model.state == .closed ? Springs.close : Springs.wings
    }

    var body: some View {
        let size = model.shapeSize
        ZStack(alignment: .top) {
            // Sous la forme noire : seul le bord extérieur du contour dépasse, et il
            // passe donc aussi sous la vraie encoche.
            if let battery = model.battery {
                BatteryOutline(battery: battery, shape: shape, shown: alerting)
            }
            shape.fill(Color.black)
                .shadow(color: Color.black.opacity(film.shadow ?? (expanded ? 0.45 : 0)), radius: 14, y: 8)
            // Un liseré à peine visible sous le panneau, pour le détacher d'un fond sombre.
            shape.stroke(LinearGradient(colors: [Color.clear, Color.white.opacity(0.13)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .opacity(film.shadow.map { $0 / 0.45 } ?? (expanded ? 1 : 0))
            content(size)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture { if !expanded { model.setOpen(true) } }
        .animation(morph, value: model.state)
        .animation(drop, value: model.banner != nil)
        .task(id: expanded) { await linger() }
        .animation(reduceMotion ? nil : Springs.peek, value: model.hovering)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .foregroundStyle(Color.white)
        // L'app est en français : les dates aussi.
        .environment(\.locale, Locale(identifier: "fr_FR"))
        .transaction { change in
            if film.on { change.animation = nil; change.disablesAnimations = true }
        }
    }

    /// À la fermeture du panneau, les ailes attendent qu'il soit presque rentré.
    private func wingsFade(_ wings: Bool) -> Animation? {
        if reduceMotion { return nil }
        if !wings { return Animation.easeIn(duration: 0.16) }
        let delay: Double = model.leaving ? 0.14 : 0.07
        return Animation.easeOut(duration: 0.2).delay(delay)
    }

    private func content(_ size: CGSize) -> some View {
        let geometry = model.geometry
        let wings = model.state == .activity
        // Les ailes suivent la forme : elles sortent de l'encoche et y rentrent.
        let width = film.on || model.state == .open ? geometry.activitySize.width
            : model.state == .closed ? geometry.notch.width : size.width
        let fade = wingsFade(wings)
        return ZStack(alignment: .top) {
            // Toujours là, même encoche fermée : sinon elles s'effaçaient sur place.
            ActivityStrip(model: model)
                .animation(fade) { $0.opacity(film.wings ?? (wings ? 1 : 0)) }
                .frame(width: width, height: geometry.notch.height)
            if let banner = model.banner {
                BannerStrip(banner: banner)
                    .frame(width: size.width, height: NotchGeometry.bannerHeight)
                    .padding(.top, geometry.notch.height)
                    .opacity(film.banner ?? 1)
                    .transition(Materialize.appear(delay: 0.06, reduced: reduceMotion))
            }
            if expanded || (film.on ? film.panel : lingering) {
                OpenPanel(model: model)
                    .frame(width: geometry.openedSize.width, height: geometry.openedSize.height, alignment: .top)
                    .modifier(FollowsNotch(open: expanded, reduced: reduceMotion))
                    .transition(.identity)
            }
        }
    }
}

// MARK: De chaque côté de l'encoche

struct ActivityStrip: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Le même écart au bord noir des deux côtés : chaque contenu est calé vers l'extérieur.
    static let inset: CGFloat = 16

    /// L'activité en cours, ou celle qui est en train de rentrer dans l'encoche.
    private var shown: Activity? { model.activity ?? model.lastActivity }

    /// Change quand ce qui s'affiche change de nature.
    private var kind: String {
        switch shown {
        case .level(let notice)?: return notice.kind.rawValue
        case .video?: return "video"
        case .charge?: return "charge"
        case .music?: return "music"
        case .none: return ""
        }
    }

    var body: some View {
        let swap = Materialize.appear(delay: 0.05, reduced: reduceMotion)
        HStack(spacing: 0) {
            ZStack(alignment: .leading) { leading.id(kind).transition(swap) }
                .frame(width: NotchGeometry.wing - Self.inset, alignment: .leading)
                .padding(.leading, Self.inset)
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) { trailing.id(kind).transition(swap) }
                .frame(width: NotchGeometry.wing - Self.inset, alignment: .trailing)
                .padding(.trailing, Self.inset)
        }
        .frame(height: model.geometry.notch.height)
        .animation(Springs.content, value: kind)
    }

    @ViewBuilder private var leading: some View {
        switch shown {
        case .level(let notice)?:
            Image(systemName: notice.symbol).font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .animation(.snappy(duration: 0.25), value: notice.symbol)
        case .video(let video)?:
            Image(systemName: video.symbol).font(.system(size: 13, weight: .semibold))
        case .charge(let battery)?:
            Image(systemName: chargeSymbol(battery))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(chargeColor(battery))
        case .music?:
            CoverArt(model: model, size: 22, visible: model.state == .activity)
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var trailing: some View {
        switch shown {
        case .level(let notice)?:
            Capsule().fill(Color.white.opacity(0.22))
                .frame(width: 28, height: 5)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.white).frame(width: max(5, 28 * CGFloat(notice.value)))
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.9), value: notice.value)
        case .video(let video)?:
            Text(verbatim: video.amount)
                .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.2), value: video.amount)
                .lineLimit(1).minimumScaleFactor(0.8)
        case .charge(let battery)?:
            Text(verbatim: "\(battery.percent) %")
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(battery.plugged ? Color.white : chargeColor(battery))
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.8)
        case .music?:
            Equalizer(meter: model.meter, style: model.spectrumStyle, tint: model.tint,
                      moving: model.state == .activity && model.track?.playing == true)
        case .none:
            EmptyView()
        }
    }

    private func chargeSymbol(_ battery: BatteryState) -> String {
        if battery.plugged { return "bolt.fill" }
        return battery.percent <= 20 ? "battery.25" : "battery.50"
    }
}

// MARK: Autour de l'encoche

/// Pendant une alerte de batterie : un fin contour autour de l'encoche. Sa partie vive fait
/// d'abord le tour complet, puis redescend jusqu'au niveau de la batterie.
struct BatteryOutline: View {
    let battery: BatteryState
    @ObservedObject var film = Film.shared
    let shape: NotchShape
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// La partie vive, de 0 (rien) à 1 (le tour complet).
    @LocalState private var lit: CGFloat = 0

    private var level: CGFloat { CGFloat(min(max(battery.percent, 0), 100)) / 100 }

    /// Change à chaque nouvelle alerte, pour rejouer le tour : chargeur, 20 %, 10 %.
    private var alert: Int {
        guard shown else { return 0 }
        if battery.plugged { return 1 }
        if battery.percent <= 10 { return 2 }
        return battery.percent <= 20 ? 3 : 4
    }

    var body: some View {
        let edge = NotchShape(top: shape.top, bottom: shape.bottom, closed: false)
        let color = chargeColor(battery)
        let style = StrokeStyle(lineWidth: 3, lineCap: .round)    // la moitié reste sous le noir
        ZStack {
            edge.stroke(color.opacity(0.35), style: style)
            edge.trim(from: 0, to: film.lit ?? lit).stroke(color, style: style)
        }
        .animation(.easeOut(duration: shown ? 0.3 : 0.14)) { $0.opacity(shown ? 1 : 0) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: alert) { await sweep() }
    }

    /// Le tour complet, un court temps d'arrêt, puis le niveau réel.
    @MainActor private func sweep() async {
        if film.on { return }
        guard shown else {
            // Il s'efface tel qu'il est, puis repart de zéro pour la fois suivante.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { lit = 0 }
            return
        }
        if reduceMotion {
            lit = level
            return
        }
        lit = 0
        try? await Task.sleep(nanoseconds: 150_000_000)     // l'encoche finit de s'ouvrir
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.65)) { lit = 1 }
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.6)) { lit = level }
    }
}

// MARK: Sous l'encoche

/// La bande : le titre qui vient de changer, ou la position dans la vidéo.
struct BannerStrip: View {
    let banner: Banner

    var body: some View {
        ZStack {
            switch banner {
            case .song(let title, let artist):
                song(title, artist).id(title + artist).transition(.opacity)
            case .video(let current, let duration):
                video(current, duration).transition(.opacity)
            }
        }
        .padding(.horizontal, ActivityStrip.inset)   // aligné avec ce qui est au-dessus
        .padding(.bottom, 4)
        .animation(.easeInOut(duration: 0.25), value: banner)
    }

    private func song(_ title: String, _ artist: String) -> some View {
        HStack(spacing: 7) {
            Text(title).fontWeight(.semibold).layoutPriority(1)
            if !artist.isEmpty { Text(artist).foregroundStyle(secondary) }
        }
        .lineLimit(1)
        .font(.system(size: 11.5))
    }

    private func video(_ current: Double, _ duration: Double) -> some View {
        HStack(spacing: 8) {
            Text(playClock(current))
            ProgressLine(fraction: current / duration, color: Color.white).frame(height: 4)
            Text(playClock(duration)).foregroundStyle(secondary)
        }
        .font(.system(size: 10, weight: .semibold).monospacedDigit())
    }
}

/// Une ligne d'avancement, remplie jusqu'à `fraction`.
struct ProgressLine: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { space in
            let width = space.size.width * CGFloat(min(1, max(0, fraction)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(color).frame(width: max(space.size.height, width))
            }
        }
    }
}

// MARK: Le panneau ouvert

struct OpenPanel: View {
    @ObservedObject var model: NotchModel

    private static let margin: CGFloat = 22

    /// Qui prend quelle largeur : les cartes gardées se partagent tout le panneau.
    private var plan: PanelLayout {
        PanelLayout.make(width: model.geometry.openedSize.width - 2 * Self.margin,
                         music: model.showMusic, middle: model.mirrorOn || model.showFiles,
                         agenda: model.showAgenda, mirror: model.showMirror)
    }

    var body: some View {
        let plan = self.plan
        VStack(spacing: 8) {
            header.modifier(Reveal(order: 0))
            HStack(spacing: PanelLayout.gap) {
                if model.showMusic {
                    MusicCard(model: model, wide: plan.music > PanelLayout.compactMusic)
                        .frame(width: plan.music).modifier(Reveal(order: 1))
                }
                if model.mirrorOn {
                    MirrorCard(camera: model.camera, model: model)
                        .frame(width: plan.middle)
                        .modifier(Reveal(order: 2))
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                } else if model.showFiles {
                    FilesCard(model: model, thumbnails: model.thumbnails, roomy: plan.middle >= 400)
                        .frame(width: plan.middle)
                        .modifier(Reveal(order: 2))
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
                if plan.side > 0 {
                    SideColumn(model: model, width: plan.side)
                        .frame(width: plan.side).modifier(Reveal(order: 3))
                }
                if plan.isEmpty {
                    emptyCard.modifier(Reveal(order: 1))
                }
            }
            .frame(height: NotchGeometry.openArea.height - 22)
            .animation(Springs.content, value: model.mirrorOn)
        }
        .padding(.horizontal, Self.margin)
        .padding(.bottom, 14)
    }

    /// Tout est désactivé : autant le dire, et mener aux réglages.
    private var emptyCard: some View {
        VStack(spacing: 8) {
            Text("Aucune carte n'est activée").font(.system(size: 12, weight: .medium))
                .foregroundStyle(secondary)
            PillButton(title: "Choisir les cartes", symbol: "gearshape") { model.openSettings() }
        }
        .card(edge: false)
    }

    private var header: some View {
        let side = max(0, (model.geometry.openedSize.width - model.geometry.notch.width) / 2 - 30)
        return HStack(spacing: 0) {
            Text(Date(), format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(width: side, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                if model.showBattery, let battery = model.battery {
                    HStack(spacing: 4) {
                        Image(systemName: batterySymbol(battery))
                        Text(verbatim: "\(battery.percent) %").monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                Button { model.openSettings() } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 13))
                }
                .buttonStyle(LivelyButtonStyle(grow: 1.2))
                .help("Réglages de Lucarne")
            }
            .frame(width: side, alignment: .trailing)
        }
        .frame(height: model.geometry.notch.height)
    }

    private func batterySymbol(_ battery: BatteryState) -> String {
        if battery.plugged { return "bolt.fill" }
        if battery.percent > 75 { return "battery.100" }
        if battery.percent > 50 { return "battery.75" }
        if battery.percent > 25 { return "battery.50" }
        return "battery.25"
    }
}

private extension View {
    /// Une carte du panneau ; avec une couleur, elle s'en teinte depuis le coin.
    func card(tint: RGB? = nil, edge: Bool = true) -> some View {
        padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CardBackground(tint: tint, edge: edge))
    }
}

private struct CardBackground: View {
    let tint: RGB?
    let edge: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let plain = Color.white.opacity(0.09)
        let top: Color = tint.map { Color($0).opacity(0.34) } ?? plain
        let bottom: Color = tint.map { Color($0).opacity(0.08) } ?? plain
        ZStack {
            // L'identité suit la couleur : l'ancienne teinte fond dans la nouvelle.
            shape.fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                .id(tint)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.6), value: tint)
        .overlay(shape.strokeBorder(
            LinearGradient(colors: [Color.white.opacity(edge ? 0.12 : 0), Color.clear],
                           startPoint: .top, endPoint: .center), lineWidth: 0.75))
    }
}

/// Un petit bouton rond.
private struct RoundButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 28
    var tint: RGB? = nil
    let action: () -> Void

    var body: some View {
        let fill: Color = tint.map { Color($0) } ?? Color.white.opacity(0.13)
        return Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(tint == nil ? Color.white : Color.black)
                .background(Circle().fill(fill))
                .contentShape(Circle())
                .animation(.snappy(duration: 0.25), value: symbol)
        }
        .buttonStyle(LivelyButtonStyle())
        .help(help)
    }
}

private struct PillButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(Color.white.opacity(0.13)))
                .contentShape(Capsule())
        }
        .buttonStyle(LivelyButtonStyle(grow: 1.05))
    }
}

struct MusicCard: View {
    @ObservedObject var model: NotchModel
    /// Elle a plus que sa place habituelle : la pochette prend toute la hauteur.
    var wide = false

    var body: some View {
        Group {
            if wide { large } else { compact }
        }
        .animation(.easeOut(duration: 0.25), value: model.playback == nil)
        .card(tint: model.track == nil ? nil : model.tint)
        // La lumière de la pochette ne déborde pas sur le noir du panneau.
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var large: some View {
        HStack(spacing: 14) {
            BigCover(model: model, meter: model.meter, size: 134)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.track?.title ?? "Aucun morceau")
                        .font(.system(size: 16, weight: .semibold)).lineLimit(2)
                        .contentTransition(.opacity)
                    Text(details)
                        .font(.system(size: 12)).foregroundStyle(secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
                .layoutPriority(1)
                .animation(.easeInOut(duration: 0.3), value: model.track?.title)
                Spacer(minLength: 4)
                if let playback = model.playback, model.track != nil {
                    SeekBar(model: model, playback: playback).transition(.opacity)
                    Spacer(minLength: 4)
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) { controls }
                    Spacer(minLength: 0)
                    if model.track != nil && model.controlsAllowed {
                        spectrum(height: 24).frame(width: 72, alignment: .trailing)
                    }
                }
                .frame(minHeight: 36)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func spectrum(height: CGFloat) -> some View {
        Equalizer(meter: model.meter, style: model.spectrumStyle, tint: model.tint,
                  moving: model.track?.playing == true, height: height, large: true)
            .contentShape(Rectangle())
            .onTapGesture { model.spectrumStyle = model.spectrumStyle.next }
            .help("\(model.spectrumStyle.name) : clique pour changer de style")
    }

    private var compact: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                BigCover(model: model, meter: model.meter)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.track?.title ?? "Aucun morceau")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(2)
                        .layoutPriority(1)     // un long titre garde sa deuxième ligne
                        .contentTransition(.opacity)
                    Text(subtitle)
                        .font(.system(size: 10)).foregroundStyle(secondary).lineLimit(1)
                        .contentTransition(.opacity)
                    Spacer(minLength: 0)
                    if model.track != nil { spectrum(height: 20) }
                }
                .frame(height: 68, alignment: .top)
                .animation(.easeInOut(duration: 0.3), value: model.track?.title)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 4)
            if let playback = model.playback, model.track != nil {
                SeekBar(model: model, playback: playback).transition(.opacity)
                Spacer(minLength: 4)
            }
            controls
        }
    }

    @ViewBuilder private var controls: some View {
        if model.track == nil && !model.canPressKeys {
            // Sans morceau, deux boutons sur trois ne feraient rien.
            PillButton(title: "Ouvrir Musique", symbol: "music.note") { model.openMusic() }
        } else if model.controlsAllowed {
            HStack(spacing: 14) {
                RoundButton(symbol: "backward.fill", help: "Précédent") { model.press(.previous) }
                RoundButton(symbol: model.track?.playing == true ? "pause.fill" : "play.fill",
                            help: "Lecture ou pause", size: 36,
                            tint: model.track == nil ? nil : model.tint) { model.press(.playPause) }
                RoundButton(symbol: "forward.fill", help: "Suivant") { model.press(.next) }
            }
        } else {
            PillButton(title: "Autoriser les boutons", symbol: "lock.shield") {
                model.openPrivacySettings("Automation")
            }
            Text("Dans Automatisation, sous Lucarne.")
                .font(.system(size: 9)).foregroundStyle(secondary)
        }
    }

    private var subtitle: String {
        guard let track = model.track else { return "Musique ou Spotify" }
        return track.artist.isEmpty ? track.source : track.artist
    }

    /// En grand, l'album tient à côté de l'artiste.
    private var details: String {
        guard let track = model.track, !track.album.isEmpty, track.album != track.title else { return subtitle }
        return "\(subtitle) · \(track.album)"
    }
}

/// Où en est le morceau : on clique ou on glisse sur la ligne pour sauter.
private struct SeekBar: View {
    @ObservedObject var model: NotchModel
    let playback: Playback
    @LocalState private var held: Double? = nil     // la part tenue sous la souris
    @LocalState private var hovering = false

    var body: some View {
        Group {
            if Film.shared.on { row(at: 0) } else {
                TimelineView(.periodic(from: Date(), by: 0.5)) { timeline in
                    row(at: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(height: 12)
        .onHover { hovering = $0 }
    }

    private func row(at time: Double) -> some View {
        let shown = held.map { $0 * playback.duration } ?? playback.position(at: time)
        return HStack(spacing: 6) {
            Text(playClock(shown)).frame(width: 30, alignment: .leading)
            line(shown / playback.duration)
            Text(playClock(playback.duration)).frame(width: 30, alignment: .trailing)
        }
        .font(.system(size: 9, weight: .medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(0.7)
        .foregroundStyle(secondary)
    }

    private func line(_ fraction: Double) -> some View {
        let thick: CGFloat = hovering || held != nil ? 6 : 4
        return GeometryReader { space in
            ProgressLine(fraction: fraction, color: Color(model.tint.lighter(0.35)))
                .frame(height: thick)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(drag(width: space.size.width))
        }
        .animation(.easeOut(duration: 0.15), value: thick)
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                model.seeking = true
                held = min(1, max(0, Double(value.location.x / max(1, width))))
            }
            .onEnded { _ in
                if let held = held { model.seek(to: held * playback.duration) }
                held = nil
                model.seeking = false
            }
    }
}

/// La grande pochette : elle respire avec les graves et éclaire la carte de ses couleurs.
/// Carrée, elle recule en pause comme dans Musique ; en disque, c'est le bras qui se relève.
private struct BigCover: View {
    @ObservedObject var film = Film.shared
    @ObservedObject var model: NotchModel
    @ObservedObject var meter: LevelMeter
    var size: CGFloat = 68

    var body: some View {
        // Une grande pochette respire moins fort, sinon elle sautille.
        let bass = CGFloat(meter.bars.first ?? 0) * (size > 100 ? 0.6 : 1)
        let known = model.track != nil
        let playing = model.track?.playing == true
        let light: Double = !known ? 0 : playing ? 0.35 + 0.45 * Double(bass) : 0.18
        let scale: CGFloat = model.coverStyle != .square ? 1 + 0.012 * bass
            : !known || playing ? 1 + 0.045 * bass : 0.86
        return CoverArt(model: model, size: size)
            .scaleEffect(scale)
            .background(
                glow
                    .scaleEffect(1 + 0.14 * bass)
                    .opacity(light)
            )
            .animation(Springs.frame, value: bass)
            .animation(.spring(response: 0.45, dampingFraction: 0.68), value: playing)
            .contentShape(Rectangle())
            .onTapGesture { model.coverStyle = model.coverStyle.next }
            .help("\(model.coverStyle.name) : clique pour changer de style")
    }

    /// La pochette elle-même, très floutée, un peu plus bas : une lumière, pas un halo.
    @ViewBuilder private var glow: some View {
        let grown = size / 68
        if film.on, let image = model.cover {
            let radius = 7 + 8 * grown
            let side = 62 * grown
            Image(nsImage: film.glow(image, side: side, corner: model.coverStyle == .vinyl ? 31 * grown : 12 * grown,
                                     radius: radius))
                .resizable().frame(width: side + 6 * radius, height: side + 6 * radius)
                .offset(y: 3 + 4 * grown)
        } else {
        ZStack {
            if let image = model.cover {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: 62 * grown, height: 62 * grown)
                    .clipped()
                    .id(ObjectIdentifier(image))
                    .transition(.opacity)
            } else {
                Color(model.tint).frame(width: 56 * grown, height: 56 * grown)
                    .transition(.opacity)
            }
        }
        // Ronde sous le vinyle, pour que la lumière suive la forme du disque.
        .clipShape(RoundedRectangle(cornerRadius: model.coverStyle == .vinyl ? 31 * grown : 12 * grown))
        .blur(radius: 7 + 8 * grown)
        .saturation(1.4)
        .offset(y: 3 + 4 * grown)
        .animation(.easeInOut(duration: 0.6), value: model.cover.map { ObjectIdentifier($0) })
        }
    }
}

struct FilesCard: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var film = Film.shared
    @ObservedObject var thumbnails: Thumbnails
    /// La carte est très large : les aperçus grandissent.
    var roomy = false

    var body: some View {
        VStack(spacing: 6) {
            if model.shelf.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 22))
                    Text("Glisse des fichiers ici").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Une zone de défilement suit mal les animations : seulement quand ça déborde.
                ViewThatFits(in: .horizontal) {
                    tiles.frame(maxWidth: .infinity, alignment: roomy ? .center : .leading)
                    ScrollView(.horizontal, showsIndicators: false) { tiles }
                }
                .frame(maxHeight: .infinity)
                HStack {
                    PillButton(title: "AirDrop", symbol: "square.and.arrow.up") { model.airDrop() }
                    Spacer(minLength: 0)
                    PillButton(title: "Vider", symbol: "trash") { model.clearShelf() }
                }
            }
        }
        .card(edge: false)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(model.dropping ? 0.9 : 0.22),
                              style: StrokeStyle(lineWidth: model.dropping ? 2 : 1, dash: [5, 4]))
        )
        .scaleEffect(model.dropping ? 1.025 : 1)
        .animation(Springs.peek, value: model.dropping)
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            ForEach(model.shelf, id: \.self) { file in
                tile(file).scaleEffect(film.tile(model.shelf.firstIndex(of: file) ?? 0))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.top, 2)
        .animation(Springs.content, value: model.shelf)
    }

    private func tile(_ file: URL) -> some View {
        VStack(spacing: 3) {
            Group {
                if let image = thumbnails.image(file) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc.fill").font(.system(size: roomy ? 36 : 26))
                }
            }
            .frame(width: roomy ? 64 : 46, height: roomy ? 64 : 46)
            Text(file.lastPathComponent)
                .font(.system(size: roomy ? 10 : 9)).lineLimit(roomy ? 2 : 1).truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(width: roomy ? 80 : 58)
        }
        .overlay(alignment: .topTrailing) {
            Button { model.remove(file) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color(white: 0.25))
            }
            .buttonStyle(LivelyButtonStyle(grow: 1.25))
            .help("Retirer de l'encoche (le fichier n'est pas supprimé)")
        }
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(file) }
        .help(file.lastPathComponent)
    }
}

/// L'agenda et le bouton du miroir : empilés, ou côte à côte quand le panneau est à eux.
struct SideColumn: View {
    @ObservedObject var model: NotchModel
    let width: CGFloat

    private var alone: Bool { width > 300 }

    var body: some View {
        if alone {
            HStack(spacing: PanelLayout.gap) {
                if model.showAgenda {
                    AgendaCard(model: model,
                               width: width - (model.showMirror ? PanelLayout.narrowSide + PanelLayout.gap : 0))
                }
                if model.showMirror {
                    mirrorButton(tall: true)
                        .frame(width: model.showAgenda ? PanelLayout.narrowSide : nil)
                }
            }
        } else {
            VStack(spacing: 8) {
                if model.showAgenda {
                    AgendaCard(model: model, width: width, rows: model.showMirror ? 2 : 3)
                }
                if model.showMirror {
                    mirrorButton(tall: !model.showAgenda)
                        .frame(height: model.showAgenda ? 46 : nil)
                }
            }
        }
    }

    private func mirrorButton(tall: Bool) -> some View {
        let title = model.mirrorOn ? "Fermer" : "Miroir"
        return Button { model.mirrorOn.toggle() } label: {
            Group {
                if tall {
                    VStack(spacing: 7) {
                        Image(systemName: "camera.fill").font(.system(size: 22))
                        Text(title).font(.system(size: 13, weight: .semibold))
                        if alone && !model.showAgenda {
                            Text("Clique pour te voir").font(.system(size: 11)).foregroundStyle(secondary)
                        }
                    }
                } else {
                    Label(title, systemImage: "camera.fill").font(.system(size: 11, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(model.mirrorOn ? 0.22 : 0.09)))
            .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle(grow: 1.03))
    }
}

private let agendaRed = Color(red: 1, green: 0.45, blue: 0.4)

/// L'heure seule aujourd'hui ; avec le jour sinon.
private func startFormat(_ date: Date) -> Date.FormatStyle {
    if Calendar.current.isDateInToday(date) { return Date.FormatStyle.dateTime.hour().minute() }
    return Date.FormatStyle.dateTime.weekday(.abbreviated).hour().minute()
}

/// Le prochain rendez-vous ; avec plus de place, les suivants aussi.
struct AgendaCard: View {
    @ObservedObject var model: NotchModel
    let width: CGFloat
    var rows = 3

    var body: some View {
        content.card()
    }

    @ViewBuilder private var content: some View {
        switch model.agendaAccess {
        case .unknown:
            VStack(spacing: 8) {
                if width > 300 {
                    Text("Tes prochains rendez-vous ici").font(.system(size: 12)).foregroundStyle(secondary)
                }
                PillButton(title: "Mon agenda", symbol: "calendar") { model.askAgenda() }
            }
        case .refused:
            VStack(spacing: 5) {
                Text("Agenda non autorisé").font(.system(size: 10)).foregroundStyle(secondary)
                PillButton(title: "Réglages", symbol: "gearshape") { model.openPrivacySettings("Calendars") }
            }
        case .granted:
            if width > 300 {
                wide
            } else if width > PanelLayout.narrowSide {
                list(Array(model.events.prefix(rows)))
            } else {
                narrow
            }
        }
    }

    private var narrow: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let event = model.events.first {
                Text(event.start, format: startFormat(event.start))
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(agendaRed)
                Text(event.title).font(.system(size: 11, weight: .medium)).lineLimit(3)
            } else {
                Text("Rien dans les 48 heures").font(.system(size: 11)).foregroundStyle(secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var wide: some View {
        if let next = model.events.first {
            let later = Array(model.events.dropFirst().prefix(3))
            HStack(alignment: .top, spacing: 16) {
                hero(next).frame(maxWidth: .infinity, alignment: .leading)
                if !later.isEmpty {
                    list(later).frame(width: min(220, width * 0.42))
                }
            }
            .padding(.horizontal, 4)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "calendar").font(.system(size: 22))
                Text("Rien dans les 48 heures").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(secondary)
        }
    }

    /// Le prochain, en grand : dans combien de temps, quoi, et jusqu'à quand.
    private func hero(_ event: NextEvent) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(AgendaText.soon(start: event.start, end: event.end, now: Date()))
                .font(.system(size: 12, weight: .bold)).foregroundStyle(agendaRed)
            Text(event.title).font(.system(size: 17, weight: .semibold)).lineLimit(3)
            HStack(spacing: 4) {
                Text(event.start, format: startFormat(event.start))
                Text(verbatim: "–")
                Text(event.end, format: .dateTime.hour().minute())
            }
            .font(.system(size: 12).monospacedDigit()).foregroundStyle(secondary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private func list(_ events: [NextEvent]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if events.isEmpty {
                Text("Rien dans les 48 heures").font(.system(size: 11)).foregroundStyle(secondary)
            }
            ForEach(events.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 1) {
                    Text(events[index].start, format: startFormat(events[index].start))
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(agendaRed)
                    Text(events[index].title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MirrorCard: View {
    @ObservedObject var camera: CameraMirror
    @ObservedObject var model: NotchModel

    var body: some View {
        Group {
            if Film.shared.on {
                // Remplacée au montage par l'image de la caméra.
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 1, green: 0, blue: 1))
            } else {
            switch camera.state {
            case .running:
                if let picture = camera.picture {
                    CameraPreview(picture: picture)
                        .id(ObjectIdentifier(picture))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            case .denied:
                VStack(spacing: 6) {
                    Text("Caméra non autorisée").font(.system(size: 11))
                    PillButton(title: "Réglages", symbol: "gearshape") { model.openPrivacySettings("Camera") }
                }
                .card()
            case .missing:
                Text("Aucune caméra trouvée").font(.system(size: 11)).card()
            case .failed:
                VStack(spacing: 6) {
                    Text("La caméra ne répond pas").font(.system(size: 11))
                    PillButton(title: "Réessayer", symbol: "arrow.clockwise") { camera.retry() }
                    PillButton(title: "Voir le détail", symbol: "doc.text") {
                        NSWorkspace.shared.open(MirrorLog.file)
                    }
                }
                .card()
            case .off, .starting:
                Text("Caméra en préparation…").font(.system(size: 11)).foregroundStyle(secondary).card()
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
