import SwiftUI

/// La silhouette de l'encoche : coins du haut évasés, coins du bas arrondis.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat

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
        path.closeSubpath()
        return path
    }
}

private let secondary = Color.white.opacity(0.6)

private extension Color {
    init(_ color: RGB) { self.init(.sRGB, red: color.r, green: color.g, blue: color.b) }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel

    private var shape: NotchShape {
        model.state == .open ? NotchShape(top: 10, bottom: 24) : NotchShape(top: 6, bottom: 10)
    }

    var body: some View {
        let size = model.geometry.size(for: model.state)
        ZStack(alignment: .top) {
            shape.fill(Color.black)
            Group {
                switch model.state {
                case .closed: EmptyView()
                case .activity: ActivityStrip(model: model)
                case .open: OpenPanel(model: model)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .transition(.opacity)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture { if model.state != .open { model.setOpen(true) } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .foregroundStyle(Color.white)
        // L'app est en français : les dates aussi.
        .environment(\.locale, Locale(identifier: "fr_FR"))
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: model.state)
    }
}

// MARK: De chaque côté de l'encoche

struct ActivityStrip: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: 0) {
            leading
                .frame(width: NotchGeometry.wing - 8, alignment: .center)
                .padding(.leading, 8)
            Spacer(minLength: model.geometry.notch.width)
            trailing
                .frame(width: NotchGeometry.wing - 8, alignment: .center)
                .padding(.trailing, 8)
        }
        .frame(height: model.geometry.notch.height)
    }

    @ViewBuilder private var leading: some View {
        switch model.activity {
        case .level(let notice)?:
            Image(systemName: notice.symbol).font(.system(size: 13, weight: .semibold))
        case .charge(let battery)?:
            Image(systemName: battery.plugged ? "bolt.fill" : "battery.50")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(battery.plugged ? Color.green : Color.white)
        case .music?:
            Cover(image: model.cover, tint: model.tint, size: 22)
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder private var trailing: some View {
        switch model.activity {
        case .level(let notice)?:
            Capsule().fill(Color.white.opacity(0.25))
                .frame(width: 32, height: 5)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.white).frame(width: max(5, 32 * CGFloat(notice.value)))
                }
        case .charge(let battery)?:
            Text(verbatim: "\(battery.percent) %")
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .fixedSize()
        case .music?:
            SoundBars(meter: model.meter, tint: model.tint)
        case .none:
            EmptyView()
        }
    }
}

/// La pochette, ou une note de musique sur la couleur du moment.
struct Cover: View {
    let image: NSImage?
    let tint: RGB
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image = image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .id(ObjectIdentifier(image))
                    .transition(.opacity.combined(with: .scale(scale: 1.15)))
            } else {
                LinearGradient(colors: [Color(tint.lighter(0.25)), Color(tint)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .bold))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .animation(.easeInOut(duration: 0.4), value: image.map { ObjectIdentifier($0) })
    }
}

/// Les barres qui suivent la musique, aux couleurs de la pochette.
struct SoundBars: View {
    @ObservedObject var meter: LevelMeter
    let tint: RGB
    var height: CGFloat = 16
    var width: CGFloat = 2.5
    var spacing: CGFloat = 2

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(meter.bars.indices, id: \.self) { bar in
                Capsule()
                    .fill(LinearGradient(colors: [Color(tint.lighter(0.4)), Color(tint)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: width, height: max(width, height * CGFloat(meter.bars[bar])))
            }
        }
        .frame(height: height)
    }
}

// MARK: Le panneau ouvert

struct OpenPanel: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(spacing: 8) {
            header
            HStack(spacing: 10) {
                if model.showMusic {
                    MusicCard(model: model).frame(width: 216)
                }
                if model.mirrorOn {
                    MirrorCard(camera: model.camera, model: model)
                } else if model.showFiles {
                    FilesCard(model: model, thumbnails: model.thumbnails)
                }
                if model.showAgenda || model.showMirror {
                    SideColumn(model: model).frame(width: 132)
                }
            }
            .frame(height: NotchGeometry.openArea.height - 22)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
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
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                Button { model.openSettings() } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 13))
                }
                .buttonStyle(.plain)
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
    func card(tint: RGB? = nil) -> some View {
        let plain = Color.white.opacity(0.09)
        let top: Color = tint.map { Color($0).opacity(0.34) } ?? plain
        let bottom: Color = tint.map { Color($0).opacity(0.08) } ?? plain
        let fill = LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        return padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill))
            .animation(.easeInOut(duration: 0.5), value: tint)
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
                .font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(tint == nil ? Color.white : Color.black)
                .background(Circle().fill(fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
    }
}

struct MusicCard: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                BigCover(model: model, meter: model.meter)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.track?.title ?? "Aucun morceau")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(2)
                    Text(subtitle)
                        .font(.system(size: 10)).foregroundStyle(secondary).lineLimit(1)
                    Spacer(minLength: 2)
                    if model.track != nil {
                        SoundBars(meter: model.meter, tint: model.tint, height: 20, width: 5, spacing: 3)
                    }
                }
                .frame(height: 68, alignment: .top)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            if model.canPressKeys {
                HStack(spacing: 14) {
                    RoundButton(symbol: "backward.fill", help: "Précédent") { model.press(.previous) }
                    RoundButton(symbol: model.track?.playing == true ? "pause.fill" : "play.fill",
                                help: "Lecture ou pause", size: 36,
                                tint: model.track == nil ? nil : model.tint) { model.press(.playPause) }
                    RoundButton(symbol: "forward.fill", help: "Suivant") { model.press(.next) }
                }
            } else {
                PillButton(title: "Autoriser les boutons", symbol: "lock.shield") { model.askForKeys() }
                Text("Une fois, dans Accessibilité.")
                    .font(.system(size: 9)).foregroundStyle(secondary)
            }
        }
        .card(tint: model.track == nil ? nil : model.tint)
    }

    private var subtitle: String {
        guard let track = model.track else { return "Musique ou Spotify" }
        return track.artist.isEmpty ? track.source : track.artist
    }
}

/// La grande pochette : elle respire avec les graves, entourée d'une lueur de sa couleur.
private struct BigCover: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var meter: LevelMeter

    var body: some View {
        let bass = CGFloat(meter.bars.first ?? 0)
        let glow: Double = model.track == nil ? 0 : 0.3 + 0.5 * Double(bass)
        let halo: CGFloat = 5 + 7 * bass
        return Cover(image: model.cover, tint: model.tint, size: 68)
            .scaleEffect(1 + 0.05 * bass)
            .shadow(color: Color(model.tint).opacity(glow), radius: halo)
    }
}

struct FilesCard: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var thumbnails: Thumbnails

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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.shelf, id: \.self) { file in tile(file) }
                    }
                    .padding(.top, 2)
                }
                .frame(maxHeight: .infinity)
                HStack {
                    PillButton(title: "AirDrop", symbol: "square.and.arrow.up") { model.airDrop() }
                    Spacer(minLength: 0)
                    PillButton(title: "Vider", symbol: "trash") { model.clearShelf() }
                }
            }
        }
        .card()
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(model.dropping ? 0.9 : 0.22),
                              style: StrokeStyle(lineWidth: model.dropping ? 2 : 1, dash: [5, 4]))
        )
    }

    private func tile(_ file: URL) -> some View {
        VStack(spacing: 3) {
            Group {
                if let image = thumbnails.image(file) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc.fill").font(.system(size: 26))
                }
            }
            .frame(width: 46, height: 46)
            Text(file.lastPathComponent)
                .font(.system(size: 9)).lineLimit(1).truncationMode(.middle)
                .frame(width: 58)
        }
        .overlay(alignment: .topTrailing) {
            Button { model.remove(file) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color(white: 0.25))
            }
            .buttonStyle(.plain)
            .help("Retirer de l'encoche (le fichier n'est pas supprimé)")
        }
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(file) }
        .help(file.lastPathComponent)
    }
}

struct SideColumn: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(spacing: 8) {
            if model.showAgenda {
                agenda.card()
            }
            if model.showMirror {
                Button { model.mirrorOn.toggle() } label: {
                    Label(model.mirrorOn ? "Fermer" : "Miroir", systemImage: "camera.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(model.mirrorOn ? 0.22 : 0.09)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(height: model.showAgenda ? 46 : nil)
            }
        }
    }

    @ViewBuilder private var agenda: some View {
        switch model.agendaAccess {
        case .unknown:
            PillButton(title: "Mon agenda", symbol: "calendar") { model.askAgenda() }
        case .refused:
            VStack(spacing: 5) {
                Text("Agenda non autorisé").font(.system(size: 10)).foregroundStyle(secondary)
                PillButton(title: "Réglages", symbol: "gearshape") { model.openPrivacySettings("Calendars") }
            }
        case .granted:
            VStack(alignment: .leading, spacing: 3) {
                if let event = model.event {
                    Text(event.start, format: .dateTime.weekday(.abbreviated).hour().minute())
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.4))
                    Text(event.title).font(.system(size: 11, weight: .medium)).lineLimit(3)
                } else {
                    Text("Rien dans les 48 heures").font(.system(size: 11)).foregroundStyle(secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
                CameraPreview(session: camera.session)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            case .denied:
                VStack(spacing: 6) {
                    Text("Caméra non autorisée").font(.system(size: 11))
                    PillButton(title: "Réglages", symbol: "gearshape") { model.openPrivacySettings("Camera") }
                }
                .card()
            case .missing:
                Text("Aucune caméra trouvée").font(.system(size: 11)).card()
            case .off:
                Text("Caméra en préparation…").font(.system(size: 11)).foregroundStyle(secondary).card()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
