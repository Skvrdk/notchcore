import MetalKit
import SwiftUI

/// The light at the edges as flames, waves and the rest of `EdgeLook`. One shader draws them all from how far a point is from the edge.
struct FireLayers: NSViewRepresentable {
    let island: Island
    let kind: EdgeLook
    /// The island's middle may be off the screen's middle, by `shift`.
    let bay: CGSize, shift: CGFloat, corner: CGFloat, colors: [NSColor], lap: Double, width: CGFloat
    /// Real fire: the first three colors go from the tips to the edge instead of running around the screen.
    var burns: Bool { kind == .fire && colors == glowColors(style: "fire", own: nil) }
    /// How strongly it jumps to music, from 0 (not at all) to 1.
    let force: Double

    /// Length of the longest tongues or the highest waves at rest and at the top of a jump.
    var rest: CGFloat { kind == .hole ? min(width * 6, 120) : kind == .waves || kind == .comet ? min(width * 4, 110) : width * 3 }
    var top: CGFloat { force > 0 ? min(rest * (1 + 3 * force), max(rest, kind == .fire ? 240 : 150)) : rest }

    /// The same in Swift and in the shader.
    private struct Uniforms {
        var screen = SIMD2<Float>(), bay = SIMD2<Float>(), origin = SIMD2<Float>()
        var corner: Float = 0, reach: Float = 0, room: Float = 0, grain: Float = 0, time: Float = 0, turn: Float = 0, colors: Int32 = 0, burns: Int32 = 0, look: Int32 = 0
        var levels: (Float, Float, Float, Float) = (0, 0, 0, 0), jump: Float = 0, shift: Float = 0
    }

    private static let gpu = MTLCreateSystemDefaultDevice()
    private static let queue = gpu?.makeCommandQueue()
    /// Nil if the Mac cannot draw it; then the smooth light stays.
    static let pipeline: MTLRenderPipelineState? = {
        guard let gpu, let library = try? gpu.makeLibrary(source: shaderText, options: nil) else { return nil }
        let setup = MTLRenderPipelineDescriptor()
        setup.vertexFunction = library.makeFunction(name: "corners")
        setup.fragmentFunction = library.makeFunction(name: "fire")
        setup.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? gpu.makeRenderPipelineState(descriptor: setup)
    }()

    static let shaderText = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float2 screen, bay, origin; float corner, reach, room, grain, time, turn; int colors, burns, look; float levels[4], jump, shift; };

    vertex float4 corners(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }

    // The smaller one, with a soft transition: it rounds the corners, so the flames bend around them without a crease.
    float soft(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k / 4; }

    // From the nearest edge of the screen or the island, in points; k is how widely corners are rounded.
    float away(float2 p, constant Uniforms &u, float k) {
        float edge = soft(soft(p.x, u.screen.x - p.x, k), soft(p.y, u.screen.y - p.y, k), k);
        if (u.bay.x <= 0) return edge;
        float2 q = abs(p - float2(u.screen.x / 2 + u.shift, 0)) - float2(u.bay.x / 2, u.bay.y) + u.corner;
        return soft(edge, length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - u.corner, k);
    }

    float random(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
    float noise(float3 p) {
        float3 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
        #define R(x, y, z) random(i + float3(x, y, z))
        return mix(mix(mix(R(0,0,0), R(1,0,0), f.x), mix(R(0,1,0), R(1,1,0), f.x), f.y),
                   mix(mix(R(0,0,1), R(1,0,1), f.x), mix(R(0,1,1), R(1,1,1), f.x), f.y), f.z);
    }

    float4 around(float2 p, constant Uniforms &u, constant float4 *colors) {
        float2 c = p - u.screen / 2 + 0.01; // never exactly zero: atan2 loses the sign there and picks the opposite color
        float spot = fract(atan2(c.x * u.screen.y / u.screen.x, -c.y) / 6.2831853 - u.turn) * (u.colors - 1);
        return mix(colors[int(spot)], colors[int(spot) + 1], fract(spot));
    }

    // Hardly grows within the light's reach of a corner: there a wave keeps its height and bends around.
    float2 way(float2 v, constant Uniforms &u) { return v * v * v / (v * v + 4 * u.room * u.room); }

    // A soft glow that swells and sinks in long waves, rolling clockwise.
    float4 sea(float2 p, constant Uniforms &u, constant float4 *colors) {
        float d = max(away(p, u, 28 + u.reach * 0.4), 0.0);
        if (d > u.reach) return 0;
        // The way along the edge, clockwise from the top left corner. Whole numbers of crests, so the circle closes.
        float2 middle = u.screen / 2, far = p - middle, near = max(middle - abs(far), 0.0); // near: to the closest side and to the top or bottom
        float2 part = way(near, u) * (1 - smoothstep(0.45, 1.0, near.yx / middle.yx)), most = way(middle, u);
        float turn = part.x - part.y, whole = 4 * (most.x + most.y);
        float along = far.x < 0 ? (far.y < 0 ? turn : 4 * most.x + 2 * most.y - turn) : (far.y < 0 ? 2 * most.x - turn : 2 * (most.x + most.y) + turn);
        float s = along / whole * 6.2831853, crests = round(whole / (u.grain * 16));
        float swell = 0.42 * sin(s * crests - u.time * 0.9) + 0.33 * sin(s * round(crests * 0.6) - u.time * 0.55 + 2.1) + 0.25 * sin(s * round(crests * 1.6) - u.time * 1.3 + 4.0);
        float depth = d / (u.reach * (0.48 + 0.22 * swell));
        float4 color = around(p, u, colors);
        // No outline anywhere: it fades like a blur, and is gone at the end of its reach.
        float glow = (0.55 * exp(-depth * depth * 1.6) + 0.35 * exp(-depth * 2.2)) * (1 - smoothstep(0.6, 1.0, d / u.reach)) * color.a;
        float grain = (random(float3(p, 1)) - 0.5) / 255; // hides the steps of so long a gradient
        return clamp(float4(color.rgb * glow, glow) + grain * step(0.004, glow), 0.0, 1.0);
    }

    \(EdgeLook.shader)

    fragment float4 fire(float4 at [[position]], constant Uniforms &u [[buffer(0)]], constant float4 *colors [[buffer(1)]]) {
        float2 p = at.xy + u.origin;
        if (u.look == 1) return sea(p, u, colors);
        if (u.look > 1) return other(p, u, colors);
        float d = away(p, u, 28);
        if (d > u.reach) return 0;
        d = max(d, 0.0);
        // Look the noise up near the edge below this point: that draws it out into tongues.
        // The way out turns slowly in the corners, otherwise the tongues there break into scratches.
        float k = max(28.0, u.reach * 1.8);
        float2 out = float2(away(p + float2(1, 0), u, k) - away(p - float2(1, 0), u, k), away(p + float2(0, 1), u, k) - away(p - float2(0, 1), u, k)) / 2;
        float2 root = (p - out * d * 0.7) / u.grain;
        float h = d / u.reach, run = d / u.grain * 0.55 - u.time;
        float n = noise(float3(root, run)) * 0.62 + noise(float3(root * 2.1 + 7, run * 1.7)) * 0.28 + noise(float3(root * 4.3 + 3, run * 2.6)) * 0.1;
        float heat = clamp(n * 2.3 - 0.62, 0.05, 1.15) - h; // tongues
        float glow = smoothstep(0.0, 0.55, heat);
        glow += (1 - glow) * 0.5 * pow(1 - h, 5.0); // and the glow of the fire around them
        float4 color;
        if (u.burns) { // yellow at the edge, red at the tips
            float hot = clamp(heat * 0.95, 0.0, 1.0) * 2;
            color = hot < 1 ? mix(colors[0], colors[1], hot) : mix(colors[1], colors[2], hot - 1);
        } else {
            color = around(p, u, colors);
            color.rgb = mix(color.rgb, float3(1), 0.35 * smoothstep(0.45, 1.1, heat)); // hottest at the edge
        }
        glow *= color.a;
        return float4(color.rgb * glow, glow);
    }
    """

    final class Fire: NSView {
        private let strips = (0..<6).map { _ in CAMetalLayer() }
        private let calm = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        private var link: CADisplayLink?
        private var areas: [CGRect] = [], widest: CGFloat = 0
        /// Loudness of the four bands: as measured, and as shown.
        private var heard: [Float] = [0, 0, 0, 0], levels: [Float] = [0, 0, 0, 0]
        private var moving = 0.0, jump = 0.0, last = 0.0, time = 0.0, turn = 0.0
        var look: FireLayers {
            didSet {
                if oldValue.top != look.top || widest != look.island.widest { needsLayout = true }
                if oldValue.bay != look.bay || oldValue.shift != look.shift || oldValue.corner != look.corner { // stay on the island's outline while it moves
                    moving = CACurrentMediaTime()
                    link?.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 60)
                }
            }
        }

        init(_ look: FireLayers) {
            self.look = look
            super.init(frame: .zero)
            wantsLayer = true
            for strip in strips {
                strip.device = FireLayers.gpu
                strip.pixelFormat = .bgra8Unorm
                strip.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
                strip.isOpaque = false
                strip.contentsScale = 1 // soft enough without Retina detail
                layer?.addSublayer(strip)
            }
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            let link = displayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = calm
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        override func layout() {
            super.layout()
            guard bounds.width > 640 else { return }
            widest = look.island.widest
            areas = lightStrips(in: bounds.size, depth: look.top.rounded(.up), bay: 170, widest: widest) // room for the open island, so nothing is resized while it moves
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (strip, area) in zip(strips, areas) {
                strip.frame = CGRect(x: area.minX, y: bounds.height - area.maxY, width: area.width, height: area.height)
                strip.drawableSize = area.size
            }
            CATransaction.commit()
        }

        func follow(_ sound: [Float]?) { heard = look.force > 0 ? sound ?? [0, 0, 0, 0] : [0, 0, 0, 0] }
        func flare(_ strength: Float) { if look.force > 0 { jump = max(jump, Double(strength)) } }

        @objc private func tick() {
            let now = CACurrentMediaTime(), step = min(now - last, 0.1)
            last = now
            if moving > 0, now - moving > 0.2 {
                moving = 0
                link?.preferredFrameRateRange = calm
            }
            jump *= exp(-step / 0.2)
            for i in 0..<4 { levels[i] += (heard[i] - levels[i]) * Float(1 - exp(-step / (heard[i] > levels[i] ? 0.03 : 0.16))) } // quick to rise, slower to fall
            time += step * (1.1 + 1.5 * jump) // livelier on a beat
            turn = (turn + step / max(look.lap, 1)).truncatingRemainder(dividingBy: 1)
            draw()
        }

        private func draw() {
            guard !areas.isEmpty, !look.island.fullScreen, let pipeline = FireLayers.pipeline,
                  let buffer = FireLayers.queue?.makeCommandBuffer() else { return }
            var uniforms = Uniforms()
            uniforms.screen = SIMD2(Float(bounds.width), Float(bounds.height))
            uniforms.bay = SIMD2(Float(look.bay.width), Float(look.bay.height))
            uniforms.shift = Float(look.shift)
            uniforms.corner = Float(look.corner)
            uniforms.reach = Float(look.rest + (look.top - look.rest) * jump)
            uniforms.room = Float(min(look.top, 90))
            uniforms.grain = Float(12 + look.width * 0.8)
            (uniforms.time, uniforms.turn) = (Float(time), Float(turn))
            let colors = look.colors.compactMap { $0.usingColorSpace(.sRGB) }.map {
                SIMD4(Float($0.redComponent), Float($0.greenComponent), Float($0.blueComponent), Float($0.alphaComponent))
            }
            (uniforms.colors, uniforms.burns, uniforms.look) = (Int32(colors.count), look.burns ? 1 : 0, look.kind.number)
            (uniforms.levels, uniforms.jump) = ((levels[0], levels[1], levels[2], levels[3]), Float(jump))
            for (strip, area) in zip(strips, areas) {
                guard let drawable = strip.nextDrawable() else { continue }
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = drawable.texture
                pass.colorAttachments[0].loadAction = .dontCare // the shader fills every pixel
                pass.colorAttachments[0].storeAction = .store
                guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { continue }
                uniforms.origin = SIMD2(Float(area.minX), Float(area.minY))
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                encoder.setFragmentBytes(colors, length: MemoryLayout<SIMD4<Float>>.stride * colors.count, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                buffer.present(drawable)
            }
            buffer.commit()
        }
    }

    func makeNSView(context: Context) -> Fire {
        let view = Fire(self)
        island.beat = { [weak view] in view?.flare($0) }
        island.levels = { [weak view] in view?.follow($0) }
        return view
    }
    func updateNSView(_ view: Fire, context: Context) { view.look = self }
    static func dismantleNSView(_ view: Fire, coordinator: ()) { view.removeFromSuperview() }
}
