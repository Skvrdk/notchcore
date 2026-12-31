import Metal
import QuartzCore
import simd

/// What the strip beside the notch does while the wallpaper flies: a reactor that gathers sparks and fires to both sides, or a panel with the speed and the seconds to the drop.
/// The meters fade under it and are back as soon as it has faded. The reactor needs no black behind it, its jets fire over the wallpaper. Both sides are the same, as wide as the narrower one.
final class NotchFlight {
    enum Kind: String { case off, reactor, panel, turns }
    /// The state of the wallpaper's flight in a frame; the strip shows the very same one.
    struct Signal {
        /// How far the space is drawn in before the leap, the flight itself, the way that was flown, time, and how far the sparks have come.
        var gather: Float, flight: Float, far: Float, time: Float, inflow: Float
        /// Kick, bass, and how hard it is pushed right now.
        var beat: Float, bass: Float, push: Float
        /// The flight is over and fades.
        var ending: Bool
        /// Seconds to a drop that is known.
        var ahead: Float?
        var tints: [SIMD4<Float>], bands: [Float], at: Double
    }
    private struct Nose {
        /// The notch's middle, half of its width, its height, and the height of the strip.
        var place: SIMD4<Float>
        /// The strip's length on the left and on the right, and the size of the picture.
        var sides: SIMD4<Float>
        var move: SIMD4<Float>, force: SIMD4<Float>
        /// Sparks, how much of all this is there, how much of the meters it covers, and whether it is the panel.
        var more: SIMD4<Float>
        /// The panel's digits: from and to, away from the notch, and their top and bottom.
        var box: SIMD4<Float>
    }
    static let points = 256
    private let show: MTLRenderPipelineState, erase: MTLRenderPipelineState, plates: [MTLBuffer]
    private var signal: Signal?, shown: Float = 0, gather: Float = 0, taken: Float = 0, jumps = 0, kind = Kind.off
    /// The speed on the panel, how far the way had come a frame ago, seconds in flight, and since the numbers were written.
    private var pace: Float = 0, last: Float = 0, air: Float = 0, stale: Float = 9
    private var texts = (label: "", left: "", right: ""), dots: [[SIMD2<Float>]] = [], frames = 0
    private static let capacity = 3000

    init?(_ gpu: MTLDevice?) {
        guard let gpu, let library = try? gpu.makeLibrary(source: Glass.shader + Lens.shader + Self.shader, options: nil),
              let show = Glass.pipeline(library, "whole", "nose", .bgra8Unorm, (.one, .oneMinusSourceAlpha)), let erase = Glass.pipeline(library, "whole", "gone", .bgra8Unorm, (.zero, .oneMinusSourceAlpha)) else { return nil }
        (self.show, self.erase) = (show, erase)
        plates = (0..<4).compactMap { _ in gpu.makeBuffer(length: MemoryLayout<MetersView.Block>.stride * Self.capacity, options: .storageModeShared) }
    }

    /// Each flight takes the next one if they take turns.
    static func pick(_ setting: String?, jump: Int) -> Kind {
        let kind = setting.flatMap(Kind.init) ?? .turns
        return kind == .turns ? jump % 2 == 0 ? .reactor : .panel : kind
    }

    /// How much of the meters is covered.
    var cover: Float { max(kept, taken) }
    var on: Bool { shown > 0 || cover > 0 }
    /// The meters don't come back for the moment in which the strip shrinks.
    private var kept: Float = 0
    /// Seconds since the flight ended; until `fold` the strip goes into the notch, then it comes out again with the meters.
    private var rest: Float = 0
    private static let fold: Float = 0.32
    /// Whether the strip is in the notch, and whether the jets fire from there over the wallpaper.
    private(set) var folded = false, fires = false

    /// `free`: nothing else needs the strip now. A signal that is not renewed is over.
    func step(_ pass: Float, _ new: Signal?, free: Bool, leaving: Bool, now: Double) {
        let new = new.flatMap { now - $0.at < 0.25 ? $0 : nil }, flies = new?.ending == false
        if let new {
            if signal == nil { jumps += 1; (last, pace) = (new.far, 0); kind = Self.pick(UserDefaults.standard.string(forKey: "acidNotch"), jump: jumps) }
            signal = new
        }
        let on = flies && free && !leaving && kind != .off
        shown += ((on ? 1 : 0) - shown) * (1 - exp(-pass / (leaving ? 0.02 : on ? 0.12 : 0.06))) // the strip shrinks at once
        if !on, shown < 0.01 { shown = 0 }
        if on, let signal {
            // All of the strip from the first pull to the end, however much a rest slows the flight down: half of the meters must not shine through.
            if taken > 0 || max(gather, signal.flight) > 0.2 { taken = taken > 0.99 ? 1 : taken + (1 - taken) * (1 - exp(-pass / 0.1)) }
        } else if !free {
            taken = taken < 0.01 ? 0 : taken * exp(-pass / 0.08) // the open player needs them now
        }
        rest = flies ? 0 : rest + pass
        if rest > Self.fold || leaving { (kept, taken) = (leaving ? max(kept, taken) : 0, 0) }
        if !leaving { kept = 0 }
        fires = on && kind == .reactor && taken == 1
        folded = fires || !flies && free && taken > 0.5
        if !self.on, new == nil { signal = nil }
        if let signal, pass > 0 {
            pace += (max(signal.far - last, 0) / pass * 4 - pace) * (1 - exp(-pass / 0.12))
            last = signal.far
            air = signal.flight > 0.3 ? air + pass : 0
        }
        stale += pass
        gather += ((signal?.gather ?? 0) - gather) * (1 - exp(-pass / 0.1))
    }

    /// `notch`: its middle, half of its width and its height; `sides`: the strip's length to the left and to the right of it.
    func draw(_ encoder: MTLRenderCommandEncoder, _ size: SIMD2<Float>, notch: SIMD3<Float>, sides: SIMD2<Float>, tall: Float, scale: Float, _ wave: [SIMD2<Float>]) {
        guard let signal, on, wave.count == Self.points, signal.tints.count == 6, signal.bands.count == SoundMeters.pitches else { return }
        var look = Lens.Look(size: .zero, move: .zero, force: .zero, ink: .zero, ages: .zero, forces: .zero, tints: signal.tints), wave = wave
        // Without room on one side there is nothing to be even with.
        let even = sides.min() > 60 ? sides.min() : max(sides.max(), 1), slim = tall < 60, z = min((even - 24) / 28, slim ? 2.4 : 5.5), box = SIMD4(12, 12 + 28 * z, slim ? (tall - 9 * z) / 2 : 27, slim ? (tall + 9 * z) / 2 : 27 + 9 * z)
        var nose = Nose(place: SIMD4(notch, tall), sides: SIMD4(lowHalf: sides, highHalf: size), move: SIMD4(gather, signal.flight, signal.far, signal.time), force: SIMD4(signal.beat, signal.bass, signal.push, even),
                        more: SIMD4(signal.inflow, shown, cover, kind == .panel ? 1 : 0), box: box)
        var much = cover
        encoder.setRenderPipelineState(erase)
        encoder.setFragmentBytes(&much, length: 4, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.setRenderPipelineState(show)
        encoder.setFragmentBytes(&look, length: MemoryLayout<Lens.Look>.stride, index: 0)
        encoder.setFragmentBytes(&wave, length: 8 * wave.count, index: 1)
        encoder.setFragmentBytes(&nose, length: MemoryLayout<Nose>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        // The meters go first.
        if kind == .panel, z > 0.8, cover > 0.62 { write(encoder, signal, size * scale, scale, notch, sides, tall, even, z, box) }
    }

    /// What the right side counts: the seconds to a known drop, else those in flight, else the charge.
    static func reading(ahead: Float?, flight: Float, air: Float, gather: Float) -> (label: String, value: String) {
        if let ahead, ahead > 0, ahead < 20 { return (String(localized: "ДО ДРОПА"), String(format: "%04.1f", ahead)) }
        return flight > 0.3 ? (String(localized: "В ПОЛЁТЕ"), String(format: "%04.1f", min(air, 99.9))) : (String(localized: "ЗАРЯД"), String(format: "%.2f", min(max(gather, 0), 1)))
    }

    /// The panel's blocks: a number on each side, thrust below them and the sound's pitches beside them, all mirrored around the notch.
    private func write(_ encoder: MTLRenderCommandEncoder, _ signal: Signal, _ size: SIMD2<Float>, _ scale: Float, _ notch: SIMD3<Float>, _ sides: SIMD2<Float>, _ tall: Float, _ even: Float, _ z: Float, _ box: SIMD4<Float>) {
        guard let pipeline = MetersView.pipeline, !plates.isEmpty else { return }
        if stale > 0.1, texts.label.isEmpty || signal.flight > 0.3 || gather > 0.02 { // faster could not be read; the last numbers stay while it fades
            stale = 0
            let right = Self.reading(ahead: signal.ahead, flight: signal.flight, air: air, gather: gather), new = (label: right.label, left: String(format: "%04.1f", min(pace, 99.9)), right: right.value)
            if new != texts || dots.isEmpty { texts = new; dots = [String(localized: "СКОРОСТЬ"), new.label, new.left, new.right].map { Tube.Screen.dots(of: $0, tight: false) } }
        }
        let blocks = plates[frames % plates.count].contents().bindMemory(to: MetersView.Block.self, capacity: Self.capacity), light = simd_smoothstep(0.6, 1, cover), slim = tall < 60
        frames += 1
        var count = 0
        func tint(_ x: Float) -> SIMD3<Float> {
            let x = min(abs((x - x.rounded(.down)) * 2 - 1), 0.999) * 5, c = simd_mix(signal.tints[Int(x)], signal.tints[Int(x) + 1], SIMD4(repeating: x - x.rounded(.down)))
            return SIMD3(c.x, c.y, c.z)
        }
        func put(_ x: Float, _ y: Float, _ w: Float, _ h: Float, _ color: SIMD3<Float>, _ much: Float) {
            guard count < Self.capacity else { return }
            blocks[count] = .init(x: (x * scale).rounded(), y: (y * scale).rounded(), width: (w * scale).rounded(), height: (h * scale).rounded(), color: SoundMeters.pack(simd_clamp(color * much * light, .zero, .one) * 255))
            count += 1
        }
        func luck(_ x: Float) -> Float { let v = sin(x * 127.1 + 311.7) * 43758.547; return v - v.rounded(.down) }
        let hue = signal.time * 0.05, near = signal.ahead.map { $0 > 0 ? max(1 - $0 / 2, 0) : 0 } ?? 0, force = max(signal.push * signal.flight * 0.5, near * 0.8), beat = (signal.time * 20).rounded(.down)
        // The last two seconds before a drop turn red and shake.
        let hot = simd_mix(simd_mix(tint(hue), .one, SIMD3(repeating: 0.25)), SIMD3(1, 0.2, 0.1), SIMD3(repeating: near)), power = min(0.8 + 0.3 * signal.push + 0.2 * near, 1)
        for side in 0...1 where sides[side] >= even {
            let out: Float = side == 0 ? -1 : 1, edge = notch.x + out * notch.y
            /// `a` and `w`: from the notch outwards.
            func bar(_ a: Float, _ y: Float, _ w: Float, _ h: Float, _ color: SIMD3<Float>, _ much: Float) { put(out < 0 ? edge - a - w : edge + a, y, w, h, color, much) }
            let start = out < 0 ? edge - box.y : edge + box.x
            for dot in dots[2 + side] {
                let slip = luck(dot.y + beat * 7) > 0.65 ? (luck(dot.y * 3 + beat) - 0.5) * 2.6 * z * force * out : 0
                put(start + (dot.x - 1) * z + slip, box.z + (dot.y - Self.top) * z, z - 0.5, z - 0.5, hot, power)
            }
            if !slim, z > 2.5 {
                let label = dots[side], wide = label.reduce(0) { max($0, $1.x) }, shift = (28 * z - wide) / 2
                for dot in label { put(start + shift + dot.x, 10 + dot.y - Self.top, 1, 1, SIMD3(0.7, 0.77, 0.9), 0.85) }
                let all = Int((even - box.x - 12) / 8)
                for i in 0..<max(all, 0) { let at = Float(i) / Float(all); bar(box.x + Float(i) * 8, 90, 6, 8, tint(hue + 0.5 * at), at < signal.push / 1.1 * signal.flight || at < gather * 0.98 && signal.flight < 0.3 ? 1 : 0.13) }
            }
            // The bass is next to the number, the treble outside.
            let from = box.y + 14, columns = Int((even - 12 - from) / 9), low: Float = slim ? tall - 5 : 78, step: Float = slim ? 3 : 5, rows = Int((low - (slim ? 5 : 12)) / step)
            for i in 0..<max(columns, 0) where columns > 3 {
                let at = Float(i) / Float(columns), loud = signal.bands[min(Int(at * 57), signal.bands.count - 1)]
                for k in 0..<rows { let up = Float(k) / Float(rows); bar(from + Float(i) * 9, low - Float(k + 1) * step, 7, step - 1.5, tint(hue + 0.15 + 0.45 * up), up < loud ? 1 : 0.1) }
            }
        }
        var size = size, head: Int32 = 0, ready = SIMD4<Float>(-1, 0, 0, 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(plates[(frames - 1) % plates.count], offset: 0, index: 0)
        encoder.setVertexBytes(&size, length: 8, index: 1)
        encoder.setFragmentBytes(&head, length: 4, index: 0)
        encoder.setFragmentBytes(&ready, length: 16, index: 1)
        encoder.setFragmentBytes(&ready.lowHalf.y, length: 4, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
    }
    /// The row in which the letters begin.
    private static let top = Tube.Screen.dots(of: "0", tight: false).map(\.y).min() ?? 0

    /// Needs the lens' shader before it, for its colors.
    private static let shader = """
    struct Nose { float4 place, sides, move, force, more, box; };

    fragment float4 gone(Page page [[stage_in]], constant float &much [[buffer(0)]]) { return much; }

    fragment float4 nose(Page page [[stage_in]], constant Look &look [[buffer(0)]], constant float2 *wave [[buffer(1)]], constant Nose &nose [[buffer(2)]]) {
        float2 at = page.place * nose.sides.zw;
        float half_ = nose.place.y, high = nose.place.z, tall = nose.place.w, x = at.x - nose.place.x, ax = abs(x), even = nose.force.w;
        float gather = nose.move.x, flight = nose.move.y, far = nose.move.z, time = nose.move.w, push = nose.force.z, shown = nose.more.y, hue = time * 0.05;
        if (at.y > tall || ax > half_ + (x < 0 ? nose.sides.x : nose.sides.y)) return 0;
        // From the notch's edge outwards; it has round corners below and none above.
        float2 corner = float2(ax - half_, at.y - high) + 10;
        float d = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - 10, u = (ax - half_) / even, small = tall / 110;
        if (d < 0) return float4(0, 0, 0, shown); // not with the leaving strip: it slides aside
        float3 l = 0;
        float solid = 0; // the jets themselves let nothing through
        if (nose.more.w > 0.5) { // the panel's digits glow
            float2 away = (float2(ax - half_, at.y) - (nose.box.xz + nose.box.yw) / 2) / (nose.box.yw - nose.box.xz);
            l += tint(look, hue) * exp(-dot(away, away) * 5) * step(ax, half_ + even) * max(gather, flight) * (0.16 + 0.2 * min(push, 1.0));
        } else {
            if (flight > 0 && ax > half_) {
                // The jets: columns of the sound itself, longer with each push.
                float v = (floor(ax / 1.5) * 1.5 - half_) / even, left = saturate(1 - v / (0.72 + 0.4 * push));
                float2 sound = wave[clamp(int(v * \(points)), 0, \(points - 1))];
                float middle = mix(high * 0.5, tall * 0.5, smoothstep(0.0, 0.16, v)), w = mix(high * 0.42, tall * (0.27 + 0.13 * push), smoothstep(0.0, 0.22, v)) * sqrt(left);
                float y = floor(at.y) + 0.5 - middle, reach = w * (0.55 + 1.0 * min(max(y < 0 ? sound.y : -sound.x, 0.0), 1.0)), e = abs(y) / max(reach, 0.01);
                float3 hot = tint(look, hue + 0.55 * v);
                // Below the notch nothing starts at its edge, or it would look cut off there.
                float soft = mix(1.0, smoothstep(0.0, 60 * mix(0.4, 1.0, small), ax - half_), smoothstep(high - 12, high, at.y));
                float3 jet = hot * (0.5 * step(e, 1.0) + 0.5 * step(e, 0.6) + 0.4 * exp(-max(abs(y) - reach, 0.0) / (9 * small)) * step(1.0, e)) + mix(hot, float3(1), 0.85) * step(e, 0.24);
                jet += mix(hot, float3(1), 0.7) * step(e, 1.0) * smoothstep(0.1, 0.0, fract(v * 6 - far * 2.2)) * 0.7; // shocks that run along
                solid = 0.9 * step(e, 1.0) * flight * soft * shown * smoothstep(0.0, 0.05, left);
                l += jet * flight * soft * smoothstep(0.0, 0.05, left);
                // Splinters shoot out of it, past its end.
                float wide = 4 * mix(0.6, 1.0, small), row = floor(at.y / wide), id = row + 13, s = fract(hash(id) + far * (0.7 + 0.9 * hash(id + 4))), run = saturate((ax - half_) / even), tail = 0.03 + 0.13 * hash(id + 6) + 0.12 * min(push, 1.0);
                l += mix(tint(look, hue + 0.2 + 0.4 * hash(id + 2)), float3(1), 0.3) * step(run, s * s) * smoothstep(s * s - tail, s * s, run) * step(abs(fract(at.y / wide) - 0.5), 0.27) * step(0.35, hash(id + 8)) * (1 - 0.6 * s) * flight * soft * 0.85;
            }
            if (gather > 0) {
                // Sparks fall towards the notch, faster and closer together the nearer they are.
                float f = 1 - saturate(u), t = f * f, y = (at.y - t * high * 0.7) / max(1 - t, 0.02), wide = 5 * mix(0.6, 1.0, small), row = floor(y / wide), id = row;
                if (y > 0 && y < tall) {
                    float ahead = fract(u * (2 + 2 * hash(id)) + nose.more.x * (0.9 + 0.9 * hash(id + 9)) + hash(id + 3)), size = 0.04 + 0.1 * f * gather;
                    l += mix(tint(look, hue + 0.05 + 0.35 * hash(id + 5)), float3(1), 0.3 * f) * step(ahead, size) * step(abs(fract(y / wide) - 0.5), 0.32) * gather * (0.25 + 0.75 * f);
                }
            }
        }
        float power = max(flight * (0.4 + 0.5 * min(push, 1.0)), gather * (0.65 + 0.35 * sin(time * 12)));
        l += mix(tint(look, hue), float3(1), 0.25 + 0.3 * gather) * (exp(-d * d / 2.5) + 0.35 * exp(-d / (5 + 6 * push))) * power;
        l *= shown / max(1.0, max(l.r, max(l.g, l.b))); // the brightest keeps its color
        return float4(l, max(solid, max(l.r, max(l.g, l.b))));
    }
    """
}
