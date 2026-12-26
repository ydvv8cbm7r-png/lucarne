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

    init(pixels: [UInt8], mask: [UInt8]?) {
        self.pixels = pixels
        self.mask = mask
    }

    /// Tout se passe sur le Mac : la pochette n'est envoyée nulle part.
    init?(_ picture: CGImage) {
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
        mask = Self.subject(of: square.image)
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
    private var old: (cover: MTLTexture, mask: MTLTexture?)?
    private var new: (cover: MTLTexture, mask: MTLTexture?)?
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
            pipeline = try device.makeRenderPipelineState(descriptor: plan)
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
        new = (cover, art.mask.flatMap { texture(ClockDepth.layers($0, side: AmbientArt.maskSide), AmbientArt.maskSide, .rg8Unorm, 2, mipmaps: false) })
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
        if mipmaps, let order = queue?.makeCommandBuffer(), let copy = order.makeBlitCommandEncoder() {
            copy.generateMipmaps(for: made)
            copy.endEncoding()
            order.commit()
        }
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
        var motion = SIMD4<Float>.zero
    }

    func step(_ elapsed: Double) {
        let dt = Float(elapsed)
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
        guard let pipeline = pipeline, let new = new, metal.drawableSize.width > 1,
              let target = metal.nextDrawable(), let order = queue?.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let pen = order.makeRenderCommandEncoder(descriptor: pass) else { return }
        var values = Values()
        values.size = SIMD4(Float(target.texture.width), Float(target.texture.height), time, pulse)
        values.style = SIMD4(weights.x, weights.y, weights.z, fade * fade * (3 - 2 * fade))
        values.clock = SIMD4(Float(clockBox.minX), Float(clockBox.minY), Float(clockBox.width), Float(clockBox.height))
        values.extra = SIMD4(clock == nil ? 0 : weights.x, behind, old?.mask == nil ? 0 : 1, new.mask == nil ? 0 : 1)
        values.motion.x = moving ? 1 : 0
        pen.setRenderPipelineState(pipeline)
        pen.setFragmentBytes(&values, length: MemoryLayout<Values>.stride, index: 0)
        // Une place vide ferait échouer le dessin : on y met la pochette, que le calcul ignore.
        pen.setFragmentTexture(old?.cover ?? new.cover, index: 0)
        pen.setFragmentTexture(new.cover, index: 1)
        pen.setFragmentTexture(old?.mask ?? new.cover, index: 2)
        pen.setFragmentTexture(new.mask ?? new.cover, index: 3)
        pen.setFragmentTexture(clock ?? new.cover, index: 4)
        pen.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        pen.endEncoding()
        order.present(target)
        order.commit()
        frames += 1
        if fade >= 1 { old = nil }
    }

    /// Compilé au premier affichage : les outils Apple sans Xcode n'ont pas de compilateur Metal.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Valeurs { float4 size; float4 style; float4 clock; float4 extra; float4 motion; };
    struct Point { float4 position [[position]]; };

    vertex Point plein(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        return { float4(p * 2.0 - 1.0, 0.0, 1.0) };
    }

    // Au-delà de ses bords, la pochette se prolonge en miroir.
    constexpr sampler miroir(filter::linear, mip_filter::linear, address::mirrored_repeat);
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

    struct Vue { float3 couleur; float sujet; };

    Vue scene(texture2d<float> image, texture2d<float> masque, float coupe, float2 p, constant Valeurs &v, float grain) {
        float t = v.size.z, bas = v.size.w, vie = v.motion.x;
        float3 total = float3(0.0);
        float sujet = 0.0;
        float2 f = courant(p, t) * vie;
        float cote = smoothstep(0.34, 0.85, abs(p.x));
        float2 pas = vie * float2(sin(t * 0.31), 0.6 * cos(t * 0.23)) * 0.011;

        if (v.style.x + v.style.y > 0.003) {
            // La pochette occupe toute la hauteur et respire avec les graves.
            float zoom = 1.035 + 0.02 * vie * sin(t * 0.17) + 0.018 * bas;
            float2 uv = p / zoom + 0.5 + f * (0.0022 + 0.05 * cote);
            // Le sujet glisse un peu devant son décor.
            // Le découpage adouci (canal vert) évite un double contour autour de lui.
            float avant = coupe > 0.5 ? masque.sample(net, uv).g : 0.0;
            uv += pas * mix(-0.6, 0.8, avant);
            sujet = coupe > 0.5 ? masque.sample(net, uv).r : 0.0;
            if (v.style.x > 0.003) total += v.style.x * flou(image, uv, 0.085 * cote * cote, grain);
            if (v.style.y > 0.003) total += v.style.y * flou(image, uv, 0.05 + 0.04 * cote, grain) * 0.6;
        }
        if (v.style.z > 0.003) {
            // Ses couleurs seules, qui se mélangent.
            float2 q = p * 0.5 + f * 0.17;
            float tour = t * 0.05 * vie + length(p) * 0.7;
            q = float2x2(cos(tour), sin(tour), -sin(tour), cos(tour)) * q;
            q += courant(q * 1.7 + 3.0, t * 0.8) * 0.12 * vie;
            float3 c = flou(image, q + 0.5, 0.2, grain);
            float gris = dot(c, float3(0.2126, 0.7152, 0.0722));
            c = max(float3(0.0), mix(float3(gris), c, 1.35)) * (0.74 + 0.16 * bas);
            total += v.style.z * c;
        }
        return { total, sujet };
    }

    fragment float4 ambiance(Point point [[stage_in]], constant Valeurs &v [[buffer(0)]],
                             texture2d<float> avant [[texture(0)]], texture2d<float> apres [[texture(1)]],
                             texture2d<float> masqueAvant [[texture(2)]], texture2d<float> masqueApres [[texture(3)]],
                             texture2d<float> heure [[texture(4)]]) {
        float2 pixel = point.position.xy;
        float2 p = (pixel - 0.5 * v.size.xy) / v.size.y;
        float grain = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853;
        Vue vue = scene(apres, masqueApres, v.extra.w, p, v, grain);
        if (v.style.w < 0.999) {
            Vue ancienne = scene(avant, masqueAvant, v.extra.z, p, v, grain);
            vue.couleur = mix(ancienne.couleur, vue.couleur, v.style.w);
            vue.sujet = mix(ancienne.sujet, vue.sujet, v.style.w);
        }
        float3 c = vue.couleur;
        // Les bords s'assombrissent, le bas un peu plus : le lecteur reste lisible.
        float2 coin = p / float2(v.size.x / v.size.y, 1.0);
        c *= 1.0 - 0.42 * smoothstep(0.32, 0.78, length(coin));
        c *= 1.0 - 0.38 * smoothstep(0.12, 0.5, p.y);

        if (v.extra.x > 0.003) {
            c *= 1.0 - 0.2 * v.extra.x * smoothstep(-0.12, -0.5, p.y);
            float2 q = (float2(p.x, p.y + 0.5) - v.clock.xy) / v.clock.zw;
            float4 chiffres = heure.sample(net, q);
            // Le sujet passe devant l'heure.
            float place = v.extra.x * (1.0 - v.extra.y * smoothstep(0.35, 0.65, vue.sujet));
            float3 blanc = mix(float3(1.0), c, 0.1);
            c = mix(c, blanc, chiffres.a * place * 0.94);
        }
        // Un grain invisible, contre les bandes dans les dégradés.
        c += (grain / 6.2831853 - 0.5) / 255.0;
        return float4(c, 1.0);
    }
    """
}
