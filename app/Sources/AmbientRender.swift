import AppKit
import CoreText
import Metal
import QuartzCore
import Vision

/// Une pochette prête pour la carte graphique, avec le découpage de son sujet quand il y en a un.
struct AmbientArt: @unchecked Sendable {
    static let side = 1024
    static let maskSide = 256
    let pixels: [UInt8]      // BGRA, carré
    let mask: [UInt8]?       // 0 : le fond ; 255 : le sujet
    var front: [UInt8]?      // ce qui reste net devant : le sujet et les lettres du titre
    var plate: [UInt8]?      // le décor seul, reconstitué derrière
    var zones: [UInt8]?      // où ça bouge (`LifeMap.Zones`)
    var life = Life()
    var alone = false        // le sujet ne touche pas les côtés : pas de reflet de lui à gauche et à droite

    init(pixels: [UInt8], mask: [UInt8]?) {
        self.pixels = pixels
        self.mask = mask
    }

    /// Tout se passe sur le Mac : la pochette n'est envoyée nulle part.
    /// `asleep` : la pochette seule, tout de suite, le temps de l'analyser.
    init?(_ picture: CGImage, asleep: Bool = false) {
        let side = Self.side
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
        mask = found
        awaken(square.image)
    }

    // MARK: Lui donner vie

    /// Reconnaît ce qu'il y a sur l'image, puis prépare le décor et la carte des mouvements.
    private mutating func awaken(_ image: CGImage) {
        let small = Self.maskSide, step = Self.side / small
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
                        for dx in stride(from: 0, to: step, by: 2) { sum += Int(pixels[((y * step + dy) * Self.side + x * step + dx) * 4 + 2 - c]) }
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
            var count = 0, persons = 0, left = small, right = 0, top = small, low = 0
            for y in 0..<small {
                for x in 0..<small where mask[y * small + x] > 127 {
                    count += 1
                    if body.at[y * small + x] > 0.5 { persons += 1 }
                    left = min(left, x); right = max(right, x); top = min(top, y); low = max(low, y)
                }
            }
            facts.subject = Float(count) / Float(small * small)
            facts.people = Float(persons) / Float(max(1, count))
            facts.wide = Double(right - left) > 1.25 * Double(low - top)
        }
        let letters = LifeMap.letters(red: channels[0], green: channels[1], blue: channels[2], words: words)
        if mask != nil || letters.mean > 0.001 {
            let front = letters.at.indices.map { max(mask?[$0] ?? 0, UInt8(letters.at[$0] * 255)) }
            self.front = front
            plate = Self.plate(pixels, channels, front)
            let sides = (0..<small).filter { front[$0 * small + 2] > 127 || front[$0 * small + small - 3] > 127 }.count
            alone = sides < small / 50
        }
        var names: [String: Float] = [:]
        for one in labels.results ?? [] where one.confidence > 0.05 { names[one.identifier] = one.confidence }
        life = Life(labels: names, facts: facts)
        if ProcessInfo.processInfo.environment["LUCARNE_VIE"] != nil { print("SONDE info \(facts) \(names.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \(Int($0.value * 100))" })") }
    }

    /// La pochette sans son sujet : le trou se remplit avec les couleurs du décor autour.
    private static func plate(_ pixels: [UInt8], _ channels: [Field], _ mask: [UInt8]) -> [UInt8] {
        let small = maskSide, step = side / small
        // Le trou déborde un peu du sujet, sinon un liseré de sa couleur resterait.
        let hole = Field(side: small, mask.map { Float($0) / 255 }).blurred(2).map { LifeMap.smooth(0.02, 0.25, $0) }
        let fill = LifeMap.filled(channels, hole: hole).map { $0 }
        var made = pixels
        for y in 0..<side {
            let v = max(0, min(Float(small - 1), (Float(y) + 0.5) / Float(step) - 0.5)), y0 = Int(v), y1 = min(small - 1, y0 + 1), fy = v - Float(y0)
            for x in 0..<side {
                let u = max(0, min(Float(small - 1), (Float(x) + 0.5) / Float(step) - 0.5)), x0 = Int(u), x1 = min(small - 1, x0 + 1), fx = u - Float(x0)
                let a = y0 * small + x0, b = y0 * small + x1, c = y1 * small + x0, d = y1 * small + x1
                let wa = (1 - fx) * (1 - fy), wb = fx * (1 - fy), wc = (1 - fx) * fy, wd = fx * fy
                let gone = hole.at[a] * wa + hole.at[b] * wb + hole.at[c] * wc + hole.at[d] * wd
                guard gone > 0.003 else { continue }
                let i = (y * side + x) * 4
                for k in 0..<3 {
                    let tone = fill[k].at[a] * wa + fill[k].at[b] * wb + fill[k].at[c] * wc + fill[k].at[d] * wd
                    made[i + 2 - k] = UInt8(min(255, max(0, Float(pixels[i + 2 - k]) * (1 - gone) + tone * 255 * gone)))
                }
            }
        }
        return made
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
        return made.map { AmbientArt(pixels: $0.pixels, mask: nil) }
    }

    private static func draw(_ side: Int, _ work: (CGContext) -> Void) -> (pixels: [UInt8], image: CGImage)? {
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
    private static func subject(of image: CGImage) -> [UInt8]? {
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
        return ClockDepth.useful(small) ? small : nil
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
    private let device = MTLCreateSystemDefaultDevice()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var finish: MTLRenderPipelineState?
    private var haze: MTLTexture?
    /// La scène est dessinée à la taille de la pochette, puis agrandie : quatre fois moins de travail.
    private var canvas: MTLTexture?
    private static let canvasHeight = 1000
    private struct Scene {
        var cover: MTLTexture
        var mask, plate, zones: MTLTexture?
        var life = Life()
        var alone = false
        var aspect: Float = 1      // une vidéo peut être plus large que haute
    }
    private var old: Scene?
    private var new: Scene?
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
        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let plan = MTLRenderPipelineDescriptor()
            plan.vertexFunction = library.makeFunction(name: "plein")
            plan.fragmentFunction = library.makeFunction(name: "ambiance")
            plan.colorAttachments[0].pixelFormat = .bgra8Unorm
            finish = try device.makeRenderPipelineState(descriptor: plan)
            plan.fragmentFunction = library.makeFunction(name: "vivante")
            plan.colorAttachments[0].pixelFormat = .rgba16Float
            pipeline = try device.makeRenderPipelineState(descriptor: plan)
            haze = Haze.pixels().withUnsafeBytes { texture([UInt8]($0), Haze.side, .r16Unorm, 2, mipmaps: false) }
        } catch {
            NSLog("Lucarne, écran d'ambiance : \(error)")
        }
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
        guard let cover = texture(art.pixels, AmbientArt.side, .bgra8Unorm, 4, mipmaps: true) else { return }
        old = once ? nil : new
        new = Scene(cover: cover,
                    mask: art.front.flatMap { texture(ClockDepth.layers(art.mask, front: $0), AmbientArt.maskSide, .rg8Unorm, 2, mipmaps: false) },
                    plate: art.plate.flatMap { texture($0, AmbientArt.side, .bgra8Unorm, 4, mipmaps: true) },
                    zones: art.zones.flatMap { texture($0, AmbientArt.maskSide, .rgba8Unorm, 4, mipmaps: true) }, life: art.life, alone: art.alone)
        maskPixels = art.mask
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
    }

    private struct Living {
        var a = SIMD4<Float>.zero, b = SIMD4<Float>.zero, c = SIMD4<Float>.zero
        init() {}
        init(_ life: Life) {
            a = SIMD4(life.smoke, life.flow, life.ripple, life.sway)
            b = SIMD4(life.lights, life.fire, life.drive, life.engine)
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
        let tall = min(target.height, Self.canvasHeight), wide = max(1, target.width * tall / max(1, target.height))
        if canvas?.width != wide || canvas?.height != tall {
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: wide, height: tall, mipmapped: false)
            plan.usage = [.renderTarget, .shaderRead]
            plan.storageMode = .private
            canvas = device?.makeTexture(descriptor: plan)
        }
        guard let canvas = canvas else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = canvas
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let pen = order.makeRenderCommandEncoder(descriptor: pass) else { return false }
        var values = Values()
        values.size = SIMD4(Float(wide), Float(tall), time, pulse)
        values.style = SIMD4(weights.x, weights.y, weights.z, fade * fade * (3 - 2 * fade))
        values.clock = SIMD4(Float(clockBox.minX), Float(clockBox.minY), Float(clockBox.width), Float(clockBox.height))
        values.extra = SIMD4(clock == nil ? 0 : weights.x, behind, old?.mask == nil ? 0 : old?.alone == true ? 2 : 1,
                              new.mask == nil ? 0 : new.alone ? 2 : 1)
        values.motion = SIMD4(moving ? 1 : 0, old?.aspect ?? 1, new.aspect, 0)
        if moving {
            values.before = Living((old?.life ?? Life()).times(force))
            values.after = Living(new.life.times(force))
        }
        pen.setRenderPipelineState(pipeline)
        pen.setFragmentBytes(&values, length: MemoryLayout<Values>.stride, index: 0)
        // Une place vide ferait échouer le dessin : on y met la pochette, que le calcul ignore.
        let past = old ?? new
        for (index, image) in [past.cover, new.cover, past.mask ?? past.cover, new.mask ?? new.cover, haze,
                               past.plate ?? past.cover, new.plate ?? new.cover, past.zones ?? past.cover, new.zones ?? new.cover].enumerated() {
            pen.setFragmentTexture(image, index: index)
        }
        pen.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        pen.endEncoding()

        // Puis à la taille de l'écran : l'heure nette, les bords sombres, le grain.
        pass.colorAttachments[0].texture = target
        guard let last = order.makeRenderCommandEncoder(descriptor: pass) else { return false }
        values.size = SIMD4(Float(target.width), Float(target.height), time, pulse)
        last.setRenderPipelineState(finish)
        last.setFragmentBytes(&values, length: MemoryLayout<Values>.stride, index: 0)
        last.setFragmentTexture(canvas, index: 0)
        last.setFragmentTexture(clock ?? canvas, index: 1)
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

    /// Compilé au premier affichage : les outils Apple sans Xcode n'ont pas de compilateur Metal.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vie { float4 a; float4 b; float4 c; };   // l'ordre de `Living`
    struct Valeurs { float4 size; float4 style; float4 clock; float4 extra; float4 motion; Vie avant; Vie apres; };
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

    // Un flou d'autant plus large que `r` est grand, en part de la pochette.
    float3 flou(texture2d<float> image, float2 uv, float r, float grain) {
        if (r < 0.0012) return image.sample(miroir, uv, level(0)).rgb;
        float etage = max(0.0, log2(r * 1024.0 * 0.42));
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
    float3 decor(texture2d<float> image, texture2d<float> zones, float2 uv, float r, constant Vie &vie, float t, float grain) {
        float4 z = zones.sample(miroir, uv, level(0));
        float2 d = z.g * vie.a.z * float2(0.0125 * sin(uv.y * 95.0 + t * 1.9 + 3.0 * sin(uv.x * 8.0 + t * 0.6)),
                                          0.0065 * sin(uv.y * 58.0 - t * 1.5 + uv.x * 19.0));
        d += z.g * vie.a.w * float2(0.010 * sin(uv.x * 16.0 + t * 1.1 + uv.y * 9.0), 0.005 * sin(uv.x * 12.0 + t * 0.8));
        float feu = z.a * min(1.0, vie.b.y);
        d += feu * 0.006 * float2(sin(uv.y * 42.0 + t * 7.0), 0.6 * sin(uv.x * 37.0 + t * 9.0));
        if (r >= 0.0012) return flou(image, uv + d, r, grain);

        // Deux copies décalées dans le temps se relaient : le courant avance sans jamais s'étirer.
        // Le signe est celui du mouvement : vers la droite, un peu vers le haut.
        float2 v = z.r * vie.a.y * (1.0 + 0.8 * vie.b.w) * (float2(0.16, -0.035) + 0.10 * courant(uv * 1.6 + 2.0, t * 0.4)) - feu * float2(0.0, 0.09);
        // Vers les côtés flous, le courant s'éteint : sans cela, une cassure se voyait au bord de la pochette.
        float franc = 1.0 - smoothstep(0.0, 0.0012, r);
        v *= franc;
        float allure = 0.17;
        float un = fract(t * allure), deux = fract(t * allure + 0.5);
        float3 c = mix(image.sample(miroir, uv + d - v * (un - 0.5), level(0)).rgb,
                       image.sample(miroir, uv + d - v * (deux - 0.5), level(0)).rgb, abs(2.0 * un - 1.0));
        if (vie.b.z > 0.01) {
            // Le décor file vers l'arrière, plus vite près du sol, avec un flou de vitesse.
            float3 file = float3(0.0);
            float loin = 0.22 * (0.35 + uv.y);
            for (int k = 0; k < 2; k++) {
                float phase = fract(t * 0.55 + 0.5 * float(k)), poids = 1.0 - abs(2.0 * phase - 1.0);
                float3 trace = float3(0.0);
                for (int i = 0; i < 9; i++) {
                    float x = (float(i) - 4.0 + grain / 6.2831853 - 0.5) / 9.0;
                    trace += image.sample(miroir, uv + float2((phase - 0.5) * loin * 2.0 + x * loin * 0.8, 0.0), level(1.5)).rgb;
                }
                file += poids * trace / 9.0;
            }
            c = mix(c, file, vie.b.z * franc);
        }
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

    struct Vue { float3 couleur; float sujet; };

    Vue scene(texture2d<float> voile, texture2d<float> image, texture2d<float> masque, texture2d<float> fond, texture2d<float> zones,
              float coupe, float forme, constant Vie &vie, float2 p, constant Valeurs &v, float grain) {
        float t = v.size.z, bas = v.size.w, bouge = v.motion.x;
        float3 total = float3(0.0);
        float sujet = 0.0;
        float2 f = courant(p, t) * bouge;
        float cote = smoothstep(0.34, 0.85, abs(p.x) - 0.5 * forme + 0.5);
        float2 pas = bouge * float2(sin(t * 0.31), 0.6 * cos(t * 0.23)) * 0.017;
        bool vivante = dot(vie.a, float4(1.0)) + dot(vie.b, float4(1.0)) > 0.001;

        if (v.style.x > 0.003) {
            // La pochette occupe toute la hauteur et respire avec les graves.
            float zoom = 1.035 + 0.02 * bouge * sin(t * 0.17) + 0.018 * bas;
            float2 uv = p / float2(forme, 1.0) / zoom + 0.5 + f * 0.05 * cote;
            float r = 0.085 * cote * cote;
            // Le décor glisse d'un côté, le sujet de l'autre : le trou derrière lui est reconstitué.
            float2 derriere = uv + f * 0.0022 - 0.9 * pas;
            float2 devant = uv + 0.8 * pas;
            if (coupe > 0.5) {
                // La caméra avance et recule : le sujet grossit pendant que le décor s'éloigne.
                float recul = bouge * sin(t * 0.21);
                derriere = (derriere - 0.5) * (1.0 - 0.02 + 0.028 * recul) + 0.5;
                devant = (devant - float2(0.5, 0.62)) * (1.0 - 0.012 - 0.026 * recul - 0.012 * bas) + float2(0.5, 0.62);
            }
            devant.y += vie.b.w * 0.0016 * sin(t * 24.0) * (0.6 + 0.4 * sin(t * 1.3));
            devant.x += vie.b.z * 0.012 * sin(t * 0.6);
            if (coupe > 1.5 && vie.a.z > 0.3) {
                // Sur l'eau, il tangue.
                float roulis = 0.03 * min(1.0, vie.a.z) * sin(t * 0.9);
                float2 q = devant - float2(0.5, 0.62);
                devant = float2(q.x - roulis * q.y, q.y + roulis * q.x + 0.006 * sin(t * 1.3)) + float2(0.5, 0.62);
            }
            float3 c = vivante ? decor(fond, zones, derriere, r, vie, t, grain) : flou(image, uv, r, grain);
            float m = 0.0;
            if (vie.b.y > 0.01) {
                // Les flammes dansent, la pointe plus que la base, et leur contour avec elles.
                float feu = min(1.0, vie.b.y) * smoothstep(0.03, 0.5, zones.sample(miroir, devant, level(2.5)).a);
                float cime = 1.0 - smoothstep(0.0, 0.35, zones.sample(miroir, devant - float2(0.0, 0.10), level(3.0)).a);
                feu *= 0.35 + 0.65 * cime;
                devant += feu * float2(0.018 * sin(devant.y * 24.0 + t * 6.3) + 0.009 * sin(devant.y * 47.0 + t * 11.0),
                                       0.018 * (bruit(float2(devant.x * 14.0, t * 4.5)) - 0.5) + 0.008 * sin(t * 9.0 + devant.x * 21.0));
            }
            if (coupe > 0.5) {
                sujet = masque.sample(net, devant).r;
                m = smoothstep(0.5, 0.88, masque.sample(miroir, devant, level(0)).g);
                // Un sujet entouré de décor n'a pas de reflet sur les côtés.
                if (coupe > 1.5) m *= smoothstep(0.51, 0.495, abs(devant.x - 0.5));
            }
            float2 moi = mix(derriere, devant, m);

            float3 teinte = float3(0.0);
            if (vivante) {
                // La fumée passe derrière le sujet, avec la lumière de la pochette.
                float dense = volute(voile, p + 0.4 * pas, t) * vie.a.x * mix(0.55, 1.0, smoothstep(-0.45, 0.4, p.y));
                float3 ton = image.sample(miroir, float2(0.5), level(10.0)).rgb;
                // Sur une pochette noire, la fumée prend la couleur de l'ensemble, éclaircie.
                ton *= 0.34 / max(0.10, max(ton.r, max(ton.g, ton.b)));
                teinte = fond.sample(miroir, derriere, level(6.0)).rgb * 0.9 + ton * 0.6 + 0.02;
                teinte *= 1.0 + 0.7 * bas;
                c = mix(c, teinte, min(0.82, 0.85 * dense));
            }
            if (m > 0.002) c = mix(c, flou(image, devant, r, grain), m);

            if (vivante) {
                // Phares, néons, étoiles : chacun a son rythme, et tous suivent les graves.
                float4 z = zones.sample(miroir, moi, level(0));
                float halo = zones.sample(miroir, moi, level(3.5)).b;
                float vif = bruit(float2(t * 1.6, 0.0) + floor(moi * 5.0) * 3.7);
                float coupure = 1.0 - 0.55 * smoothstep(0.80, 0.86, bruit(float2(t * 5.0, floor(moi.x * 2.0) * 9.1)));
                float force = vie.b.x * (0.25 + 0.75 * vif + 0.9 * bas) * coupure;
                c *= 1.0 + z.b * vie.b.x * (0.9 * vif * coupure - 0.5 + 0.5 * bas);
                c += image.sample(miroir, moi, level(4.5)).rgb * halo * force * 1.1;
                // Une lumière passe de temps en temps, comme des phares sur un mur.
                float balai = fract(t / 11.0) * 3.4 - 1.7;
                float rai = smoothstep(0.42, 0.0, abs(p.x + 0.35 * p.y - balai)) * min(1.0, vie.b.x);
                c += c * rai * 0.75 + teinte * rai * 0.10;
                // La lueur des flammes tremble.
                float lueur = zones.sample(miroir, moi, level(4.0)).a * min(1.0, vie.b.y);
                c *= 1.0 + lueur * 0.55 * (bruit(float2(t * 7.0, 3.0)) - 0.35);
                // Un voile léger passe devant, au ras du sol.
                float ras = volute(voile, p * 0.75 + float2(3.1, 1.7), t * 1.3) * vie.a.x * smoothstep(0.0, 0.5, p.y);
                c = mix(c, teinte, min(0.6, 0.6 * ras));

                float air = 1.0 - 0.6 * m;
                if (vie.c.w > 0.01) c += float3(1.0, 0.95, 0.86) * grains(p, t, float2(0.02, -0.014), 0.0036, 7.0) * vie.c.w * 0.6 * air;
                if (vie.c.x > 0.01) c += float3(1.0, 0.45, 0.12) * grains(p, t, float2(0.02, -0.11), 0.004, 6.0) * vie.c.x * 0.9;
                if (vie.c.y > 0.01) c += float3(0.95, 0.97, 1.0) * grains(p, t, float2(0.02, 0.075), 0.0055, 7.0) * vie.c.y * 0.65;
                if (vie.c.z > 0.01) {
                    float2 q = float2(p.x + 0.12 * p.y, p.y) * float2(70.0, 3.2);
                    float colonne = hasard(float2(floor(q.x), 4.0));
                    float goutte = fract(q.y - t * (3.0 + 2.0 * colonne) + colonne * 9.0);
                    c += 0.16 * vie.c.z * step(0.55, colonne) * smoothstep(0.75, 1.0, goutte) * smoothstep(0.5, 0.1, abs(fract(q.x) - 0.5));
                }
            }
            total += v.style.x * c;
        }
        if (v.style.y > 0.003) {
            float2 uv = p / float2(forme, 1.0) / 1.035 + 0.5 + f * (0.0022 + 0.05 * cote) - 0.6 * pas;
            float3 c = flou(image, uv, 0.05 + 0.04 * cote, grain) * 0.6;
            if (vivante) {
                c = mix(c, image.sample(miroir, uv, level(6.0)).rgb * 0.9 + 0.05, min(0.6, 0.55 * volute(voile, p, t) * vie.a.x));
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
            float3 c = flou(image, q + 0.5, 0.2, grain);
            float gris = dot(c, float3(0.2126, 0.7152, 0.0722));
            c = max(float3(0.0), mix(float3(gris), c, 1.35)) * (0.74 + 0.16 * bas);
            total += v.style.z * c;
        }
        return { total, sujet };
    }

    // La scène, sans l'heure ; le sujet est gardé à part.
    fragment float4 vivante(Point point [[stage_in]], constant Valeurs &v [[buffer(0)]],
                            texture2d<float> avant [[texture(0)]], texture2d<float> apres [[texture(1)]],
                            texture2d<float> masqueAvant [[texture(2)]], texture2d<float> masqueApres [[texture(3)]],
                            texture2d<float> voile [[texture(4)]],
                            texture2d<float> fondAvant [[texture(5)]], texture2d<float> fondApres [[texture(6)]],
                            texture2d<float> zonesAvant [[texture(7)]], texture2d<float> zonesApres [[texture(8)]]) {
        float2 pixel = point.position.xy;
        float2 p = (pixel - 0.5 * v.size.xy) / v.size.y;
        float grain = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853;
        Vue vue = scene(voile, apres, masqueApres, fondApres, zonesApres, v.extra.w, v.motion.z, v.apres, p, v, grain);
        if (v.style.w < 0.999) {
            Vue ancienne = scene(voile, avant, masqueAvant, fondAvant, zonesAvant, v.extra.z, v.motion.y, v.avant, p, v, grain);
            vue.couleur = mix(ancienne.couleur, vue.couleur, v.style.w);
            vue.sujet = mix(ancienne.sujet, vue.sujet, v.style.w);
        }
        return float4(vue.couleur, vue.sujet);
    }

    fragment float4 ambiance(Point point [[stage_in]], constant Valeurs &v [[buffer(0)]],
                             texture2d<float> toile [[texture(0)]], texture2d<float> heure [[texture(1)]]) {
        float2 pixel = point.position.xy;
        float2 p = (pixel - 0.5 * v.size.xy) / v.size.y;
        float grain = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853;
        float4 vue = toile.sample(tendu, pixel / v.size.xy);
        float3 c = vue.rgb;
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
            float3 blanc = mix(float3(1.0), c, 0.1);
            c = mix(c, blanc, chiffres.a * place * 0.94);
        }
        // Un grain invisible, contre les bandes dans les dégradés.
        c += (grain / 6.2831853 - 0.5) / 255.0;
        return float4(c, 1.0);
    }
    """
}
