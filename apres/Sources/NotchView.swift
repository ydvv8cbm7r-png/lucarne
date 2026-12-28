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

    /// Une encoche trop basse pour ses deux arrondis les réduit ensemble.
    static func fit(top: CGFloat, bottom: CGFloat, height: CGFloat) -> CGFloat {
        top + bottom > height && height > 0 ? height / (top + bottom) : 1
    }

    func path(in rect: CGRect) -> Path {
        let fit = Self.fit(top: self.top, bottom: self.bottom, height: rect.height)
        let top = self.top * fit, bottom = self.bottom * fit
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

/// Les couleurs du contour lumineux.
private enum Tone {
    static let green = RGB(r: 0.20, g: 0.84, b: 0.36)
    static let orange = RGB(r: 1, g: 0.62, b: 0.10)
    static let red = RGB(r: 1, g: 0.27, b: 0.23)
    static let white = RGB(r: 0.88, g: 0.92, b: 1)
    static let amber = RGB(r: 1, g: 0.72, b: 0.3)
    static let rose = RGB(r: 1, g: 0.45, b: 0.4)

    static func level(_ percent: Int, healthy: RGB) -> RGB {
        percent <= 10 ? red : percent <= 20 ? orange : healthy
    }
}

/// Le chiffre d'un casque : blanc, puis orange et rouge quand il se vide.
private func earColor(_ percent: Int) -> Color {
    percent <= 10 ? Color.red : percent <= 20 ? Color.orange : Color.white
}

/// Vert au chargeur ; orange puis rouge quand il faut le brancher.
private func chargeColor(_ battery: BatteryState) -> Color {
    if battery.plugged { return Color.green }
    if battery.percent <= 10 { return Color.red }
    return battery.percent <= 20 ? Color.orange : Color.white
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Vrai tant que le panneau est là, fermeture comprise.
    @LocalState private var lingering = false

    private var expanded: Bool { model.state == .open }

    private var shape: NotchShape {
        switch model.state {
        case .open: return NotchShape(top: 10, bottom: 24)
        // Évasée en haut : elle sort du bord de l'écran d'un seul geste, sans angle.
        case .activity: return NotchShape(top: 12, bottom: model.banner == nil ? 14 : 18)
        // Cachée derrière la vraie encoche.
        case .closed: return NotchShape(top: 6, bottom: 10)
        }
    }

    /// Une alerte (batterie, minuteur, rendez-vous) est affichée à côté de l'encoche fermée.
    private var alerting: Bool { model.state == .activity && model.activity?.isAlert == true }

    /// La musique s'entend et se voit : le halo peut battre.
    private var glowing: Bool {
        guard model.track?.playing == true else { return false }
        return expanded || (model.state == .activity && (model.activity == .music || model.activity == .timer))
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
            if model.halo && model.showMusic && model.musicWings && model.track != nil && !reduceMotion {
                Halo(meter: model.meter, tint: model.tint, shape: shape, shown: glowing)
            }
            if let alert = model.lastAlert {
                AlertOutline(alert: alert, shape: shape, shown: alerting)
            }
            shape.fill(Color.black)
                .shadow(color: Color.black.opacity(expanded ? 0.45 : 0), radius: 14, y: 8)
            // Un liseré à peine visible sous le panneau, pour le détacher d'un fond sombre.
            shape.stroke(LinearGradient(colors: [Color.clear, Color.white.opacity(0.13)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .opacity(expanded ? 1 : 0)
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
        let width = model.state == .open ? geometry.activitySize.width
            : model.state == .closed ? geometry.notch.width : size.width
        let fade = wingsFade(wings)
        return ZStack(alignment: .top) {
            // Toujours là, même encoche fermée : sinon elles s'effaçaient sur place.
            ActivityStrip(model: model)
                .animation(fade) { $0.opacity(wings ? 1 : 0) }
                .frame(width: width, height: geometry.notch.height)
            if let banner = model.banner {
                BannerStrip(banner: banner)
                    .frame(width: size.width, height: NotchGeometry.bannerHeight)
                    .padding(.top, geometry.notch.height)
                    .transition(Materialize.appear(delay: 0.06, reduced: reduceMotion))
            }
            if expanded || lingering {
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
    static let inset: CGFloat = 22

    /// L'activité en cours, ou celle qui est en train de rentrer dans l'encoche.
    private var shown: Activity? { model.activity ?? model.lastActivity }

    /// Change quand ce qui s'affiche change de nature.
    private var kind: String { side + (covered ? "+" : "") }

    /// La pochette est à gauche : elle ne bouge pas quand le minuteur prend la place du spectre.
    private var covered: Bool { shown == .music || (shown == .timer && model.musicBeside) }

    private var side: String {
        switch shown {
        case .level(let notice)?: return notice.kind.rawValue
        case .video?: return "video"
        case .charge?: return "charge"
        case .sound?: return "sound"
        case .rung?: return "rung"
        case .event?: return "event"
        case .timer?: return "timer"
        case .music?: return "music"
        case .none: return ""
        }
    }

    var body: some View {
        let swap = Materialize.appear(delay: 0.05, reduced: reduceMotion)
        HStack(spacing: 0) {
            ZStack(alignment: .leading) { leading.id(covered ? "cover" : side).transition(swap) }
                .frame(width: NotchGeometry.wing - Self.inset, alignment: .leading)
                .padding(.leading, Self.inset)
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) { trailing.id(side).transition(swap) }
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
        case .sound(let sound)?:
            Image(systemName: sound.symbol).font(.system(size: 14, weight: .semibold))
        case .rung?:
            Image(systemName: "bell.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(timerAmber)
        case .event?:
            Image(systemName: "calendar").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(agendaRed)
        case .timer? where !model.musicBeside:
            if let countdown = model.countdown {
                TimelineView(.periodic(from: Date(), by: 1)) { timeline in
                    TimerRing(fraction: countdown.fraction(at: timeline.date.timeIntervalSinceReferenceDate),
                              width: 2.5)
                        .frame(width: 16, height: 16)
                }
            }
        case .music?, .timer?:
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
        case .sound(let sound)?:
            SoundMark(sound: sound)
        case .rung?:
            Text(verbatim: "Fini").font(.system(size: 11, weight: .semibold)).foregroundStyle(timerAmber)
        case .event(let event)?:
            TimelineView(.periodic(from: Date(), by: 5)) { timeline in
                Text(verbatim: "\(Reminder.minutes(to: event, now: timeline.date)) min")
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        case .timer?:
            if let countdown = model.countdown {
                TimerText(countdown: countdown, size: 11)
            }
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

/// À droite de l'annonce d'un casque : une coche, puis sa batterie dès qu'on la connaît.
private struct SoundMark: View {
    let sound: SoundOutput

    var body: some View {
        ZStack(alignment: .trailing) {
            if let level = sound.charge?.level {
                Text(verbatim: "\(level) %")
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(earColor(level))
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
            } else {
                Image(systemName: sound.link == .builtIn ? "speaker.wave.2.fill" : "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(sound.link == .builtIn ? Color.white : Color.green)
                    .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: sound.charge?.level)
    }
}

// MARK: Autour de l'encoche

/// La lumière de la pochette, qui bat autour de l'encoche avec les graves.
struct Halo: View {
    let meter: LevelMeter
    let tint: RGB
    let shape: NotchShape
    let shown: Bool

    var body: some View {
        GlowLayer(meter: meter, tint: tint, shape: shape, awake: shown)
            .animation(.easeOut(duration: shown ? 0.5 : 0.15)) { $0.opacity(shown ? 1 : 0) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Pendant une alerte : un néon autour de l'encoche. Sa partie vive fait d'abord le tour
/// complet ; pour une batterie, elle redescend ensuite jusqu'à son niveau.
struct AlertOutline: View {
    let alert: Activity
    let shape: NotchShape
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// La partie vive, de 0 (rien) à 1 (le tour complet), et le temps mis à y aller.
    @LocalState private var lit: CGFloat = 0
    @LocalState private var pace = 0.0

    /// La batterie dont parle l'alerte, s'il y en a une.
    private var percent: Int? {
        switch alert {
        case .charge(let battery): return min(max(battery.percent, 0), 100)
        case .sound(let sound): return sound.charge?.level
        default: return nil
        }
    }

    private var level: CGFloat { percent.map { CGFloat($0) / 100 } ?? 1 }

    private var color: RGB {
        switch alert {
        case .charge(let battery): return battery.plugged ? Tone.green : Tone.level(battery.percent, healthy: Tone.white)
        case .sound: return Tone.level(percent ?? 100, healthy: Tone.green)
        case .rung: return Tone.amber
        default: return Tone.rose
        }
    }

    /// Change à chaque nouvelle alerte, pour rejouer le tour : chargeur, 20 %, 10 %, minuteur…
    private var number: Int {
        guard shown else { return 0 }
        guard case .charge(let battery) = alert else {
            if case .sound = alert { return 7 }
            return color == Tone.amber ? 5 : 6
        }
        if battery.plugged { return 1 }
        if battery.percent <= 10 { return 2 }
        return battery.percent <= 20 ? 3 : 4
    }

    var body: some View {
        NeonLayer(color: color, shape: shape, lit: lit, pace: pace)
        .animation(.easeOut(duration: shown ? 0.3 : 0.14)) { $0.opacity(shown ? 1 : 0) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: number) { await sweep() }
    }

    /// Le tour complet, un court temps d'arrêt, puis le niveau réel.
    @MainActor private func sweep() async {
        guard shown else {
            // Il s'efface tel qu'il est, puis repart de zéro pour la fois suivante.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { (pace, lit) = (0, 0) }
            return
        }
        if reduceMotion {
            (pace, lit) = (0, level)
            return
        }
        (pace, lit) = (0, 0)
        try? await Task.sleep(nanoseconds: 150_000_000)     // l'encoche finit de s'ouvrir
        guard !Task.isCancelled else { return }
        (pace, lit) = (0.65, 1)
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard !Task.isCancelled else { return }
        (pace, lit) = (0.7, level)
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
            case .note(let title, let detail):
                note(title, detail).id(title).transition(.opacity)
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

    /// Ici c'est le détail qui compte : un nom trop long lui laisse la place.
    private func note(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 7) {
            Text(title).fontWeight(.semibold).truncationMode(.tail)
            if !detail.isEmpty {
                Text(detail).foregroundStyle(secondary).monospacedDigit().fixedSize()
                    .contentTransition(.numericText())
            }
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
                         music: model.showMusic, middle: model.mirrorOn || model.timerOpen || model.clipsOpen || model.showFiles,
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
                } else if model.timerOpen {
                    TimerCard(model: model)
                        .frame(width: plan.middle)
                        .modifier(Reveal(order: 2))
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                } else if model.clipsOpen {
                    ClipsCard(model: model)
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
            .animation(Springs.content, value: model.timerOpen)
            .animation(Springs.content, value: model.clipsOpen)
        }
        .padding(.horizontal, Self.margin)
        .padding(.bottom, 14)
    }

    /// Le casque connecté et sa batterie, quand on les connaît.
    private var earphones: (symbol: String, level: Int, help: String)? {
        guard model.showSound, let ear = model.earphones, let charge = ear.charge, let level = charge.level else { return nil }
        return (ear.symbol, level, "\(ear.name) : \(charge.full)")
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
            HStack(spacing: 11) {
                // La date se raccourcit pour laisser une place à la batterie du casque.
                Text(Date(), format: earphones == nil ? .dateTime.weekday(.wide).day().month(.wide)
                     : .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 12, weight: .semibold))
                if let ear = earphones {
                    HStack(spacing: 4) {
                        Image(systemName: ear.symbol).font(.system(size: 13, weight: .medium))
                        Text(verbatim: "\(ear.level) %").monospacedDigit().contentTransition(.numericText())
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(earColor(ear.level))
                    .help(ear.help)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ear.help)
                }
            }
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
                Button { model.awake.toggle() } label: {
                    Image(systemName: model.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(model.awake ? timerAmber : Color.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(LivelyButtonStyle(grow: 1.2))
                .help(model.awake ? "Fin de la pause café : l'écran peut s'éteindre" : "Pause café : garder l'écran allumé")
                if model.showClips {
                    Button { model.clipsOpen.toggle() } label: {
                        Image(systemName: model.clipsOpen ? "doc.on.clipboard.fill" : "doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(LivelyButtonStyle(grow: 1.2))
                    .help(model.clipsOpen ? "Fermer les copies récentes" : "Copies récentes")
                }
                if model.showTimer {
                    Button { model.timerOpen.toggle() } label: {
                        Image(systemName: "timer").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(model.timerOpen || model.countdown != nil ? timerAmber : Color.white)
                    }
                    .buttonStyle(LivelyButtonStyle(grow: 1.2))
                    .help(model.timerOpen ? "Fermer le minuteur" : "Minuteur")
                }
                Button { model.openSettings() } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 13))
                        .overlay(alignment: .topTrailing) { UpdateDot(shown: model.updateReady, size: 6).offset(x: 2, y: -2) }
                }
                .buttonStyle(LivelyButtonStyle(grow: 1.2))
                .help(model.updateReady ? "Réglages : une nouvelle version est prête" : "Réglages de Lucarne")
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
struct RoundButton: View {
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
            if model.coverFull, model.track != nil, model.cover != nil {
                full.transition(.opacity)
            } else {
                Group {
                    if wide { large } else { compact }
                }
                .card(tint: model.track == nil ? nil : model.tint)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.playback == nil)
        .animation(.easeInOut(duration: 0.35), value: model.coverFull)
        // La lumière de la pochette ne déborde pas sur le noir du panneau.
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// La pochette entière, ses couleurs prolongées sur toute la carte.
    private var full: some View {
        GeometryReader { space in
            let side = space.size.height, column = wide ? max(150, space.size.width - side) : space.size.width
            ZStack(alignment: .topTrailing) {
                StretchLayer(image: model.coverSheet)
                // Le texte reste lisible, même sur une pochette blanche. En large, la pochette garde ses vraies couleurs.
                if wide {
                    LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0),
                                           .init(color: .black.opacity(0.42), location: max(0, (column - 130) / space.size.width)),
                                           .init(color: .black.opacity(0.2), location: max(0, (column - 40) / space.size.width)),
                                           .init(color: .black.opacity(0), location: min(1, (column + 25) / space.size.width))],
                                   startPoint: .leading, endPoint: .trailing)
                } else {
                    LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.15), location: 0.3),
                                           .init(color: .black.opacity(0.58), location: 0.6), .init(color: .black.opacity(0.84), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                words(roomy: column > 330)
                    .padding(.leading, 14).padding(.trailing, wide ? 12 : 14).padding(.vertical, 11)
                    .frame(width: column, height: side)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RoundButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Écran d'ambiance", size: 22) { model.openAmbient() }
                    .background(Circle().fill(Color.black.opacity(0.35)))
                    .padding(9)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
        .animation(.easeInOut(duration: 0.3), value: model.track?.title)
    }

    private func words(roomy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !wide { Spacer(minLength: 22) }
            Text(model.track?.title ?? "")
                .font(.system(size: wide ? 18 : 13, weight: .bold)).lineLimit(2)
                .minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .layoutPriority(1)
            Text(wide ? details : subtitle)
                .font(.system(size: wide ? 12 : 10.5, weight: .medium)).foregroundStyle(Color.white.opacity(0.82)).lineLimit(1)
                .contentTransition(.opacity)
                .padding(.top, 1)
            if wide { Spacer(minLength: 2) }
            if let playback = model.playback {
                SeekBar(model: model, playback: playback, clear: true).padding(.top, 3).transition(.opacity)
            }
            HStack(spacing: 10) {
                VStack(alignment: wide ? .leading : .center, spacing: 2) { controls }
                if wide {
                    if roomy && model.controlsAllowed { LoudnessBar(model: model).padding(.leading, 8) }
                    Spacer(minLength: 0)
                    if model.controlsAllowed { spectrum(height: 22, tint: model.tint.lighter(0.45)) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 5)
        }
        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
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

    private func spectrum(height: CGFloat, tint: RGB? = nil) -> some View {
        Equalizer(meter: model.meter, style: model.spectrumStyle, tint: tint ?? model.tint,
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
                if wide, let mixed = model.shuffled {
                    Button { model.toggleShuffle() } label: {
                        Image(systemName: "shuffle").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(mixed ? Color(model.tint.lighter(0.45)) : Color.white.opacity(0.6))
                            .frame(width: 26, height: 26)
                            .overlay(alignment: .bottom) {
                                Circle().fill(Color(model.tint.lighter(0.45))).frame(width: 4, height: 4).opacity(mixed ? 1 : 0)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(LivelyButtonStyle(grow: 1.15))
                    .help(mixed ? "Lecture aléatoire activée" : "Lecture aléatoire")
                    .transition(.opacity)
                }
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
struct SeekBar: View {
    @ObservedObject var model: NotchModel
    let playback: Playback
    /// Posée sur une image : les temps en blanc.
    var clear = false
    @LocalState private var held: Double? = nil     // la part tenue sous la souris
    @LocalState private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.5)) { timeline in
            row(at: timeline.date.timeIntervalSinceReferenceDate)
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
        .foregroundStyle(clear ? Color.white.opacity(0.85) : secondary)
    }

    /// Entre deux lectures, la ligne avance sans à-coups ; tenue, elle suit la souris.
    private func line(_ fraction: Double) -> some View {
        let thick: CGFloat = hovering || held != nil ? 6 : 4
        return GeometryReader { space in
            ProgressLine(fraction: fraction, color: Color(model.tint.lighter(0.35)))
                .frame(height: thick)
                .animation(held == nil ? .linear(duration: 0.5) : nil, value: fraction)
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

/// Le volume du Mac, à glisser.
private struct LoudnessBar: View {
    @ObservedObject var model: NotchModel
    @LocalState private var held = false
    @LocalState private var hovering = false

    var body: some View {
        let thick: CGFloat = held || hovering ? 7 : 5
        HStack(spacing: 7) {
            Image(systemName: LevelNotice(kind: .volume, value: model.loudness).symbol)
                .font(.system(size: 11, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 18, alignment: .trailing)
            GeometryReader { space in
                ProgressLine(fraction: model.loudness, color: Color.white.opacity(0.95))
                    .frame(height: thick)
                    .animation(held ? nil : .easeOut(duration: 0.12), value: model.loudness)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            held = true
                            model.seeking = true      // l'encoche reste ouverte
                            model.setLoudness(Double(value.location.x / max(1, space.size.width)))
                        }
                        .onEnded { _ in held = false; model.seeking = false })
            }
            .frame(width: 84, height: 18)
        }
        .animation(.easeOut(duration: 0.15), value: thick)
        .onHover { hovering = $0 }
        .help("Volume du Mac")
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((model.loudness * 100).rounded())) %")
        .accessibilityAdjustableAction { way in model.setLoudness(model.loudness + (way == .increment ? 0.06 : -0.06)) }
    }
}

/// Les dernières copies : un clic les remet dans le presse-papiers.
struct ClipsCard: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Copies récentes").font(.system(size: 12, weight: .semibold)).foregroundStyle(secondary)
                Spacer(minLength: 0)
                if !model.clips.isEmpty { PillButton(title: "Vider", symbol: "trash") { model.clipboard.clear() } }
            }
            .frame(height: 24)
            if model.clips.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 20))
                    Text("Copie quelque chose, tu le retrouveras ici").font(.system(size: 11, weight: .medium))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(model.clips) { item in ClipRow(model: model, item: item) }
                    }
                    .animation(Springs.content, value: model.clips.map(\.id))
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .card(edge: false)
    }
}

private struct ClipRow: View {
    @ObservedObject var model: NotchModel
    let item: ClipItem
    @LocalState private var hovering = false

    var body: some View {
        let done = model.clipped == item.id
        Button { model.copyAgain(item) } label: {
            HStack(spacing: 8) {
                art.frame(width: 20, height: 20)
                Text(verbatim: item.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                // Sa place n'est prise que quand il sert : le texte a toute la largeur.
                if done || hovering {
                    Image(systemName: done ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(done ? Color.green : secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hovering ? 0.18 : 0.10)))
            .contentShape(Rectangle())
        }
        .buttonStyle(LivelyButtonStyle(grow: 1.01))
        .onHover { hovering = $0 }
        .help("Copier à nouveau")
        .transition(.opacity)
    }

    @ViewBuilder private var art: some View {
        if let color = item.color {
            Circle().fill(Color(color)).overlay(Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: 1)).padding(2)
        } else if case .image(let image, _) = item.content {
            Image(nsImage: image).resizable().scaledToFill().frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary)
        }
    }
}

/// La grande pochette : elle respire avec les graves et éclaire la carte de ses couleurs.
/// Carrée, elle recule en pause comme dans Musique ; en disque, c'est le bras qui se relève.
private struct BigCover: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var meter: LevelMeter
    var size: CGFloat = 68
    @LocalState private var hovering = false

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
            .animation(.spring(response: 0.45, dampingFraction: 0.68), value: playing)
            .contentShape(Rectangle())
            .onTapGesture { model.coverStyle = model.coverStyle.next }
            .help("\(model.coverStyle.name) : clique pour changer de style")
            .overlay(alignment: .topTrailing) {
                if hovering && known {
                    Button { model.openAmbient() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: size > 100 ? 12 : 9.5, weight: .bold))
                            .frame(width: size > 100 ? 28 : 21, height: size > 100 ? 28 : 21)
                            .background(Circle().fill(Color.black.opacity(0.65)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(LivelyButtonStyle())
                    .padding(3)
                    .help("Écran d'ambiance")
                    .accessibilityLabel("Ouvrir l'écran d'ambiance")
                    .transition(.opacity)
                }
            }
            .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { hovering = inside } }
    }

    /// La pochette elle-même, très floutée, un peu plus bas : une lumière, pas un halo.
    private var glow: some View {
        let grown = size / 68
        return ZStack {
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

struct FilesCard: View {
    @ObservedObject var model: NotchModel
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
                tile(file).transition(.scale(scale: 0.6).combined(with: .opacity))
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
private let timerAmber = Color(red: 1, green: 0.72, blue: 0.3)

/// L'anneau du minuteur, qui se vide.
private struct TimerRing: View {
    let fraction: Double
    let width: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: width)
            Circle().trim(from: 0, to: CGFloat(fraction))
                .stroke(timerAmber, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
    }
}

/// Le temps qui reste, chiffre après chiffre.
private struct TimerText: View {
    let countdown: Countdown
    let size: CGFloat

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.25)) { timeline in
            let text = countdown.text(at: timeline.date.timeIntervalSinceReferenceDate)
            Text(verbatim: text)
                .font(.system(size: size, weight: .semibold)).monospacedDigit()
                .foregroundStyle(countdown.running ? Color.white : secondary)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy(duration: 0.25), value: text)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

/// Le minuteur : quatre durées, puis l'anneau qui se vide.
struct TimerCard: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        Group {
            if let countdown = model.countdown {
                running(countdown).transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                choices.transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(Springs.content, value: model.countdown == nil)
        .card(edge: false)
    }

    private func running(_ countdown: Countdown) -> some View {
        VStack(spacing: 8) {
            ZStack {
                TimelineView(.periodic(from: Date(), by: 1)) { timeline in
                    let part = countdown.fraction(at: timeline.date.timeIntervalSinceReferenceDate)
                    // Une seconde de mouvement continu, jusqu'à la lecture suivante.
                    TimerRing(fraction: part, width: 7).animation(.linear(duration: 1), value: part)
                }
                TimerText(countdown: countdown, size: 19).frame(width: 66)
            }
            .frame(width: 92, height: 92)
            HStack(spacing: 10) {
                RoundButton(symbol: countdown.running ? "pause.fill" : "play.fill",
                            help: countdown.running ? "Mettre en pause" : "Reprendre") { model.toggleTimer() }
                RoundButton(symbol: "plus", help: "Une minute de plus") { model.extendTimer() }
                RoundButton(symbol: "xmark", help: "Arrêter le minuteur") { model.stopTimer() }
            }
        }
    }

    private var choices: some View {
        VStack(spacing: 8) {
            Text("Minuteur").font(.system(size: 12, weight: .semibold)).foregroundStyle(secondary)
            ForEach([[5.0, 15.0], [25.0, 50.0]], id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { minutes in
                        Button { model.startTimer(minutes * 60) } label: {
                            VStack(spacing: -1) {
                                Text(verbatim: "\(Int(minutes))").font(.system(size: 18, weight: .semibold))
                                Text("min").font(.system(size: 10)).foregroundStyle(secondary)
                            }
                            .frame(maxWidth: 110, maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.white.opacity(0.11)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LivelyButtonStyle(grow: 1.04))
                    }
                }
            }
        }
    }
}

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
                JoinButton(model: model, event: event)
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
            JoinButton(model: model, event: event).padding(.top, 3)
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
                    if index == 0 { JoinButton(model: model, event: events[index]).padding(.top, 2) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// La réunion en ligne à un clic, quand elle est proche.
private struct JoinButton: View {
    let model: NotchModel
    let event: NextEvent

    var body: some View {
        if event.joinable(at: Date()) {
            PillButton(title: "Rejoindre", symbol: "video.fill") { model.join(event) }
        }
    }
}

struct MirrorCard: View {
    @ObservedObject var camera: CameraMirror
    @ObservedObject var model: NotchModel

    var body: some View {
        Group {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
