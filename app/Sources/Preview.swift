import SwiftUI

/// Ce que l'aperçu des réglages est en train de montrer.
enum Demo: Equatable {
    case style, wings, halo, title, files, agenda, mirror, timer
    case battery, reminder, levels, hover, swipe, fullScreen, dock, coffee, ambient, clips, sound
}

/// Un haut d'écran en miniature, avec l'encoche : on voit ce que fait un réglage avant de le changer.
struct PreviewStage: View {
    @ObservedObject var model: NotchModel
    /// Un faux vumètre, qui ne tourne que quand les réglages sont à l'écran.
    @ObservedObject var meter: LevelMeter
    let demo: Demo

    static let height: CGFloat = 126
    private let strip: CGFloat = 25
    private let amber = Color(red: 1, green: 0.72, blue: 0.3)
    private let red = Color(red: 1, green: 0.45, blue: 0.4)

    private var size: CGSize {
        switch demo {
        case .style, .files, .agenda, .mirror, .timer, .hover, .clips: return CGSize(width: 262, height: 96)
        case .title, .reminder, .sound: return CGSize(width: 210, height: strip + 22)
        case .fullScreen, .dock, .ambient: return CGSize(width: 112, height: strip - 3)
        default: return CGSize(width: 210, height: strip)
        }
    }

    private var big: Bool { size.height > 80 }

    /// Fermée, l'encoche est petite : on s'en approche pour bien voir ce qui l'entoure.
    private var zoom: CGFloat {
        switch demo {
        case .wings, .halo, .title, .battery, .reminder, .levels, .sound: return 1.6
        default: return 1
        }
    }

    private var alert: Activity? {
        switch demo {
        case .battery: return .charge(BatteryState(percent: 20, charging: false, plugged: false))
        case .reminder: return .event(NextEvent(title: "", start: Date(), end: Date()))
        case .sound: return .sound(SoundOutput(name: "", link: .bluetooth, charge: AccessoryCharge(single: 85)))
        default: return nil
        }
    }

    /// Le temps, pour les petites démonstrations : il avance avec le faux vumètre.
    private var wave: Double { sin(ProcessInfo.processInfo.systemUptime * 2) }

    var body: some View {
        let shape = NotchShape(top: 8, bottom: big ? 18 : (size.height > 30 ? 14 : 10))
        ZStack(alignment: .top) {
            backdrop
            ZStack(alignment: .top) {
                if demo == .halo { Halo(meter: meter, tint: model.tint, shape: shape, shown: true) }
                if let alert = alert { AlertOutline(alert: alert, shape: shape, shown: true) }
                shape.fill(Color.black)
                inside.id(demo)
                    .transition(.opacity.animation(.easeOut(duration: 0.16)))
                    .frame(width: size.width, height: size.height)
                    .clipShape(shape)
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom, anchor: .top)
            extras.id(demo).transition(.opacity.animation(.easeOut(duration: 0.16)))
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(.spring(response: 0.4, dampingFraction: 0.78), value: demo)
        .accessibilityHidden(true)
    }

    private var backdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.42), Color(red: 0.36, green: 0.27, blue: 0.75),
                                    Color(red: 0.95, green: 0.47, blue: 0.42)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // En plein écran : un film, sans rien autour de l'encoche.
            if demo == .fullScreen {
                LinearGradient(colors: [Color(red: 0.03, green: 0.05, blue: 0.12), Color(red: 0.1, green: 0.2, blue: 0.34)],
                               startPoint: .top, endPoint: .bottom)
            }
            if demo == .ambient { AmbientThumb(model: model, style: model.ambientStyle, high: Self.height) }
        }
    }

    // MARK: Dans l'encoche

    @ViewBuilder private var inside: some View {
        switch demo {
        case .style, .hover: player
        case .wings, .halo, .coffee, .swipe: wings(cover, bars)
        case .title:
            VStack(spacing: 0) {
                wings(cover, bars)
                line(model.track?.title ?? "Nouveau morceau", model.track?.artist ?? "Artiste")
            }
        case .reminder:
            VStack(spacing: 0) {
                wings(symbol("calendar", red), small("5 min"))
                line("Point d'équipe", "")
            }
        case .battery: wings(symbol("battery.25", .orange), small("20 %", .orange))
        case .levels:
            let value = 0.55 + 0.35 * wave
            wings(symbol(value > 0.6 ? "speaker.wave.3.fill" : "speaker.wave.2.fill", .white),
                  Capsule().fill(Color.white.opacity(0.22)).frame(width: 34, height: 5)
                      .overlay(alignment: .leading) { Capsule().fill(Color.white).frame(width: 34 * CGFloat(value)) })
        case .files: opened(files)
        case .agenda: opened(agenda)
        case .mirror: opened(mirror)
        case .timer: opened(timer)
        case .clips: opened(clips)
        case .sound:
            VStack(spacing: 0) {
                wings(symbol("airpods", .white), small("85 %"))
                line("Tes AirPods", "Boîtier 60 %")
            }
        case .fullScreen, .dock, .ambient: Color.clear
        }
    }

    private func wings<Left: View, Right: View>(_ left: Left, _ right: Right) -> some View {
        HStack { left; Spacer(minLength: 0); right }
            .padding(.horizontal, 17)
            .frame(height: strip)
    }

    private var cover: some View { CoverArt(model: model, size: 18) }

    private var bars: some View {
        Equalizer(meter: meter, style: model.spectrumStyle, tint: model.tint, moving: true, height: 14)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundColor(color)
    }

    private func small(_ text: String, _ color: Color = .white) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
    }

    private func line(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 5) {
            Text(title).fontWeight(.semibold)
            if !detail.isEmpty { Text(detail).foregroundColor(.white.opacity(0.6)) }
        }
        .font(.system(size: 10.5)).lineLimit(1)
        .padding(.horizontal, 17)
        .frame(height: 19)
    }

    private func opened<Content: View>(_ content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.1)))
            .padding(EdgeInsets(top: 20, leading: 19, bottom: 11, trailing: 19))
    }

    private var player: some View {
        HStack(spacing: 13) {
            CoverArt(model: model, size: 58)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.track?.title ?? "Ton morceau").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(model.track?.artist ?? "Artiste").font(.system(size: 11)).foregroundColor(.white.opacity(0.6))
                    .lineLimit(1)
                Equalizer(meter: meter, style: model.spectrumStyle, tint: model.tint, moving: true,
                          height: 20, large: true)
                    .frame(width: 92, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 20))
    }

    private var files: some View {
        HStack(spacing: 15) {
            ForEach(["photo.fill", "doc.richtext.fill", "doc.text.fill"], id: \.self) { name in
                Image(systemName: name).font(.system(size: 25)).foregroundColor(.white.opacity(0.9))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private var clips: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach([("link", "https://…"), ("text.alignleft", "Un texte copié"), ("photo", "Une image")], id: \.0) { symbol, name in
                HStack(spacing: 7) {
                    Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).frame(width: 13)
                    Text(name).font(.system(size: 10.5, weight: .medium))
                    Spacer(minLength: 0)
                }
                .foregroundColor(.white.opacity(0.9))
            }
        }
        .padding(.horizontal, 14)
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Dans 25 min").font(.system(size: 11, weight: .bold)).foregroundColor(red)
            Text("Point avec l'équipe").font(.system(size: 14, weight: .semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
    }

    private var mirror: some View {
        Image(systemName: "person.crop.circle.fill").font(.system(size: 42)).foregroundColor(.white.opacity(0.85))
    }

    private var timer: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.16), lineWidth: 5)
                Circle().trim(from: 0, to: 0.7).stroke(amber, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 44, height: 44)
            Text("17:30").font(.system(size: 22, weight: .semibold).monospacedDigit())
        }
    }

    // MARK: Autour

    @ViewBuilder private var extras: some View {
        switch demo {
        case .hover:
            Image(systemName: "cursorarrow").font(.system(size: 19, weight: .semibold))
                .shadow(radius: 2, y: 1).offset(x: 46, y: 92)
        case .swipe:
            HStack(spacing: 16) {
                Image(systemName: "backward.fill").opacity(wave < -0.3 ? 1 : 0.35)
                Image(systemName: "hand.draw.fill").font(.system(size: 30)).offset(x: 13 * CGFloat(wave))
                Image(systemName: "forward.fill").opacity(wave > 0.3 ? 1 : 0.35)
            }
            .font(.system(size: 14)).offset(y: 60)
        case .fullScreen:
            Image(systemName: "play.fill").font(.system(size: 26)).opacity(0.85).offset(y: 58)
        case .coffee:
            Image(systemName: "cup.and.saucer.fill").font(.system(size: 32)).foregroundColor(amber)
                .offset(y: 58 + CGFloat(wave) * 1.5)
        case .dock:
            HStack(spacing: 8) {
                ForEach(0..<5, id: \.self) { place in
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(place == 2 ? Color.white : Color.white.opacity(0.28))
                        .frame(width: 27, height: 27)
                        .overlay {
                            if place == 2 {
                                Image(systemName: "menubar.rectangle").font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.indigo)
                            }
                        }
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.white.opacity(0.2)))
            .offset(y: 74)
        default: EmptyView()
        }
    }
}

/// Une vignette de l'écran d'ambiance, avec la pochette du moment.
struct AmbientThumb: View {
    @ObservedObject var model: NotchModel
    let style: AmbientStyle
    let high: CGFloat

    var body: some View {
        // Le dessin est plus large que sa place : il ne doit pas l'agrandir.
        Color.clear.frame(maxWidth: .infinity).frame(height: high)
            .overlay(drawing)
            .clipped()
            .contentShape(Rectangle())
    }

    private var drawing: some View {
        ZStack {
            if style == .colors {
                art.frame(width: high * 2, height: high * 2).blur(radius: high * 0.3).saturation(1.3)
            } else {
                // La pochette et ses deux reflets.
                HStack(spacing: 0) {
                    art.frame(width: high, height: high).scaleEffect(x: -1).blur(radius: high * 0.05)
                    art.frame(width: high, height: high)
                    art.frame(width: high, height: high).scaleEffect(x: -1).blur(radius: high * 0.05)
                }
                .blur(radius: style == .framed ? high * 0.05 : 0)
                .brightness(style == .framed ? -0.15 : 0)
            }
            if style == .stretched {
                Text(verbatim: "10:24").font(.system(size: high * 0.26, weight: .semibold)).offset(y: -high * 0.17)
                    .foregroundColor(model.ambientInk ? Color(model.tint.lighter(0.35)) : .white)
            } else {
                CoverArt(model: model, size: high * 0.48, style: style == .framed ? .square : nil)
                    .offset(x: style == .colors ? -high * 0.3 : 0)
            }
        }
        .foregroundColor(.white)
    }

    @ViewBuilder private var art: some View {
        if let cover = model.cover {
            Image(nsImage: cover).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [Color(model.tint.lighter(0.2)), Color(model.tint), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}
