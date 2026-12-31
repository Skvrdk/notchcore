import Metal
import simd

/// The beam of an oscilloscope in XY mode: the left channel moves it sideways, the right one up and down.
/// Mono is a diagonal, wide stereo a tangle of threads. Where the beam is slow it is white-hot, where it is fast it is faint.
final class Beam {
    /// How thick the beam is in points.
    private static let thick: Float = 0.9
    /// Samples before the first point and after the last one that the curve between samples needs, pieces between two samples, and places where the color is set.
    static let lead = 3, tail = 4, most = 8192, parts = 16
    private static let pieces = 4

    private struct Look { var size: SIMD2<Float>, reach: SIMD2<Float>, thick: Float, energy: Float, count: Int32, twist = SIMD4<Float>(1, 0, 0, 1) }

    private let trace: MTLRenderPipelineState, fade: MTLRenderPipelineState, show: MTLRenderPipelineState
    private let glass: Glass, buffers: [MTLBuffer]
    private var frame = 0

    init?(_ gpu: MTLDevice?) {
        guard let gpu, let library = try? gpu.makeLibrary(source: Glass.shader + Self.shader, options: nil) else { return nil }
        guard let trace = Glass.pipeline(library, "beam", "light", .rgba16Float, (.one, .one)), let fade = Glass.pipeline(library, "whole", "nothing", .rgba16Float, (.zero, .blendAlpha)),
              let show = Glass.pipeline(library, "whole", "screen", .bgra8Unorm) else { return nil }
        // One more than the drawables there can be on their way to the screen.
        let buffers = (0..<4).compactMap { _ in gpu.makeBuffer(length: MemoryLayout<SIMD2<Float>>.stride * (Self.most + Self.lead + Self.tail), options: .storageModeShared) }
        guard buffers.count == 4 else { return nil }
        (self.trace, self.fade, self.show, self.buffers, glass) = (trace, fade, show, buffers, Glass(gpu))
    }

    /// Fades what is on the glass and draws the new samples over it. `points` has `lead` and `tail` more than are drawn, `colors` are `parts` + 1.
    /// `energy` is how much light one sample leaves, `reach` how far full scale is from the middle in points.
    /// `doubles` is how bright two turned copies in other colors are, `apart` how far a kick has just thrown them.
    func draw(_ points: [SIMD2<Float>], _ colors: [SIMD3<Float>], doubles: Float = 0, apart: Float = 0, energy: Float, reach: SIMD2<Float>, pass: Float, into target: MTLTexture, _ commands: MTLCommandBuffer) {
        let empty = glass.fit(target.width, target.height)
        guard let sheet = glass.sheet, colors.count == Self.parts + 1 else { return }
        let count = min(points.count - Self.lead - Self.tail, Self.most), buffer = buffers[frame % 4], sharp = Float(Glass.sharp)
        Glass.paint(commands, sheet, empty ? .clear : .load) { encoder in
            encoder.setRenderPipelineState(fade)
            encoder.setBlendColor(red: 0, green: 0, blue: 0, alpha: exp(-pass / 0.045))
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            guard count > 0 else { return }
            points.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: MemoryLayout<SIMD2<Float>>.stride * (count + Self.lead + Self.tail)) }
            var look = Look(size: SIMD2(Float(target.width), Float(target.height)), reach: reach * sharp, thick: Self.thick * sharp, energy: energy * sharp * sharp / Float(Self.pieces), count: Int32(count * Self.pieces))
            encoder.setRenderPipelineState(trace)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&look, length: MemoryLayout<Look>.stride, index: 1)
            encoder.setVertexBytes(colors, length: MemoryLayout<SIMD3<Float>>.stride * colors.count, index: 2)
            encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count * Self.pieces)
            guard doubles > 0 else { return }
            look.energy *= doubles * 0.8
            for (turn, wide, hue) in [(0.16 + 0.5 * apart, Float(1), Float(2.1)), (-0.16 - 0.5 * apart, -0.92, -2.1)] {
                look.twist = SIMD4(cos(turn) * wide, sin(turn), -sin(turn) * wide, cos(turn))
                encoder.setVertexBytes(&look, length: MemoryLayout<Look>.stride, index: 1)
                encoder.setVertexBytes(colors.map { FrameLayers.turned($0 * 255, hue) / 255 }, length: MemoryLayout<SIMD3<Float>>.stride * colors.count, index: 2)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count * Self.pieces)
            }
        }
        glass.finish(commands, show, into: target)
        frame += 1
    }

    private static let shader = """
    struct Look { float2 size, reach; float thick, energy; int count; float4 twist; };
    struct Spot { float4 at [[position]]; float2 place; float length [[flat]]; float3 color [[flat]]; };

    // The true curve between the samples: straight lines would turn the treble into spikes.
    static float2 point(const device float2 *samples, int step) {
        int whole = step / \(pieces);
        float part = float(step % \(pieces)) / \(pieces);
        if (part == 0) return samples[whole + \(lead)];
        float2 sum = 0;
        float all = 0;
        for (int i = -\(lead); i <= \(tail); i++) {
            float x = (part - i) * M_PI_F, weight = sin(x) / x * (0.5 + 0.5 * cos(x / 4.5));
            sum += samples[whole + \(lead) + i] * weight;
            all += weight;
        }
        return clamp(sum / all, -1.0, 1.0);
    }

    vertex Spot beam(uint corner [[vertex_id]], uint step [[instance_id]], const device float2 *samples [[buffer(0)]], constant Look &look [[buffer(1)]], constant float3 *colors [[buffer(2)]]) {
        float2x2 twist = float2x2(look.twist.xy, look.twist.zw);
        float2 a = clamp(twist * point(samples, step), -1.0, 1.0) * look.reach, b = clamp(twist * point(samples, step + 1), -1.0, 1.0) * look.reach, way = b - a;
        float length = metal::length(way), edge = look.thick * 3.2;
        float2 along = length > 0.001 ? way / length : float2(1, 0), side = float2(-along.y, along.x);
        float2 place = float2(corner & 1 ? length + edge : -edge, corner & 2 ? edge : -edge);
        float shade = float(step) / look.count * \(parts);
        Spot spot;
        spot.at = float4((a + along * place.x + side * place.y) / look.size * 2, 0, 1);
        spot.place = place;
        spot.length = length;
        spot.color = mix(colors[int(shade)], colors[int(shade) + 1], fract(shade)) * look.energy;
        return spot;
    }

    static float bell(float x) { return exp(-x * x / 2) * 0.39894; }
    static float upto(float x) { // the bell's area up to x
        float t = abs(x) * 0.70711, r = 1 + (0.278393 + (0.230389 + 0.078108 * t * t) * t) * t;
        r *= r;
        return x < 0 ? 0.5 / (r * r) : 1 - 0.5 / (r * r);
    }

    // The light of a sample is shared by all the way the beam went: the longer, the fainter.
    fragment half4 light(Spot spot [[stage_in]], constant Look &look [[buffer(1)]]) {
        float x = spot.place.x / look.thick, length = spot.length / look.thick;
        float along = length < 0.3 ? bell(x - length / 2) : (upto(x) - upto(x - length)) / length;
        return half4(half3(spot.color * along * bell(spot.place.y / look.thick) / (look.thick * look.thick)), 1);
    }

    fragment half4 nothing(Page page [[stage_in]]) { return 0; }

    static float3 soft(float3 light, float much) { return light * pow(max3(light.r, light.g, light.b) + 1e-4, -much); }
    fragment float4 screen(Page page [[stage_in]], texture2d<float> glass [[texture(0)]], texture2d<float> near [[texture(1)]], texture2d<float> far [[texture(2)]]) {
        constexpr sampler smooth(filter::linear);
        // Faint threads stay visible next to the hot line, and a hot dot glows wide instead of growing into a ball.
        float3 light = soft(glass.sample(smooth, page.place).rgb, 0.4) * 1.8 + soft(near.sample(smooth, page.place).rgb, 0.45) * 0.3 + soft(far.sample(smooth, page.place).rgb, 0.25) * 1.5;
        light += dot(light, float3(0.03)); // hot light turns white
        return float4(1 - exp(-light) + grain(page.at.xy), 1);
    }
    """
}
