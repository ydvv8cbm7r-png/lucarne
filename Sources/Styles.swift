import SwiftUI

extension Color {
    init(_ color: RGB) { self.init(.sRGB, red: color.r, green: color.g, blue: color.b) }
}

// MARK: La pochette

/// La pochette selon le style choisi : sur une platine, en vinyle ou carrée.
struct CoverArt: View {
    @ObservedObject var model: NotchModel
    let size: CGFloat
    /// Faux quand elle n'est pas à l'écran : le disque n'a pas besoin de tourner.
    var visible = true
    /// Un style précis, pour le montrer dans les réglages.
    var style: CoverStyle? = nil

    var body: some View {
        ZStack {
            switch style ?? model.coverStyle {
            case .square:
                Cover(image: model.cover, tint: model.tint, size: size)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            case .vinyl:
                Record(model: model, size: size, picture: true, visible: visible)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            case .turntable:
                // À côté de l'encoche, la place manque pour le socle et le bras.
                Group {
                    if size < 40 {
                        Record(model: model, size: size, picture: false, visible: visible)
                    } else {
                        Turntable(model: model, size: size, visible: visible)
                    }
                }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .animation(Springs.content, value: style ?? model.coverStyle)
    }
}

/// La pochette, ou une note de musique sur la couleur du moment.
struct Cover: View {
    let image: NSImage?
    let tint: RGB
    let size: CGFloat
    var round = false
    /// Sur un disque, le trou central mangerait la note.
    var note = true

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
                if note { Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .bold)) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: round ? size / 2 : min(size * 0.22, 16),
                                    style: round ? .circular : .continuous))
        .animation(.easeInOut(duration: 0.4), value: image.map { ObjectIdentifier($0) })
    }
}

/// Un disque qui tourne à 33 tours : toute la pochette, ou la pochette au centre d'un disque noir.
private struct Record: View {
    @ObservedObject var model: NotchModel
    let size: CGFloat
    let picture: Bool
    let visible: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: model.plan.barRate.map { 1 / Double($0) }, paused: !(visible && model.discTurning))) { timeline in
            RecordFace(image: model.cover, tint: model.tint, size: size, picture: picture)
                .rotationEffect(.degrees(model.platter.angle(at: timeline.date.timeIntervalSinceReferenceDate)))
        }
        // Les reflets ne tournent pas avec le disque.
        .overlay(Glint().frame(width: size, height: size))
        .frame(width: size, height: size)
    }
}

private struct RecordFace: View {
    let image: NSImage?
    let tint: RGB
    let size: CGFloat
    let picture: Bool

    var body: some View {
        ZStack {
            if picture {
                Cover(image: image, tint: tint, size: size, round: true, note: false)
                Circle().strokeBorder(Color.black.opacity(0.75), lineWidth: max(1, size * 0.045))
                grooves([0.84, 0.7, 0.56], Color.black.opacity(0.24))
                Circle().fill(Color.black.opacity(0.5)).frame(width: size * 0.2, height: size * 0.2)
            } else {
                Circle().fill(Color(white: 0.06))
                grooves([0.92, 0.83, 0.74, 0.66], Color.white.opacity(0.12))
                Cover(image: image, tint: tint, size: size * 0.58, round: true, note: false)
                Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
            }
            Circle().fill(Color.black)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 0.5))
                .frame(width: max(2, size * 0.075), height: max(2, size * 0.075))
        }
        .frame(width: size, height: size)
    }

    private func grooves(_ parts: [CGFloat], _ color: Color) -> some View {
        ForEach(parts, id: \.self) { part in
            Circle().strokeBorder(color, lineWidth: 0.5).frame(width: size * part, height: size * part)
        }
    }
}

/// Les reflets d'un vinyle sous la lumière.
private struct Glint: View {
    var body: some View {
        Circle()
            .fill(AngularGradient(stops: [
                .init(color: .clear, location: 0), .init(color: Color.white.opacity(0.17), location: 0.11),
                .init(color: .clear, location: 0.22), .init(color: .clear, location: 0.5),
                .init(color: Color.white.opacity(0.11), location: 0.61), .init(color: .clear, location: 0.72),
                .init(color: .clear, location: 1),
            ], center: .center))
            .allowsHitTesting(false)
    }
}

/// La platine : un socle aux couleurs de la pochette, le disque, et le bras qui se pose
/// à la lecture et se relève à la pause.
private struct Turntable: View {
    @ObservedObject var model: NotchModel
    let size: CGFloat
    let visible: Bool

    var body: some View {
        let playing = model.track?.playing == true
        let tint = model.tint
        let plinth = RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
        ZStack(alignment: .topLeading) {
            plinth.fill(LinearGradient(colors: [Color(RGB(r: tint.r * 0.46, g: tint.g * 0.46, b: tint.b * 0.46)),
                                                Color(RGB(r: tint.r * 0.2, g: tint.g * 0.2, b: tint.b * 0.2))],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(plinth.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
            // Le plateau et son ombre, immobiles sous le disque.
            Circle().fill(Color.black)
                .frame(width: size * 0.84, height: size * 0.84)
                .shadow(color: Color.black.opacity(0.55), radius: 2.5, y: 1.5)
                .offset(x: size * 0.05, y: size * 0.08)
            Record(model: model, size: size * 0.84, picture: false, visible: visible)
                .offset(x: size * 0.05, y: size * 0.08)
            Tonearm(size: size)
                .rotationEffect(.degrees(playing ? 0 : -26), anchor: Tonearm.pivot)
                .shadow(color: Color.black.opacity(0.55), radius: 1.5, y: 1)
                .animation(.spring(response: 0.6, dampingFraction: 0.72), value: playing)
        }
        .frame(width: size, height: size)
    }
}

/// Le bras de lecture, posé sur le disque.
private struct Tonearm: View {
    let size: CGFloat
    static let pivot = UnitPoint(x: 0.86, y: 0.14)

    var body: some View {
        let start = CGPoint(x: size * Self.pivot.x, y: size * Self.pivot.y)
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: start)
                path.addLine(to: CGPoint(x: size * 0.86, y: size * 0.46))
                path.addLine(to: CGPoint(x: size * 0.765, y: size * 0.595))
            }
            .stroke(Color(white: 0.84), style: StrokeStyle(lineWidth: max(1.5, size * 0.035),
                                                           lineCap: .round, lineJoin: .round))
            RoundedRectangle(cornerRadius: size * 0.025)
                .fill(Color.white)
                .frame(width: size * 0.085, height: size * 0.14)
                .rotationEffect(.degrees(35))
                .position(x: size * 0.745, y: size * 0.625)
            Circle().fill(Color(white: 0.28))
                .overlay(Circle().strokeBorder(Color(white: 0.78), lineWidth: 1))
                .frame(width: size * 0.15, height: size * 0.15)
                .position(start)
        }
        .frame(width: size, height: size)
    }
}

// MARK: Le spectre

/// Le spectre du son, dessiné dans le style choisi, aux couleurs de la pochette.
struct Equalizer: View {
    @ObservedObject var meter: LevelMeter
    let style: SpectrumStyle
    let tint: RGB
    /// Vrai pendant la lecture, et tant qu'il est à l'écran : l'onde ne défile qu'alors.
    var moving: Bool
    var height: CGFloat = 16
    var large = false

    private var gradient: LinearGradient {
        LinearGradient(colors: [Color(tint.lighter(0.4)), Color(tint)], startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        ZStack {
            switch style {
            case .bars:
                bars(meter.bars, width: large ? 5 : 2.5, spacing: large ? 3 : 2)
            case .pulse:
                // Les graves au milieu, les aigus vers les bords.
                bars(Array(meter.bars.reversed()) + Array(meter.bars.dropFirst()),
                     width: large ? 3.5 : 1.75, spacing: large ? 2.5 : 1)
            case .wave:
                TimelineView(.animation(minimumInterval: meter.clock.cap.map { 1 / Double($0) }, paused: !moving)) { timeline in
                    wave(timeline.date.timeIntervalSinceReferenceDate)
                }
            case .dots:
                dots
            }
        }
        .frame(height: height)
        .animation(Springs.content, value: style)
    }

    private func bars(_ levels: [Float], width: CGFloat, spacing: CGFloat) -> some View {
        // Un seul dessin par image : replacer chaque barre dans la mise en page coûtait trop
        // cher à 120 images par seconde.
        Canvas { context, size in
            let colors = Gradient(colors: [Color(tint.lighter(0.4)), Color(tint)])
            for (index, level) in levels.enumerated() {
                let tall = max(width, size.height * CGFloat(min(1, max(0, level))))
                let box = CGRect(x: CGFloat(index) * (width + spacing), y: (size.height - tall) / 2,
                                 width: width, height: tall)
                context.fill(Path(roundedRect: box, cornerRadius: width / 2),
                             with: .linearGradient(colors, startPoint: CGPoint(x: box.midX, y: box.minY),
                                                   endPoint: CGPoint(x: box.midX, y: box.maxY)))
            }
        }
        .frame(width: CGFloat(levels.count) * (width + spacing) - spacing, height: height)
    }

    private func wave(_ time: Double) -> some View {
        let width: CGFloat? = large ? nil : 30
        return ZStack {
            Wave(levels: meter.bars, cycles: large ? 2.8 : 1.6, phase: time * 1.9 + 0.35)
                .stroke(Color(tint).opacity(0.45), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            Wave(levels: meter.bars, cycles: large ? 2 : 1.2, phase: time * 1.3)
                .stroke(gradient, style: StrokeStyle(lineWidth: large ? 2 : 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: width, height: height)
    }

    /// Des colonnes de points, comme les diodes d'une chaîne hi-fi.
    private var dots: some View {
        let rows = large ? 5 : 4
        let dot: CGFloat = large ? 3.2 : 3
        return HStack(spacing: large ? 3.5 : 2) {
            ForEach(meter.bars.indices, id: \.self) { band in
                let lit = Int((Double(meter.bars[band]) * Double(rows)).rounded(.up))
                VStack(spacing: large ? 1 : 1.3) {
                    ForEach(0..<rows, id: \.self) { row in
                        Circle()
                            .fill(Color(tint.lighter(0.6 * Double(rows - 1 - row) / Double(rows - 1))))
                            .opacity(rows - row <= lit ? 1 : 0.2)
                            .frame(width: dot, height: dot)
                    }
                }
            }
        }
    }
}

/// Une onde dont la hauteur suit les bandes, graves à gauche, calme aux deux bords.
private struct Wave: Shape {
    let levels: [Float]
    let cycles: Double
    let phase: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard levels.count > 1 else { return path }
        let steps = max(16, Int(rect.width / 1.5))
        for step in 0...steps {
            let u = Double(step) / Double(steps)
            let position = u * Double(levels.count - 1)
            let low = min(Int(position), levels.count - 1), high = min(low + 1, levels.count - 1)
            let level = Double(levels[low]) + Double(levels[high] - levels[low]) * (position - Double(low))
            let swing = level * sin(Double.pi * u) * Double(rect.height) * 0.46
            let y = Double(rect.midY) - swing * sin(2 * Double.pi * (u * cycles - phase))
            let point = CGPoint(x: rect.minX + rect.width * CGFloat(u), y: CGFloat(y))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
