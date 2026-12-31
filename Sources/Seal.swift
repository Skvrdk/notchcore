import MetalPerformanceShaders
import QuartzCore
import simd

/// Asks once for each time the hardness comes to its top; a new track may ask again at once.
struct Reach {
    /// Below it the track has left its top.
    static let rest: Float = 0.95
    private var track = -1, armed = true
    mutating func new(_ hard: Float, track: Int) -> Bool {
        if hard < Self.rest || track != self.track { armed = true }
        self.track = track
        guard armed, hard >= 0.995 else { return false }
        armed = false
        return true
    }
}

/// The seal that a track draws when its hardness comes to 100 %: two rings with signs, a braided star and an eye. It lives five seconds, or as long as the track stays at its top.
final class Seal {
    /// How long it has been there, and how far it has fallen apart.
    struct Life {
        private(set) var age: Float = 0, fall: Float = 1
        private var again = false
        var on: Bool { fall < 1 }
        /// One that is still falling apart comes anew after that.
        mutating func start() { if on { again = fall > 0 } else { (age, fall, again) = (0, 0, false) } }
        /// Without music it goes at once and faster; otherwise after its five seconds, unless the track is still at its top.
        mutating func step(_ pass: Float, live: Bool, top: Bool) {
            age += pass
            if on, live, top, fall > 0, fall < 0.6 { (fall, again) = (max(fall - pass / 0.6, 0), false); return } // it is needed after all
            if on, fall > 0 || !live || age > 4.5 && !top { fall = min(fall + pass / (live ? 1.8 : 0.7), 1) }
            if !on, again { start() }
        }
    }
    /// Half of the picture's side, when the inner ring's radius is `ring`.
    private static let half: CGFloat = 380, ring: CGFloat = 268, parts = 6
    /// The picture's side in the ring's radii.
    static let side = 2 * half / ring

    private struct Look {
        var time: SIMD4<Float>, turn: SIMD4<Float>
        var colors: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    }
    let layer = CAMetalLayer()
    private let show: MTLRenderPipelineState
    /// The drawn parts and their glow; they take a moment, so they are drawn aside.
    private var art: [MTLTexture] = []
    /// `turn` is the outer ring's angle.
    private var life = Life(), beat: Float = 0, hop: Float = 0, lift: Float = 0, turn: Float = 0, speed: Float = 1.1
    var on: Bool { life.on }
    /// It is there and not falling apart.
    var whole: Bool { life.on && life.fall == 0 }

    /// Nobody sees it any more: it must not wait, half fallen apart, for the next music.
    func end() { life = Life(); layer.isHidden = true }

    init?(_ gpu: MTLDevice?) {
        guard let gpu, let library = try? gpu.makeLibrary(source: Glass.shader + Self.shader, options: nil), let show = Glass.pipeline(library, "whole", "seal", .bgra8Unorm) else { return nil }
        self.show = show
        (layer.device, layer.pixelFormat, layer.isOpaque, layer.isHidden) = (gpu, .bgra8Unorm, false, true)
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let art = Self.engrave(gpu)
            DispatchQueue.main.async { self?.art = art }
        }
    }

    func start() { if !art.isEmpty { life.start() } }

    /// The rings turn with the track: at 100 beats a minute once in eight seconds, at 170 in three.
    static func speed(_ tempo: Float) -> Float { let x = (tempo > 0 ? tempo : 120) / 120; return 1.1 * x * x }

    /// `spin` makes the rings faster than the track alone; above three they would only flicker. `jolt` is the kick's strength and a number that changes twenty times a second.
    func draw(_ colors: [SIMD3<Float>], live: Bool, top: Bool, tempo: Float, spin: Float, jolt: SIMD2<Float>, pass: Float) {
        life.step(pass, live: live, top: top)
        speed += (min(Self.speed(tempo) * spin, 3) - speed) * (1 - exp(-pass / 0.4))
        turn += speed * pass
        if layer.isHidden == on { CATransaction.begin(); CATransaction.setDisableActions(true); layer.isHidden = !on; CATransaction.commit() }
        guard on, colors.count == 256, let queue = MetersView.queue, let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }
        beat = max(jolt.x, beat * exp(-pass / 0.12))
        // The flowers hang on a spring: a kick throws them up, and they bounce once or twice before they rest.
        let step = min(pass, 1 / 30)
        lift += ((beat - hop) * 420 - lift * 13) * step
        hop += lift * step
        func color(_ i: Int) -> SIMD4<Float> { let c = colors[80 + i * 35] / 255; return SIMD4(c / max(c.max(), 0.01), 1) }
        var look = Look(time: SIMD4(life.age, beat, Float(Int(life.age * 20) % 1000), life.fall), turn: SIMD4(turn, hop, 0, 0), colors: (color(0), color(1), color(2), color(3), color(4), color(5)))
        Glass.paint(commands, drawable.texture, .dontCare) { encoder in
            encoder.setRenderPipelineState(show)
            encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
            for (i, texture) in art.enumerated() { encoder.setFragmentTexture(texture, index: i) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        commands.present(drawable)
        commands.commit()
    }

    // MARK: The drawing

    private static func luck(_ x: Double) -> CGFloat { let v = sin(x * 127.1 + 311.7) * 43758.5453; return v - v.rounded(.down) }

    private static func engrave(_ gpu: MTLDevice) -> [MTLTexture] {
        let size = 1792, soft = size / 4
        func sheet(_ side: Int) -> MTLTexture? {
            let all = MTLTextureDescriptor()
            (all.textureType, all.pixelFormat, all.width, all.height, all.arrayLength, all.usage, all.storageMode) = (.type2DArray, .r8Unorm, side, side, parts, [.shaderRead, .shaderWrite], .shared)
            return gpu.makeTexture(descriptor: all)
        }
        guard let sharp = sheet(size), let glow = sheet(soft), let commands = MetersView.queue?.makeCommandBuffer() else { return [] }
        let blur = MPSImageGaussianBlur(device: gpu, sigma: 7)
        blur.edgeMode = .zero
        for part in 0..<parts {
            for (texture, side) in [(sharp, size), (glow, soft)] {
                guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
                let k = CGFloat(side) / (2 * half)
                c.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
                c.scaleBy(x: k, y: -k) // y goes down, as in the texture
                c.setLineCap(.round)
                c.setLineJoin(.round)
                Self.part(part, c)
                texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, slice: part, withBytes: c.data!, bytesPerRow: side, bytesPerImage: 0)
            }
            if var view = glow.makeTextureView(pixelFormat: .r8Unorm, textureType: .type2D, levels: 0..<1, slices: part..<part + 1) { blur.encode(commandBuffer: commands, inPlaceTexture: &view, fallbackCopyAllocator: { _, commands, source in
                let all = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat, width: source.width, height: source.height, mipmapped: false)
                all.usage = [.shaderRead, .shaderWrite]
                return commands.device.makeTexture(descriptor: all)!
            }) }
        }
        commands.commit()
        commands.waitUntilCompleted()
        return [sharp, glow]
    }

    private static func part(_ part: Int, _ c: CGContext) {
        let turn = 2 * CGFloat.pi, R = ring
        func spot(_ r: CGFloat, _ t: CGFloat) -> CGPoint { CGPoint(x: r * cos(t), y: r * sin(t)) }
        func pen(_ width: CGFloat, _ light: CGFloat) { c.setLineWidth(width); c.setStrokeColor(gray: light, alpha: 1); c.setFillColor(gray: light, alpha: 1) }
        func line(_ points: CGPoint...) { c.addLines(between: points); c.strokePath() }
        func round(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ from: CGFloat = 0, _ to: CGFloat = 2 * .pi) { c.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: from, endAngle: to, clockwise: false); c.strokePath() }
        func at(_ r: CGFloat, _ t: CGFloat, _ body: () -> Void) { c.saveGState(); c.translateBy(x: r * cos(t), y: r * sin(t)); c.rotate(by: t + .pi / 2); body(); c.restoreGState() }
        /// A made-up sign: a stem with three twigs, some with a ring.
        func sign(_ seed: Double, _ z: CGFloat) {
            let stem = ((luck(seed) * 3).rounded(.down) - 1) * z * 0.3
            line(CGPoint(x: stem, y: -z), CGPoint(x: stem, y: z))
            for k in 0..<3 {
                let x = ((luck(seed * 9 + Double(k)) * 3).rounded(.down) - 1) * z * 0.55
                func y(_ k: Int) -> CGFloat { ((luck(seed * 17 + Double(k * 3)) * 4).rounded(.down) - 1.5) * z * 0.62 }
                line(CGPoint(x: stem, y: y(k)), CGPoint(x: x == 0 ? z * 0.5 : x, y: y(k + 5)))
            }
            if luck(seed + 3) > 0.55 { round(stem == 0 ? z * 0.45 : -stem, z * (luck(seed + 4) > 0.5 ? 0.7 : -0.7), z * 0.2) }
        }
        let tips = (0..<5).map { spot(R * 0.86, .pi / 2 + CGFloat($0) * turn / 5) }
        switch part {
        case 0: // the rings and the signs between them
            for (r, width, light) in [(1.0, 3.5, 1.0), (1.035, 1.2, 0.6), (1.2, 1.2, 0.6), (1.235, 3.5, 1)] as [(CGFloat, CGFloat, CGFloat)] { pen(width, light); round(0, 0, R * r) }
            pen(1.3, 0.65)
            for i in 0..<180 where i % 15 != 0 { let t = CGFloat(i) / 180 * turn; line(spot(R * 1.235, t), spot(R * (i % 5 == 0 ? 1.274 : 1.26), t)) }
            for i in 0..<44 {
                at(R * 1.118, CGFloat(i) / 44 * turn - .pi / 2) {
                    pen(2, 0.92)
                    guard i % 11 == 0 else { return sign(Double(i + 3), 11) }
                    c.rotate(by: .pi / 4)
                    c.stroke(CGRect(x: -7, y: -7, width: 14, height: 14))
                    c.stroke(CGRect(x: -3, y: -3, width: 6, height: 6))
                }
            }
            for i in 0..<12 {
                at(R * 1.27, CGFloat(i) / 12 * turn - .pi / 2) { // thorns
                    pen(1, 0.85)
                    c.move(to: CGPoint(x: -7, y: 6))
                    c.addQuadCurve(to: CGPoint(x: 0, y: -22), control: CGPoint(x: -1, y: 0))
                    c.addQuadCurve(to: CGPoint(x: 7, y: 6), control: CGPoint(x: 1, y: 0))
                    c.fillPath()
                }
            }
        case 1:
            for i in 0..<90 { let p = spot(R * 0.945, CGFloat(i) / 90 * turn), z: CGFloat = i % 6 == 0 ? 3.4 : 1.5; pen(1, 0.7); c.fillEllipse(in: CGRect(x: p.x - z, y: p.y - z, width: 2 * z, height: 2 * z)) }
        case 2: // each band goes over one of the others and under the next
            let long = R * 0.86 * 1.902, cut = 29 / long, gap = 14.5 / long
            for i in 0..<5 {
                let p = tips[i], q = tips[(i + 2) % 5], d = CGPoint(x: (q.x - p.x) / long, y: (q.y - p.y) / long)
                func on(_ t: CGFloat, _ off: CGFloat) -> CGPoint { CGPoint(x: p.x + d.x * t * long - d.y * off, y: p.y + d.y * t * long + d.x * off) }
                for (from, to) in [(cut, 0.618 - gap), (0.618 + gap, 1 - cut)] {
                    for off in [-9, 9] as [CGFloat] { pen(3.2, 1); line(on(from, off), on(to, off)) }
                    for off in [-4, 4] as [CGFloat] { pen(1.2, 0.6); line(on(from, off), on(to, off)) }
                }
                for k in 1..<30 {
                    let t = CGFloat(k) / 30, z: CGFloat = k % 3 == 0 ? 4 : 2, m = on(t, 0)
                    guard t > cut, t < 1 - cut, abs(t - 0.618) > gap else { continue }
                    c.saveGState()
                    c.translateBy(x: m.x, y: m.y)
                    c.rotate(by: atan2(d.y, d.x) + .pi / 4)
                    pen(1, 0.8)
                    c.fill(CGRect(x: -z / 2, y: -z / 2, width: z, height: z))
                    c.restoreGState()
                }
            }
        case 3: // the planets at the points and the scrolls between the rays
            for i in 0..<5 {
                c.saveGState()
                c.translateBy(x: tips[i].x, y: tips[i].y)
                pen(3, 1); round(0, 0, 28)
                pen(1, 0.7); round(0, 0, 23)
                pen(2.2, 1)
                let z: CGFloat = 14
                switch i {
                case 0: round(0, 0, z * 0.6); round(0, 0, z * 0.1); for k in 0..<8 { line(spot(z * 0.75, CGFloat(k) * turn / 8), spot(z, CGFloat(k) * turn / 8)) }
                case 1: round(0, 0, z * 0.8, 0.7, turn - 0.7); round(z * 0.28, 0, z * 0.62, 0.95, turn - 0.95)
                case 2: round(0, -z * 0.15, z * 0.42); round(0, -z * 0.95, z * 0.4, 0.3, .pi - 0.3); line(CGPoint(x: 0, y: z * 0.27), CGPoint(x: 0, y: z)); line(CGPoint(x: -z * 0.35, y: z * 0.65), CGPoint(x: z * 0.35, y: z * 0.65))
                case 3: round(-z * 0.15, z * 0.2, z * 0.55); line(CGPoint(x: z * 0.25, y: -z * 0.2), CGPoint(x: z * 0.8, y: -z * 0.75)); line(CGPoint(x: z * 0.3, y: -z * 0.78), CGPoint(x: z * 0.82, y: -z * 0.78), CGPoint(x: z * 0.82, y: -z * 0.25))
                default: line(CGPoint(x: -z * 0.35, y: -z * 0.95), CGPoint(x: -z * 0.35, y: z * 0.6)); line(CGPoint(x: -z * 0.75, y: -z * 0.6), CGPoint(x: z * 0.1, y: -z * 0.6)); round(0, z * 0.1, z * 0.38, -2.6, 0.9); line(CGPoint(x: z * 0.24, y: z * 0.4), CGPoint(x: -z * 0.05, y: z * 0.75), CGPoint(x: z * 0.4, y: z * 0.95))
                }
                c.restoreGState()
                at(R * 0.62, .pi / 2 + (CGFloat(i) + 0.5) * turn / 5) {
                    pen(1.5, 0.75)
                    for e in [-1, 1] as [CGFloat] {
                        c.move(to: CGPoint(x: 0, y: 40))
                        c.addCurve(to: CGPoint(x: e * 44, y: -12), control1: CGPoint(x: e * 8, y: 14), control2: CGPoint(x: e * 48, y: 16))
                        c.addCurve(to: CGPoint(x: e * 24, y: -8), control1: CGPoint(x: e * 40, y: -30), control2: CGPoint(x: e * 18, y: -22))
                        c.addCurve(to: CGPoint(x: e * 32, y: -12), control1: CGPoint(x: e * 27, y: -1), control2: CGPoint(x: e * 35, y: -5))
                        c.move(to: CGPoint(x: 0, y: 20))
                        c.addCurve(to: CGPoint(x: 0, y: -44), control1: CGPoint(x: e * 4, y: 0), control2: CGPoint(x: e * 16, y: -14))
                        c.strokePath()
                    }
                }
            }
        case 4:
            pen(2.4, 1); round(0, 0, R * 0.265)
            pen(1, 0.6); round(0, 0, R * 0.24)
            pen(1.3, 0.7)
            for i in 0..<10 { line(spot(R * 0.24, CGFloat(i) * turn / 10), spot(R * 0.24, CGFloat(i + 3) * turn / 10)) }
        default: // the eye; it opens with the kicks
            pen(2.4, 1)
            c.move(to: CGPoint(x: -34, y: 0))
            c.addQuadCurve(to: CGPoint(x: 34, y: 0), control: CGPoint(x: 0, y: -36))
            c.addQuadCurve(to: CGPoint(x: -34, y: 0), control: CGPoint(x: 0, y: 36))
            c.strokePath()
            round(0, 0, 13.5)
            c.fillEllipse(in: CGRect(x: -3.5, y: -11, width: 7, height: 22))
            pen(1.4, 0.8)
            for i in -3...3 { let x = CGFloat(i); line(CGPoint(x: x * 9, y: -23), CGPoint(x: x * 11, y: -34 + abs(x) * 2)) }
        }
    }

    private static let shader = """
    struct Look { float4 time, turn, colors[6]; };
    constexpr sampler flat(filter::linear, address::clamp_to_zero);
    static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
    static float cloud(float2 p) {
        float2 i = floor(p), f = smoothstep(0.0, 1.0, fract(p));
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }
    static float2 spin(float2 p, float a) { float c = cos(a), s = sin(a); return float2(p.x * c + p.y * s, p.y * c - p.x * s); }

    // The five flowers between the rays hop outwards with the kicks and stretch a little on the way. The signs beside them stay.
    static float2 flowers(float2 p, float hop) {
        float leaf = 2 * M_PI_F / 5, a = atan2(p.y, p.x) - 0.7 * M_PI_F, n = round(a / leaf), off = a - n * leaf, r = length(p);
        float move = smoothstep(0.5, 0.42, abs(off)) * smoothstep(98.0, 112.0, r) * smoothstep(248.0, 240.0, r), axis = n * leaf + 0.7 * M_PI_F;
        float2 q = float2(r * sin(off), r * cos(off) - 126);
        q.y -= move * 24 * hop;
        q /= 1 + move * hop * float2(-0.08, 0.1);
        return float2(cos(axis), sin(axis)) * (q.y + 126) + float2(-sin(axis), cos(axis)) * q.x;
    }

    // The lines and, if `soft`, their glow at a place. Each part fills a ring of its own; `rim` is how far its glow goes beyond it. Elsewhere there is nothing to look up.
    template <bool soft> static float2 lines(float2 p, float time, float turn, float beat, float hop, texture2d_array<float> sharp, texture2d_array<float> glow) {
        float2 all = 0;
        // Two pens lead the rings from the top down both sides; the ink comes up softly behind them, the signs last.
        float pens = smoothstep(0.0, 1.5, time) * 1.45, around = abs(atan2(p.x, -p.y)) / M_PI_F, core = smoothstep(1.1, 2.0, time);
        float2 star = spin(p, (1 - smoothstep(0.0, 1.9, time)) * -0.7);
        float far = length(p), rim = soft ? 52 : 4;
        const float low[] = { 266, 249, 62, 126, 0, 0 }, high[] = { 366, 257, 240, 262, 74, 52 };
        for (int i = 0; i < \(parts); i++) {
            // The flowers hop by 24, the inner circle and the eye grow while they are drawn.
            float reach = i < 4 ? far : far / max(core, 0.01) / (i == 5 ? 1.1 : 1.0), more = rim + (i == 3 ? 30 * abs(hop) : 0);
            if (reach < low[i] - more || reach > high[i] + more) continue;
            float2 at = p;
            float open = 1;
            if (i == 0) {
                at = spin(p, turn);
                float r = length(p) / \(Double(ring)), late = pens - around - 0.12 * smoothstep(1.045, 1.06, r) * smoothstep(1.19, 1.175, r);
                open = smoothstep(0.0, 0.3, late) + 1.6 * smoothstep(0.0, 0.012, late) * exp(-max(late, 0.0) * 28);
            }
            if (i == 1) { at = spin(p, turn * -1.3); open = smoothstep(0.0, 0.35, pens - around - 0.1); }
            if (i == 2) { // five strokes of the beam, one after another
                at = star;
                open = 0;
                float drawn = smoothstep(0.35, 1.8, time) * 1.7;
                for (int k = 0; k < 5; k++) {
                    float a = M_PI_F / 2 + k * 2 * M_PI_F / 5, b = a + 4 * M_PI_F / 5;
                    float2 from = float2(cos(a), sin(a)) * \(Double(ring) * 0.86), way = float2(cos(b), sin(b)) * \(Double(ring) * 0.86) - from;
                    float far = length(way), along = dot(star - from, way) / (far * far), off = abs(dot(star - from, float2(-way.y, way.x)) / far);
                    open = max(open, smoothstep(0.0, 0.14, drawn - k * 0.12 - along) * smoothstep(17.0 + 13.0 * smoothstep(1.6, 2.2, time), 13.0, off));
                }
            }
            if (i == 3) { at = flowers(star, hop); open = smoothstep(0.0, 1.0, (time - 1.0 - 0.3 * fract(atan2(star.x, star.y) / (2 * M_PI_F) + 1)) / 0.7); }
            if (i == 4) { at = spin(p, turn * -1.6) / max(core, 0.01); open = core; }
            if (i == 5) { at = p / max(core, 0.01) / float2(1, 0.6 + 0.5 * beat); open = core; }
            if (open <= 0) continue;
            float2 place = at / \(Double(2 * half)) + 0.5;
            all += open * float2(sharp.sample(flat, place, i, level(0)).r, soft ? glow.sample(flat, place, i, level(0)).r : 0);
        }
        return all;
    }

    fragment float4 seal(Page page [[stage_in]], constant Look &look [[buffer(0)]], texture2d_array<float> sharp [[texture(0)]], texture2d_array<float> glow [[texture(1)]]) {
        // Kicks only stir it while it is being drawn.
        float time = look.time.x, beat = look.time.y * (0.25 + 0.75 * smoothstep(1.7, 2.3, time)) * (1 - smoothstep(0.0, 0.25, look.time.w)), deal = look.time.z, end = look.time.w;
        float2 p = (page.place - 0.5) * \(Double(2 * half));
        // At the end it crumbles, one place after another: small grains drift apart and go out.
        float2 grain = floor(p / 4);
        float gone = end > 0 ? smoothstep(0.0, 0.42, end * 1.42 - 0.75 * cloud(p / 85) - 0.25 * hash(grain)) : 0;
        if (gone > 0) p += (float2(hash(grain + 3), hash(grain + 11)) - float2(0.5, 0.8)) * 70 * gone * gone;
        // Kicks tear some of its rows aside.
        float row = floor(p.y / 8), tear = max(beat - 0.45, 0.0) * 80;
        if (tear > 0 && hash(float2(row, deal)) > 0.72) p.x += (hash(float2(row * 3, deal)) - 0.5) * tear;
        float left = 1 - gone;
        p /= 1 + 0.035 * beat + (1 - smoothstep(0.0, 1.6, time)) * 0.04;
        float turn = fract(atan2(p.y, p.x) / (2 * M_PI_F) + time * 0.06 + length(p) / 900), hue = min(abs(turn * 2 - 1), 0.999) * 5;
        float3 color = mix(look.colors[int(hue)], look.colors[int(hue) + 1], fract(hue)).rgb;
        float hop = look.turn.y * smoothstep(1.7, 2.3, time) * (1 - smoothstep(0.0, 0.25, end));
        float2 now = gone < 1 ? lines<true>(p, time, look.turn.x, beat, hop, sharp, glow) : 0;
        float3 light = color * now.x + float3(0.55) * smoothstep(0.75, 1.0, now.x) + color * now.y * (1.1 + 0.7 * beat);
        if (beat > 0.12 && gone < 1) {
            light += color.gbr * lines<false>(p + float2(11 * beat, 0), time, look.turn.x, beat, hop, sharp, glow).x * 0.6 * beat;
            light += color.brg * lines<false>(p - float2(11 * beat, 0), time, look.turn.x, beat, hop, sharp, glow).x * 0.6 * beat;
        }
        light = min(light * left, 1.0);
        // At this point the oscilloscope fills the screen: a shadow follows the lines as they are drawn, and only the finished seal dims what is inside, a little.
        float dark = max(0.8 * smoothstep(0.02, 0.22, now.y) * left, 0.35 * smoothstep(345.0, 325.0, length(p)) * smoothstep(1.6, 2.8, time) * (1 - end));
        return float4(light, max(dark, max(light.r, max(light.g, light.b)) * 0.9));
    }
    """
}
