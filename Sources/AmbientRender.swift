import AppKit
import CoreText
import Metal
import QuartzCore
import Vision

/// Une pochette prête pour la carte graphique, avec le découpage de son sujet quand il y en a un.
struct AmbientArt: @unchecked Sendable {
    let side: Int            // 2048 pour une grande pochette, sinon 1024
    static let maskSide = 256
    let pixels: [UInt8]      // BGRA, carré
    private(set) var mask: [UInt8]?       // 0 : le fond ; 255 : le sujet
    var zones: [UInt8]?      // où ça bouge (`LifeMap.Zones`)
    var life = Life()
    /// Largeur sur hauteur à l'écran : 1 pour une pochette.
    var aspect: Float = 1

    /// La couleur moyenne là où se pose l'heure, telle qu'elle est à l'écran.
    var ground: RGB {
        var sum = (0, 0, 0), count = 0
        for y in stride(from: side / 10, to: side * 2 / 5, by: 16) {
            for x in stride(from: side / 5, to: side * 4 / 5, by: 16) {
                let i = (y * side + x) * 4
                sum = (sum.0 + Int(pixels[i + 2]), sum.1 + Int(pixels[i + 1]), sum.2 + Int(pixels[i]))
                count += 1
            }
        }
        // Le haut de l'écran est un peu assombri.
        let share = 0.85 / Double(max(1, count) * 255)
        return RGB(r: Double(sum.0) * share, g: Double(sum.1) * share, b: Double(sum.2) * share)
    }

    init(side: Int, pixels: [UInt8], mask: [UInt8]?) {
        self.side = side
        self.pixels = pixels
        self.mask = mask
    }

    /// Tout se passe sur le Mac : la pochette n'est envoyée nulle part.
    /// `asleep` : la pochette seule, tout de suite, le temps de l'analyser.
    init?(_ picture: CGImage, asleep: Bool = false) {
        let side = min(picture.width, picture.height) > 1100 ? 2048 : 1024
        self.side = side
        guard let square = Self.draw(side, { context in
            // Remplit le carré, en coupant ce qui dépasse.
            let scale = CGFloat(side) / CGFloat(min(picture.width, picture.height))
            let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
                                             width: size.width, height: size.height))
        }) else { return nil }
        pixels = square.pixels
        guard !asleep else { mask = nil; return }
        let found = Self.subject(of: square.image)
        mask = found?.mask
        awaken(square.image, pieces: found?.pieces ?? 0)
    }

    // MARK: Lui donner vie

    /// Reconnaît ce qu'il y a sur l'image, puis prépare le décor et la carte des mouvements.
    private mutating func awaken(_ image: CGImage, pieces: Int) {
        let small = Self.maskSide, step = side / small
        let handler = VNImageRequestHandler(cgImage: image)
        let labels = VNClassifyImageRequest(), texts = VNDetectTextRectanglesRequest(), faces = VNDetectFaceRectanglesRequest()
        let people = VNGeneratePersonSegmentationRequest()
        people.qualityLevel = .balanced
        people.outputPixelFormat = kCVPixelFormatType_OneComponent8
        // Une demande qui échoue n'empêche pas les autres.
        for request in [labels, texts, faces, people] as [VNRequest] { try? handler.perform([request]) }

        var channels = [Field](repeating: Field(side: small), count: 3)   // rouge, vert, bleu
        for y in 0..<small {
            for x in 0..<small {
                for c in 0..<3 {
                    var sum = 0
                    for dy in stride(from: 0, to: step, by: 2) {
                        for dx in stride(from: 0, to: step, by: 2) { sum += Int(pixels[((y * step + dy) * side + x * step + dx) * 4 + 2 - c]) }
                    }
                    channels[c].at[y * small + x] = Float(sum) / Float((step / 2) * (step / 2) * 255)
                }
            }
        }
        func boxes(_ found: [VNDetectedObjectObservation], _ margin: CGFloat) -> Field {
            var made = Field(side: small)
            for one in found {
                let box = one.boundingBox.insetBy(dx: -margin * one.boundingBox.width, dy: -margin * one.boundingBox.height)
                let left = max(0, Int(box.minX * CGFloat(small))), right = min(small - 1, Int(box.maxX * CGFloat(small)))
                let top = max(0, Int((1 - box.maxY) * CGFloat(small))), low = min(small - 1, Int((1 - box.minY) * CGFloat(small)))
                guard left <= right, top <= low else { continue }
                for y in top...low { for x in left...right { made.at[y * small + x] = 1 } }
            }
            return made
        }
        let body = people.results?.first.flatMap { Self.sampled($0.pixelBuffer) } ?? Field(side: small)
        var still = boxes(faces.results ?? [], 0.25)
        for i in still.at.indices { still.at[i] = max(still.at[i], body.at[i]) }
        let words = boxes(texts.results ?? [], 0.06)
        let areas = LifeMap.zones(red: channels[0], green: channels[1], blue: channels[2], still: still, words: words)
        zones = areas.bytes

        var facts = Life.Facts()
        facts.dark = areas.dark
        facts.warm = areas.warm
        if let mask = mask {
            var count = 0, persons = 0
            for y in 0..<small {
                for x in 0..<small where mask[y * small + x] > 127 {
                    count += 1
                    if body.at[y * small + x] > 0.5 { persons += 1 }
                }
            }
            facts.subject = Float(count) / Float(small * small)
            facts.people = Float(persons) / Float(max(1, count))
        }
        // Un découpage douteux ne sert à rien d'autre qu'à faire des trous : on s'en passe.
        if let found = mask, !ClockDepth.trusted(found, side: small, pieces: pieces, people: facts.people) { mask = nil }
        var names: [String: Float] = [:]
        for one in labels.results ?? [] where one.confidence > 0.05 { names[one.identifier] = one.confidence }
        life = Life(labels: names, facts: facts)
        if ProcessInfo.processInfo.environment["LUCARNE_VIE"] != nil { print("SONDE info \(facts) \(names.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \(Int($0.value * 100))" })") }
    }

    private static func sampled(_ buffer: CVPixelBuffer) -> Field? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8,
              let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        var made = Field(side: maskSide)
        for y in 0..<maskSide {
            let line = base.advanced(by: y * height / maskSide * row).assumingMemoryBound(to: UInt8.self)
            for x in 0..<maskSide { made.at[y * maskSide + x] = Float(line[x * width / maskSide]) / 255 }
        }
        return made
    }

    /// Sans pochette : un dégradé de la couleur du moment.
    static func plain(_ tint: RGB) -> AmbientArt? {
        let side = 1024
        let made = draw(side) { context in
            let dark = CGColor(srgbRed: tint.r * 0.16, green: tint.g * 0.16, blue: tint.b * 0.3, alpha: 1)
            let light = CGColor(srgbRed: tint.r, green: tint.g, blue: tint.b, alpha: 1)
            let soft = CGColor(srgbRed: tint.r * 0.5 + 0.2, green: tint.g * 0.3, blue: tint.b * 0.6 + 0.1, alpha: 1)
            guard let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: [light, soft, dark] as CFArray, locations: [0, 0.45, 1]) else { return }
            context.setFillColor(dark)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.drawRadialGradient(fade, startCenter: CGPoint(x: 330, y: 700), startRadius: 0,
                                       endCenter: CGPoint(x: 420, y: 600), endRadius: 820, options: [])
        }
        return made.map { AmbientArt(side: side, pixels: $0.pixels, mask: nil) }
    }

    static func draw(_ side: Int, _ work: (CGContext) -> Void) -> (pixels: [UInt8], image: CGImage)? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        work(context)
        guard let data = context.data, let image = context.makeImage() else { return nil }
        let bytes = UnsafeRawBufferPointer(start: data, count: side * side * 4)
        return ([UInt8](bytes), image)
    }

    /// Le sujet de l'image, découpé par macOS (la même technique que dans Photos).
    private static func subject(of image: CGImage) -> (mask: [UInt8], pieces: Int)? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler)
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float,
              let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var small = [UInt8](repeating: 0, count: maskSide * maskSide)
        for y in 0..<maskSide {
            let line = base.advanced(by: y * height / maskSide * row).assumingMemoryBound(to: Float.self)
            for x in 0..<maskSide {
                small[y * maskSide + x] = UInt8(min(1, max(0, line[x * width / maskSide])) * 255)
            }
        }
        return ClockDepth.useful(small) ? (small, found.allInstances.count) : nil
    }
}

/// Les programmes de la carte graphique, compilés une seule fois. Peut se faire hors du fil principal.
final class Engine: @unchecked Sendable {
    static let shared = Engine()
    let device: MTLDevice
    let scene: MTLRenderPipelineState
    let finish: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        self.device = device
        do {
            let library = try device.makeLibrary(source: ambientShader, options: nil)
            let plan = MTLRenderPipelineDescriptor()
            plan.vertexFunction = library.makeFunction(name: "plein")
            plan.fragmentFunction = library.makeFunction(name: "ambiance")
            plan.colorAttachments[0].pixelFormat = .bgra8Unorm
            finish = try device.makeRenderPipelineState(descriptor: plan)
            plan.fragmentFunction = library.makeFunction(name: "vivante")
            plan.colorAttachments[0].pixelFormat = .rgba16Float
            plan.colorAttachments[1].pixelFormat = .rgba16Float
            scene = try device.makeRenderPipelineState(descriptor: plan)
        } catch {
            NSLog("Lucarne, écran d'ambiance : \(error)")
            return nil
        }
    }
}

/// Le fond de l'écran d'ambiance, dessiné par la carte graphique à chaque image.
@MainActor
final class BackdropView: NSView {
    var style = AmbientStyle.stretched
    var beat: () -> Float = { 0 }
    /// Faux avec « Réduire les animations » : l'image reste posée.
    var moving = true
    private(set) var frames = 0
    private(set) var depth = false        // l'heure passe derrière le sujet

    private let metal = CAMetalLayer()
    private let engine = Engine.shared
    private var device: MTLDevice? { engine?.device }
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var finish: MTLRenderPipelineState?
    private var haze: MTLTexture?
    /// La scène est dessinée à la taille de la pochette, puis agrandie : quatre fois moins de travail.
    private var canvas: MTLTexture?
    /// Où chaque point de la scène a pris sa couleur, pour lui rendre ensuite tous les détails de la pochette.
    private var trail: MTLTexture?
    /// La hauteur du calcul : plus petite sur batterie.
    var fineness = 1000
    private struct Scene {
        var cover: MTLTexture
        var mask, zones: MTLTexture?
        var life = Life()
        var aspect: Float = 1      // une vidéo peut être plus large que haute
    }
    private var old: Scene?
    private var new: Scene?
    /// La couleur de la pochette, pour l'heure ; nil : en blanc.
    var tint: RGB? { didSet { if tint != oldValue { dip() } } }
    private var ground = RGB(r: 0.15, g: 0.15, b: 0.15)
    private var ink = SIMD3<Float>(repeating: 1)
    private var inkShown = SIMD3<Float>(repeating: 1)

    private func dip() {
        let color = tint.map { $0.ink(on: ground) } ?? RGB(r: 1, g: 1, b: 1)
        ink = SIMD3(Float(color.r), Float(color.g), Float(color.b))
    }

    /// Pochettes affichées depuis le début, pour l'essai.
    private(set) var shows = 0
    /// Le réglage « Mouvement ».
    var force: Float = 1
    /// Une vidéo choisie pour cet album : elle remplace la pochette.
    var film: AlbumFilm? { didSet { if film !== oldValue { filmTexture = nil } } }
    private var filmTexture: MTLTexture?
    private var maskPixels: [UInt8]?
    private var clock: MTLTexture?
    private var clockText = ""
    private var clockBox = CGRect.zero    // en parts de la hauteur, depuis le haut, centré
    private var time: Float = 0
    private var fade: Float = 1
    private var pulse: Float = 0
    private var weights = SIMD4<Float>(1, 0, 0, 0)
    private var behind: Float = 0

    /// La carte graphique sait le faire (faux sur certaines machines virtuelles).
    var ready: Bool { pipeline != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let device = device else { return }
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = true
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        queue = device.makeCommandQueue()
        pipeline = engine?.scene
        finish = engine?.finish
        if engine != nil { haze = Haze.pixels().withUnsafeBytes { texture([UInt8]($0), Haze.side, .r16Unorm, 2, mipmaps: false) } }
    }

    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer { metal }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        clockText = ""
    }

    // MARK: Ce qu'il montre

    /// La nouvelle pochette se fond dans l'ancienne.
    func show(_ art: AmbientArt, at once: Bool = false) {
        guard let cover = texture(art.pixels, art.side, .bgra8Unorm, 4, mipmaps: true) else { return }
        old = once ? nil : new
        shows += 1
        new = Scene(cover: cover,
                    mask: art.mask.flatMap { texture(ClockDepth.layers($0, side: AmbientArt.maskSide), AmbientArt.maskSide, .rg8Unorm, 2, mipmaps: false) },
                    zones: art.zones.flatMap { texture($0, AmbientArt.maskSide, .rgba8Unorm, 4, mipmaps: true) }, life: art.life, aspect: art.aspect)
        maskPixels = art.mask
        ground = art.ground
        dip()
        if once { inkShown = ink }
        fade = old == nil ? 1 : 0
        judge()
    }

    private func judge() {
        depth = maskPixels.map { ClockDepth.behind($0, side: AmbientArt.maskSide, clock: clockBox) } ?? false
    }

    private func texture(_ bytes: [UInt8], _ side: Int, _ format: MTLPixelFormat, _ step: Int, mipmaps: Bool) -> MTLTexture? {
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: mipmaps)
        plan.usage = .shaderRead
        guard let made = device?.makeTexture(descriptor: plan) else { return nil }
        bytes.withUnsafeBytes {
            if let base = $0.baseAddress {
                made.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: base, bytesPerRow: side * step)
            }
        }
        if mipmaps { blur(made) }
        return made
    }

    /// L'heure et la date, dessinées une fois par minute.
    func setClock(time: String, date: String, top: CGFloat) {
        let text = time + date
        guard text != clockText, bounds.height > 0, let device = device else { return }
        clockText = text
        let scale = metal.contentsScale, high = bounds.height
        let size = CGSize(width: high * 0.8, height: high * 0.3)
        let wide = Int(size.width * scale), tall = Int(size.height * scale)
        guard wide > 0, tall > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: wide * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else { return }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        func write(_ text: String, _ font: NSFont, _ base: CGFloat, _ alpha: CGFloat) {
            let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(alpha)])
            line.draw(at: NSPoint(x: (size.width - line.size().width) / 2, y: base))
        }
        write(date, .systemFont(ofSize: high * 0.026, weight: .semibold), high * 0.262, 0.95)
        let digits = NSFont.systemFont(ofSize: high * 0.235, weight: .semibold)
        write(time, digits, high * 0.262 - digits.ascender + digits.ascender - digits.capHeight + digits.descender - high * 0.012, 1)
        NSGraphicsContext.restoreGraphicsState()
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: wide, height: tall, mipmapped: false)
        plan.usage = .shaderRead
        clock = device.makeTexture(descriptor: plan)
        clock?.replace(region: MTLRegionMake2D(0, 0, wide, tall), mipmapLevel: 0, withBytes: data, bytesPerRow: wide * 4)
        clockBox = CGRect(x: -0.4, y: top / high, width: 0.8, height: 0.3)
        judge()
    }

    // MARK: Une image

    private struct Values {
        var size = SIMD4<Float>.zero        // largeur, hauteur, temps, graves
        var style = SIMD4<Float>.zero       // étirée, cadre, couleurs, fondu
        var clock = SIMD4<Float>.zero       // position et taille, en parts de la hauteur
        var extra = SIMD4<Float>.zero       // heure visible, derrière, sujet avant, sujet après
        var motion = SIMD4<Float>.zero      // en mouvement, proportions avant et après
        var before = Living()
        var after = Living()
        var ink = SIMD4<Float>.zero         // la couleur de l'heure
    }

    private struct Living {
        var a = SIMD4<Float>.zero, b = SIMD4<Float>.zero, c = SIMD4<Float>.zero
        init() {}
        init(_ life: Life) {
            a = SIMD4(life.smoke, life.flow, life.ripple, life.sway)
            b = SIMD4(life.lights, life.fire, 0, 0)
            c = SIMD4(life.embers, life.snow, life.rain, life.dust)
        }
    }

    /// La nouvelle image de la vidéo, si elle est arrivée.
    private func readFilm() {
        guard let film = film, let frame = film.next() else { return }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let wide = CVPixelBufferGetWidth(frame), tall = CVPixelBufferGetHeight(frame)
        guard wide > 0, tall > 0, let base = CVPixelBufferGetBaseAddress(frame) else { return }
        let first = filmTexture == nil
        if first {
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: wide, height: tall, mipmapped: true)
            plan.usage = .shaderRead
            filmTexture = device?.makeTexture(descriptor: plan)
        }
        guard let target = filmTexture, target.width == wide, target.height == tall else { return }
        target.replace(region: MTLRegionMake2D(0, 0, wide, tall), mipmapLevel: 0, withBytes: base,
                       bytesPerRow: CVPixelBufferGetBytesPerRow(frame))
        blur(target)
        if first {
            old = new
            new = Scene(cover: target, aspect: Float(wide) / Float(tall))
            maskPixels = nil
            fade = old == nil ? 1 : 0
            judge()
        }
    }

    /// Les versions réduites de l'image, qui servent au flou.
    private func blur(_ image: MTLTexture) {
        guard let order = queue?.makeCommandBuffer(), let copy = order.makeBlitCommandEncoder() else { return }
        copy.generateMipmaps(for: image)
        copy.endEncoding()
        order.commit()
    }

    func step(_ elapsed: Double) {
        let dt = Float(elapsed)
        inkShown += (ink - inkShown) * min(1, dt * 3)     // d'une pochette à l'autre, la couleur glisse
        readFilm()
        if moving { time += dt }
        let wanted = moving ? min(1, max(0, beat())) : 0
        // Monte vite avec les graves, redescend en douceur.
        pulse += (wanted - pulse) * (1 - pow(wanted > pulse ? 0.001 : 0.06, dt))
        fade = min(1, fade + dt / 1.4)
        let slide = 1 - pow(0.02, dt)
        weights += (style.weights - weights) * slide
        behind += ((depth ? 1 : 0) - behind) * slide
        draw()
    }

    /// Pour montrer tout de suite le bon style, sans glissement.
    func settle() {
        weights = style.weights
        behind = depth ? 1 : 0
        fade = 1
    }

    private func draw() {
        guard metal.drawableSize.width > 1, new != nil, let target = metal.nextDrawable(),
              let order = queue?.makeCommandBuffer(), paint(on: target.texture, with: order) else { return }
        order.present(target)
        order.commit()
        frames += 1
        if fade >= 1 { old = nil }
    }

    private func paint(on target: MTLTexture, with order: MTLCommandBuffer) -> Bool {
        guard let pipeline = pipeline, let finish = finish, let haze = haze, let new = new else { return false }
        let tall = min(target.height, fineness), wide = max(1, target.width * tall / max(1, target.height))
        if canvas?.width != wide || canvas?.height != tall {
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: wide, height: tall, mipmapped: false)
            plan.usage = [.renderTarget, .shaderRead]
            plan.storageMode = .private
            canvas = device?.makeTexture(descriptor: plan)
            trail = device?.makeTexture(descriptor: plan)
        }
        guard let canvas = canvas, let trail = trail else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = canvas
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = trail
        pass.colorAttachments[1].loadAction = .dontCare
        pass.colorAttachments[1].storeAction = .store
        guard let pen = order.makeRenderCommandEncoder(descriptor: pass) else { return false }
        var values = Values()
        values.size = SIMD4(Float(wide), Float(tall), time, pulse)
        values.style = SIMD4(weights.x, weights.y, weights.z, fade * fade * (3 - 2 * fade))
        values.clock = SIMD4(Float(clockBox.minX), Float(clockBox.minY), Float(clockBox.width), Float(clockBox.height))
        values.extra = SIMD4(clock == nil ? 0 : weights.x, behind, old?.mask == nil ? 0 : 1, new.mask == nil ? 0 : 1)
        values.motion = SIMD4(moving ? 1 : 0, old?.aspect ?? 1, new.aspect, Float(tall))
        values.ink = SIMD4(inkShown, 1)
        if moving {
            values.before = Living((old?.life ?? Life()).times(force))
            values.after = Living(new.life.times(force))
        }
        pen.setRenderPipelineState(pipeline)
        pen.setFragmentBytes(&values, length: MemoryLayout<Values>.stride, index: 0)
        // Une place vide ferait échouer le dessin : on y met la pochette, que le calcul ignore.
        let past = old ?? new
        for (index, image) in [past.cover, new.cover, past.mask ?? past.cover, new.mask ?? new.cover, haze,
                               past.zones ?? past.cover, new.zones ?? new.cover].enumerated() {
            pen.setFragmentTexture(image, index: index)
        }
        pen.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        pen.endEncoding()

        // Puis à la taille de l'écran : l'heure nette, les bords sombres, le grain.
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[1].texture = nil
        guard let last = order.makeRenderCommandEncoder(descriptor: pass) else { return false }
        values.size = SIMD4(Float(target.width), Float(target.height), time, pulse)
        last.setRenderPipelineState(finish)
        last.setFragmentBytes(&values, length: MemoryLayout<Values>.stride, index: 0)
        last.setFragmentTexture(canvas, index: 0)
        last.setFragmentTexture(clock ?? canvas, index: 1)
        last.setFragmentTexture(trail, index: 2)
        last.setFragmentTexture(new.cover, index: 3)
        last.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        last.endEncoding()
        return true
    }

    /// Essai : l'image à un instant donné, et le temps qu'elle a pris à la carte graphique.
    func still(at moment: Float, width: Int, height: Int, bass: Float = 0) -> (image: CGImage, cost: Double)? {
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        plan.usage = [.renderTarget, .shaderRead]
        plan.storageMode = .managed
        guard let target = device?.makeTexture(descriptor: plan), let order = queue?.makeCommandBuffer() else { return nil }
        settle()
        (time, pulse) = (moment, bass)
        guard paint(on: target, with: order), let copy = order.makeBlitCommandEncoder() else { return nil }
        copy.synchronize(resource: target)
        copy.endEncoding()
        order.commit()
        order.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let source = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return (image, order.gpuEndTime - order.gpuStartTime)
    }
}

/// Compilé au premier affichage : les outils Apple sans Xcode n'ont pas de compilateur Metal.
private let ambientShader = """
#include <metal_stdlib>
using namespace metal;

struct Vie { float4 a; float4 b; float4 c; };   // l'ordre de `Living`
struct Valeurs { float4 size; float4 style; float4 clock; float4 extra; float4 motion; Vie avant; Vie apres; float4 encre; };
struct Point { float4 position [[position]]; };

vertex Point plein(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * 2.0 - 1.0, 0.0, 1.0) };
}

// Au-delà de ses bords, la pochette se prolonge en miroir.
constexpr sampler miroir(filter::linear, mip_filter::linear, address::mirrored_repeat);
constexpr sampler bis(filter::linear, address::repeat);
constexpr sampler tendu(filter::linear, address::clamp_to_edge);
constexpr sampler net(filter::linear, address::clamp_to_zero);

// Un courant lent, comme sous l'eau.
float2 courant(float2 p, float t) {
    return 0.5 * float2(sin(p.y * 4.1 + t * 0.53) + sin(p.y * 7.3 - t * 0.37 + p.x * 3.0),
                        sin(p.x * 3.7 - t * 0.45) + sin(p.x * 6.1 + t * 0.31 + p.y * 2.3));
}

// La pochette peut faire 1024 ou 2048 points : les étages de flou se comptent à partir de 1024.
float cran(texture2d<float> image) { return log2(float(image.get_height()) / 1024.0); }
// L'étage qui convient à une image dessinée sur `haut` points.
float etage(texture2d<float> image, float haut) { return max(0.0, log2(float(image.get_height()) / max(1.0, haut))); }

// Un flou d'autant plus large que `r` est grand, en part de la pochette.
float3 flou(texture2d<float> image, float2 uv, float r, float grain, float base) {
    if (r < 0.0012) return image.sample(miroir, uv, level(base)).rgb;
    float etage = max(base, log2(r * 1024.0 * 0.42) + cran(image));
    float3 somme = image.sample(miroir, uv, level(etage)).rgb;
    for (int i = 1; i <= 20; i++) {
        float angle = float(i) * 2.399963 + grain, loin = r * sqrt(float(i) / 20.0);
        somme += image.sample(miroir, uv + loin * float2(cos(angle), sin(angle)), level(etage)).rgb;
    }
    return somme / 21.0;
}

float hasard(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float bruit(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hasard(i), hasard(i + float2(1, 0)), f.x), mix(hasard(i + float2(0, 1)), hasard(i + float2(1, 1)), f.x), f.y);
}

// Une volute : une brume qui se tord sur elle-même en montant.
float volute(texture2d<float> voile, float2 p, float t) {
    float2 q = p * float2(1.5, 2.3) + float2(-t * 0.10, t * 0.16);
    float2 tord = float2(voile.sample(bis, (q + float2(t * 0.09, 0.0)) / 16.0).r, voile.sample(bis, (q + float2(5.2, -t * 0.07)) / 16.0).r);
    float masse = smoothstep(0.34, 0.74, voile.sample(bis, (q * 0.9 + 1.9 * tord) / 16.0).r);
    // Des filets clairs dans la masse, là où la brume se replie.
    float pli = 1.0 - abs(2.0 * voile.sample(bis, (q * 1.5 + 3.4 * tord.yx + 4.1) / 16.0).r - 1.0);
    return masse * (0.30 + 0.95 * smoothstep(0.62, 1.0, pli));
}

// Le décor : ce qui est doux dérive, l'eau ondule, les flammes montent, la route défile.
float3 decor(texture2d<float> image, texture2d<float> zones, float2 uv, float r, constant Vie &vie, float t, float grain, float base, thread float2 &decale) {
    float4 z = zones.sample(miroir, uv, level(0));
    float2 d = z.g * vie.a.z * float2(0.0075 * sin(uv.y * 95.0 + t * 1.9 + 3.0 * sin(uv.x * 8.0 + t * 0.6)),
                                      0.004 * sin(uv.y * 58.0 - t * 1.5 + uv.x * 19.0));
    d += z.g * vie.a.w * float2(0.004 * sin(uv.x * 16.0 + t * 1.1 + uv.y * 9.0), 0.002 * sin(uv.x * 12.0 + t * 0.8));
    float feu = z.a * min(1.0, vie.b.y);
    d += feu * 0.006 * float2(sin(uv.y * 42.0 + t * 7.0), 0.6 * sin(uv.x * 37.0 + t * 9.0));
    decale = d;
    if (r >= 0.0012) return flou(image, uv + d, r, grain, base);

    // Deux copies décalées dans le temps se relaient : le courant avance sans jamais s'étirer.
    // Le signe est celui du mouvement : vers la droite, un peu vers le haut.
    float2 v = z.r * vie.a.y * (float2(0.07, -0.015) + 0.035 * courant(uv * 1.6 + 2.0, t * 0.4)) - feu * float2(0.0, 0.09);
    // Vers les côtés flous, le courant s'éteint : sans cela, une cassure se voyait au bord de la pochette.
    float franc = 1.0 - smoothstep(0.0, 0.0012, r);
    v *= franc;
    float allure = 0.17;
    float un = fract(t * allure), deux = fract(t * allure + 0.5);
    float3 c = mix(image.sample(miroir, uv + d - v * (un - 0.5), level(base)).rgb,
                   image.sample(miroir, uv + d - v * (deux - 0.5), level(base)).rgb, abs(2.0 * un - 1.0));
    return c;
}

// Des points de lumière dans l'air ; `sens` : vers où ils vont.
float grains(float2 p, float t, float2 sens, float taille, float serre) {
    float somme = 0.0;
    for (int k = 0; k < 3; k++) {
        float loin = serre * (1.0 + 0.55 * float(k));
        float2 q = p * loin - sens * t * loin * (1.0 - 0.2 * float(k)) + float(k) * 17.3;
        q.x += 0.35 * sin(t * 0.7 + q.y * 0.9 + float(k));
        float2 i = floor(q), f = fract(q) - 0.5;
        float h = hasard(i), g = hasard(i + 31.7);
        float2 place = 0.62 * (float2(h, g) - 0.5);
        float vif = h > 0.45 ? 0.35 + 0.65 * pow(0.5 + 0.5 * sin(t * (0.6 + 1.7 * g) + h * 40.0), 2.0) : 0.0;
        somme += vif * smoothstep(taille * loin * (0.6 + 0.8 * g), 0.0, length(f - place));
    }
    return somme;
}

struct Vue { float3 couleur; float sujet; float2 lieu; float net; };

Vue scene(texture2d<float> voile, texture2d<float> image, texture2d<float> masque, texture2d<float> zones,
          float coupe, float forme, constant Vie &vie, float2 p, constant Valeurs &v, float grain) {
    float t = v.size.z, bas = v.size.w, bouge = v.motion.x;
    float3 total = float3(0.0);
    float sujet = 0.0, nettete = 0.0, base = etage(image, v.motion.w), pas2 = cran(image);
    float2 lieu = float2(0.0);
    float2 f = courant(p, t) * bouge;
    float cote = smoothstep(0.34, 0.85, abs(p.x) - 0.5 * forme + 0.5);
    float2 pas = bouge * float2(sin(t * 0.31), 0.6 * cos(t * 0.23)) * 0.017;
    bool vivante = dot(vie.a, float4(1.0)) + dot(vie.b, float4(1.0)) > 0.001;

    if (v.style.x > 0.003) {
        // La pochette occupe toute la hauteur et respire avec les graves.
        float zoom = 1.035 + 0.02 * bouge * sin(t * 0.17) + 0.018 * bas;
        float2 uv = p / float2(forme, 1.0) / zoom + 0.5 + f * 0.05 * cote;
        // Passé le bord de la pochette, il ne reste vite que ses couleurs : aucun reflet reconnaissable.
        float r = 0.17 * smoothstep(0.465, 0.66, abs(p.x) - 0.5 * forme + 0.5);
        // La pochette reste d'un seul morceau. Le relief est une déformation douce et continue :
        // aucun bord ne se voit deux fois, même quand le découpage est imparfait.
        float avant = coupe > 0.5 ? masque.sample(miroir, uv, level(0)).g : 0.0;
        uv += f * 0.0022 + pas * mix(-0.6, 0.8, avant);
        if (vie.b.y > 0.01) {
            // Les flammes dansent, la pointe plus que la base.
            float feu = min(1.0, vie.b.y) * smoothstep(0.03, 0.5, zones.sample(miroir, uv, level(2.5)).a);
            float cime = 1.0 - smoothstep(0.0, 0.35, zones.sample(miroir, uv - float2(0.0, 0.10), level(3.0)).a);
            feu *= 0.35 + 0.65 * cime;
            uv += feu * float2(0.013 * sin(uv.y * 24.0 + t * 6.3) + 0.006 * sin(uv.y * 47.0 + t * 11.0),
                               0.012 * (bruit(float2(uv.x * 14.0, t * 4.5)) - 0.5));
        }
        sujet = coupe > 0.5 ? masque.sample(net, uv).r : 0.0;
        float2 decale = float2(0.0);
        float3 c = vivante ? decor(image, zones, uv, r, vie, t, grain, base, decale) : flou(image, uv, r, grain, base);
        // Ce que la dernière étape rendra net : la pochette, pas les côtés flous ni ce qui dérive.
        nettete = v.style.x * (1.0 - smoothstep(0.0, 0.004, r));
        if (vivante) nettete *= 1.0 - min(1.0, 1.5 * zones.sample(miroir, uv, level(0)).r * vie.a.y);
        lieu = uv + decale - (p / float2(forme, 1.0) + 0.5);

        if (vivante) {
            // La fumée s'écarte en douceur du sujet : pas de bord net, donc pas de silhouette découpée.
            float ouvert = 1.0 - 0.8 * avant;
            float3 ton = image.sample(miroir, float2(0.5), level(10.0 + pas2)).rgb;
            // Sur une pochette noire, la fumée prend la couleur de l'ensemble, éclaircie.
            ton *= 0.34 / max(0.10, max(ton.r, max(ton.g, ton.b)));
            float3 teinte = image.sample(miroir, uv, level(7.0 + pas2)).rgb * 0.9 + ton * 0.6 + 0.02;
            teinte *= 1.0 + 0.5 * bas;
            float dense = volute(voile, p + 0.4 * pas, t) * vie.a.x * mix(0.4, 1.0, smoothstep(-0.45, 0.4, p.y)) * ouvert;
            c = mix(c, teinte, min(0.6, 0.62 * dense));
            nettete *= 1.0 - min(0.6, 0.62 * dense);

            // Phares, néons, étoiles : une respiration douce, sans frontière au milieu d'un objet.
            float4 z = zones.sample(miroir, uv, level(0));
            float halo = zones.sample(miroir, uv, level(3.5)).b;
            float vif = bruit(uv * 2.2 + float2(t * 0.55, -t * 0.4));
            float force = vie.b.x * (0.15 + 0.6 * vif + 0.8 * bas);
            c *= 1.0 + z.b * vie.b.x * (0.45 * vif - 0.2 + 0.35 * bas);
            c += image.sample(miroir, uv, level(4.5 + pas2)).rgb * halo * force * 0.8;
            // Une lumière passe de temps en temps, comme des phares sur un mur.
            float balai = fract(t / 13.0) * 3.4 - 1.7;
            float rai = smoothstep(0.5, 0.0, abs(p.x + 0.35 * p.y - balai)) * min(1.0, vie.b.x);
            c += c * rai * 0.45 + teinte * rai * 0.05;
            // La lueur des flammes tremble.
            float lueur = zones.sample(miroir, uv, level(4.0)).a * min(1.0, vie.b.y);
            c *= 1.0 + lueur * 0.5 * (bruit(float2(t * 6.0, 3.0)) - 0.35);
            float air = 1.0 - 0.7 * avant;
            if (vie.c.w > 0.01) c += float3(1.0, 0.95, 0.86) * grains(p, t, float2(0.02, -0.014), 0.0032, 7.0) * vie.c.w * 0.3 * air;
            if (vie.c.x > 0.01) c += float3(1.0, 0.45, 0.12) * grains(p, t, float2(0.02, -0.11), 0.004, 6.0) * vie.c.x * 0.8;
            if (vie.c.y > 0.01) c += float3(0.95, 0.97, 1.0) * grains(p, t, float2(0.02, 0.075), 0.0055, 7.0) * vie.c.y * 0.6;
            if (vie.c.z > 0.01) {
                float2 q = float2(p.x + 0.12 * p.y, p.y) * float2(70.0, 3.2);
                float colonne = hasard(float2(floor(q.x), 4.0));
                float goutte = fract(q.y - t * (3.0 + 2.0 * colonne) + colonne * 9.0);
                c += 0.14 * vie.c.z * step(0.55, colonne) * smoothstep(0.75, 1.0, goutte) * smoothstep(0.5, 0.1, abs(fract(q.x) - 0.5));
            }
        }
        total += v.style.x * c;
    }
    if (v.style.y > 0.003) {
        float2 uv = p / float2(forme, 1.0) / 1.035 + 0.5 + f * (0.0022 + 0.05 * cote) - 0.6 * pas;
        float3 c = flou(image, uv, 0.05 + 0.04 * cote, grain, base) * 0.6;
        if (vivante) {
            c = mix(c, image.sample(miroir, uv, level(6.0 + pas2)).rgb * 0.9 + 0.05, min(0.6, 0.55 * volute(voile, p, t) * vie.a.x));
            c += float3(1.0, 0.95, 0.86) * grains(p, t, float2(0.02, -0.014), 0.0036, 7.0) * vie.c.w * 0.45;
        }
        total += v.style.y * c;
    }
    if (v.style.z > 0.003) {
        // Ses couleurs seules, qui se mélangent.
        float2 q = p * 0.5 + f * 0.17;
        float tour = t * 0.05 * bouge + length(p) * 0.7;
        q = float2x2(cos(tour), sin(tour), -sin(tour), cos(tour)) * q;
        q += courant(q * 1.7 + 3.0, t * 0.8) * 0.12 * bouge;
        float3 c = flou(image, q + 0.5, 0.2, grain, base);
        float gris = dot(c, float3(0.2126, 0.7152, 0.0722));
        c = max(float3(0.0), mix(float3(gris), c, 1.35)) * (0.74 + 0.16 * bas);
        total += v.style.z * c;
    }
    return { total, sujet, lieu, nettete };
}

// La scène, sans l'heure ; le sujet est gardé à part.
struct Toiles { float4 scene [[color(0)]]; float4 lieu [[color(1)]]; };

fragment Toiles vivante(Point point [[stage_in]], constant Valeurs &v [[buffer(0)]],
                        texture2d<float> avant [[texture(0)]], texture2d<float> apres [[texture(1)]],
                        texture2d<float> masqueAvant [[texture(2)]], texture2d<float> masqueApres [[texture(3)]],
                        texture2d<float> voile [[texture(4)]],
                        texture2d<float> zonesAvant [[texture(5)]], texture2d<float> zonesApres [[texture(6)]]) {
    float2 pixel = point.position.xy;
    float2 p = (pixel - 0.5 * v.size.xy) / v.size.y;
    float grain = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853;
    Vue vue = scene(voile, apres, masqueApres, zonesApres, v.extra.w, v.motion.z, v.apres, p, v, grain);
    if (v.style.w < 0.999) {
        Vue ancienne = scene(voile, avant, masqueAvant, zonesAvant, v.extra.z, v.motion.y, v.avant, p, v, grain);
        vue.couleur = mix(ancienne.couleur, vue.couleur, v.style.w);
        vue.sujet = mix(ancienne.sujet, vue.sujet, v.style.w);
        vue.net *= v.style.w;
    }
    return { float4(vue.couleur, vue.sujet), float4(vue.lieu, vue.net, 1.0) };
}

fragment float4 ambiance(Point point [[stage_in]], constant Valeurs &v [[buffer(0)]],
                         texture2d<float> toile [[texture(0)]], texture2d<float> heure [[texture(1)]],
                         texture2d<float> trace [[texture(2)]], texture2d<float> image [[texture(3)]]) {
    float2 pixel = point.position.xy;
    float2 p = (pixel - 0.5 * v.size.xy) / v.size.y;
    float grain = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853;
    float4 vue = toile.sample(tendu, pixel / v.size.xy);
    float3 c = vue.rgb;
    // La scène est calculée en plus petit : on lui rend les détails fins de la pochette, à la taille de l'écran.
    float4 repere = trace.sample(tendu, pixel / v.size.xy);
    if (repere.z > 0.01) {
        float2 uv = p / float2(v.motion.z, 1.0) + 0.5 + repere.xy;
        float3 fin = image.sample(miroir, uv, level(etage(image, v.size.y))).rgb;
        float3 gros = image.sample(miroir, uv, level(etage(image, v.motion.w) + 0.45)).rgb;
        c = max(float3(0.0), c + (fin - gros) * repere.z);
    }
    // Les bords s'assombrissent, le bas un peu plus : le lecteur reste lisible.
    float2 coin = p / float2(v.size.x / v.size.y, 1.0);
    c *= 1.0 - 0.42 * smoothstep(0.32, 0.78, length(coin));
    c *= 1.0 - 0.38 * smoothstep(0.12, 0.5, p.y);

    if (v.extra.x > 0.003) {
        c *= 1.0 - 0.2 * v.extra.x * smoothstep(-0.12, -0.5, p.y);
        float2 q = (float2(p.x, p.y + 0.5) - v.clock.xy) / v.clock.zw;
        float4 chiffres = heure.sample(net, q);
        // Le sujet passe devant l'heure.
        float place = v.extra.x * (1.0 - v.extra.y * smoothstep(0.35, 0.65, vue.a));
        // La couleur de la pochette, un peu plus claire en haut des chiffres.
        float3 encre = mix(v.encre.rgb, float3(1.0), 0.22 * smoothstep(0.75, 0.1, q.y) * step(0.4, dot(v.encre.rgb, float3(0.3333))));
        c = mix(c, encre, chiffres.a * place * 0.96);
    }
    // Un grain invisible, contre les bandes dans les dégradés.
    c += (grain / 6.2831853 - 0.5) / 255.0;
    return float4(c, 1.0);
}
"""
