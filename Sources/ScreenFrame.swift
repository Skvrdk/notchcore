import MetalKit
import SwiftUI

enum FrameLook: String, CaseIterable {
    case wave, spectrum, heat, level, clash, scope

    /// What the setting stands for; "all" goes through the looks, a new one with each track.
    static func chosen(_ setting: String?, track: Int) -> FrameLook {
        setting == "all" ? allCases[track % allCases.count] : FrameLook(rawValue: setting ?? "") ?? .wave
    }

    var number: Int32 { Int32(FrameLook.allCases.firstIndex(of: self)!) }

    var title: String {
        switch self {
        case .wave: String(localized: "Волна")
        case .spectrum: String(localized: "Спектр")
        case .heat: String(localized: "Спектрограмма")
        case .level: String(localized: "Уровни")
        case .clash: String(localized: "Столкновение")
        case .scope: String(localized: "Осциллограф")
        }
    }
}

/// A black frame around the screen in the style of the strip of meters. The waveform, the spectrogram and the beats run out of the island to both sides and meet at the bottom;
/// the spectrum and the levels start in the bottom corners, where the Dock hides nothing.
/// It lies under the menu bar and the Dock, so it never hides them.
struct ScreenFrame: View {
    let island: Island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = island.revision
        let half = island.size.width / 2
        FrameLayers(island: island, kind: island.breach?.frame ?? .chosen(UserDefaults.standard.string(forKey: "frameLook"), track: island.tracks), cover: UserDefaults.standard.bool(forKey: "frameCover") ? island.artwork : nil, depth: island.frame, edges: SIMD2(half - island.shift, half + island.shift), still: reduceMotion).ignoresSafeArea()
    }
}

struct FrameLayers: NSViewRepresentable {
    /// How deep it is, and how deep over windows that reach the edge; there it leaves their scroll bars alone. The top never gets deeper than that: menus are there.
    static let deep: CGFloat = 14, thin: CGFloat = 5
    private static let radius: CGFloat = 12
    let island: Island
    let kind: FrameLook
    /// Gives the frame its colors.
    let cover: NSImage?
    let depth: CGFloat
    /// From the screen's middle to the island's sides, where the wave starts.
    let edges: SIMD2<Double>
    let still: Bool

    /// Colors are kept as places in the palette, so a new one repaints everything.
    private struct Bar { var level: Float = 0, shade: UInt32 = 0 }
    private struct Look { var size: SIMD2<Float>, origin: SIMD2<Float>, edges: SIMD2<Float>, depth: Float, top: Float, radius: Float, scale: Float, head: Int32, kind: Int32, level: SIMD2<Float>, peak: SIMD2<Float>, way: Float, jolt: SIMD4<Float> }

    /// More bars than fit around half of any screen.
    private static let kept = 2048
    /// Of the spectrum around a corner, and of the spectrogram across the frame.
    private static let bands = 256, rows = 12
    /// The most dashes and pixels along half of the frame, and a frame's share of the memory for what is drawn anew each time.
    private static let dashes = 1280, dots = 10240, share = 8 * dots
    private static let gpu = MTLCreateSystemDefaultDevice()
    private static let queue = gpu?.makeCommandQueue()
    static let pipeline: MTLRenderPipelineState? = {
        guard let gpu, let library = try? gpu.makeLibrary(source: shader, options: nil) else { return nil }
        let setup = MTLRenderPipelineDescriptor()
        setup.vertexFunction = library.makeFunction(name: "cover")
        setup.fragmentFunction = library.makeFunction(name: "frame")
        setup.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? gpu.makeRenderPipelineState(descriptor: setup)
    }()

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Bar { float level; uint shade; };
    struct Look { float2 size, origin, edges; float depth, top, radius, scale; int head, kind; float2 level, peak; float way; float4 jolt; };
    vertex float4 cover(uint v [[vertex_id]]) { return float4(v == 1 ? 3 : -1, v == 2 ? 3 : -1, 0, 1); }
    fragment float4 frame(float4 at [[position]], constant Look &k [[buffer(0)]], device const Bar *bars [[buffer(1)]],
                          device const uchar *heat [[buffer(2)]], constant float2 *bands [[buffer(3)]], constant float4 *colors [[buffer(4)]],
                          device const uchar *cells [[buffer(5)]], device const float2 *trace [[buffer(6)]]) {
        float2 p = at.xy + k.origin, q = float2(min(p.x, k.size.x - p.x), p.y); // the right half mirrors the left one
        float r = k.radius, x = k.depth + r, y0 = k.top + r, y1 = k.size.y - k.depth - r;
        float bend0 = (r + (k.top + k.depth) / 4) * M_PI_2_F, bend1 = (r + k.depth / 2) * M_PI_2_F, flat = k.size.x / 2 - x;
        // How far outside the opening, how deep the frame is there, and how far along it from the top's middle.
        float out, wide = k.depth, along;
        if (q.x >= x && q.y < k.size.y / 2) {
            out = k.top - q.y; wide = k.top; along = k.size.x / 2 - q.x;
        } else if (q.x >= x) {
            out = q.y - k.size.y + k.depth; along = flat + bend0 + y1 - y0 + bend1 + q.x - x;
        } else if (q.y < y0) {
            float2 d = float2(x, y0) - q; float turn = atan2(d.x, d.y) / M_PI_2_F;
            out = length(d) - r; wide = mix(k.top, k.depth, turn); along = flat + turn * bend0;
        } else if (q.y < y1) {
            out = k.depth - q.x; along = flat + bend0 + q.y - y0;
        } else {
            float2 d = float2(x - q.x, q.y - y1);
            out = length(d) - r; along = flat + bend0 + y1 - y0 + atan2(d.y, d.x) / M_PI_2_F * bend1;
        }
        float cover = saturate(out + 0.5);
        if (cover <= 0) return 0;
        bool left = p.x < k.size.x / 2;
        float start = left ? k.edges.x : k.edges.y, turn = flat + bend0 + y1 - y0 + bend1 / 2, up = turn - along;
        if (along < start) return float4(0, 0, 0, cover);
        if (k.jolt.x > 0) { // pieces of the frame slip along it
            float luck = fract(sin(dot(float2(floor(along / (34 * k.scale)), k.jolt.y), float2(12.9898, 78.233))) * 43758.5453);
            if (luck < 0.6) { along += (luck / 0.6 - 0.5) * 90 * k.scale * k.jolt.x; up = turn - along; }
        }
        // From the screen's edge inwards, 0 to 1 between the margins of a point.
        float high = (wide - out - k.scale) / (wide - 2 * k.scale);
        if (k.kind == 1 || k.kind == 3) {
            // The corner in the bottom is the beginning; one arm goes up to the island, the other to the middle.
            float arm = up > 0 ? turn - start : flat + bend1 / 2, far = abs(up), gap = (k.kind == 1 ? 1 : 2) * k.scale, pitch = (k.kind == 1 ? 4 : 8) * k.scale;
            pitch = arm / max(round(arm / pitch), 1.0); // whole cells only, so the halves meet in the middle without a hole
            float cell = floor(far / pitch), part = (cell + 0.5) * pitch / arm;
            if (high < 0 || high > 1 || part > 1 || abs(far - (cell + 0.5) * pitch) > (pitch - gap) / 2) return float4(0, 0, 0, cover);
            if (k.kind == 1) {
                if (up <= 0) part *= 0.6; // up to the voices: treble would leave the middle empty
                float x = part * \(bands) - 0.5; int i = clamp(int(x), 0, \(bands) - 2);
                float2 band = mix(bands[i], bands[i + 1], saturate(x - i));
                float3 c = high <= max(band.x, 0.12) ? colors[int(80 + 175 * band.x)].rgb : high <= band.y ? float3(0.27, 0.29, 0.35) : 0;
                return float4(c, 1) * cover;
            }
            // A channel on each side; at the bottom the louder one on both, so they meet in the middle.
            float level = up <= 0 ? max(k.level.x, k.level.y) : left ? k.level.x : k.level.y;
            float peak = up <= 0 ? max(k.peak.x, k.peak.y) : left ? k.peak.x : k.peak.y, one = pitch / arm;
            float3 c = part <= level ? colors[int(70 + 185 * part)].rgb : abs(part - peak) < one / 2 && peak > 0.02 ? float3(0.69, 0.77, 0.9) : float3(0.09);
            return float4(c, 1) * cover;
        }
        along -= min(k.edges.x, k.edges.y); // the same for both sides, so they mirror each other and meet in the middle
        if (k.kind == 4) {
            float count = clamp(round(k.way / (4 * k.scale)), 1.0, \(dashes).0), pitch = k.way / count, cell = floor(along / pitch);
            if (high < 0 || high >= 1 || cell < 0 || cell >= count || abs(along - (cell + 0.5) * pitch) > (pitch - k.scale) / 2) return float4(0, 0, 0, cover);
            return float4(colors[cells[((left ? 0 : \(dashes)) + int(cell)) * \(rows) + int(high * \(rows))]].rgb, 1) * cover;
        }
        if (k.kind == 5) {
            float2 line = trace[clamp(int(along), 0, \(dots - 1))] * (wide / 2 - k.scale);
            float thick = max(k.scale, round(wide / 9)), y = wide / 2 - out, far = max(abs(line.x), abs(line.y)) / (wide / 2 - k.scale);
            bool lit = y >= line.x - thick / 2 && y <= line.y + thick / 2;
            if (!lit && k.jolt.z > 0) { // doubles in other colors on both sides of the line
                for (int side = -1; side <= 1; side += 2) {
                    float2 twin = trace[clamp(int(along + side * (5 + 30 * k.jolt.x) * k.scale), 0, \(dots - 1))] * (wide / 2 - k.scale) * (side < 0 ? 1.4 : -0.9);
                    twin = clamp(twin, -wide / 2, wide / 2);
                    if (y >= min(twin.x, twin.y) - thick / 2 && y <= max(twin.x, twin.y) + thick / 2) {
                        float3 c = colors[200].rgb;
                        return float4((side < 0 ? c.brg : c.gbr) * k.jolt.z, 1) * cover;
                    }
                }
            }
            return float4(lit ? colors[int(130 + 125 * saturate(far))].rgb : 0, 1) * cover;
        }
        if (k.kind == 2) {
            int step = int(k.scale), ring = \(kept * 4) * step, u = (((k.head - int(floor(along))) % ring) + ring) % ring;
            if (high < 0 || high >= 1) return float4(0, 0, 0, cover);
            return float4(colors[heat[u / step * \(rows) + int((1 - high) * \(rows - 1) + 0.5)]].rgb, 1) * cover; // bass at the screen's edge
        }
        int pitch = int(4 * k.scale), ring = \(kept) * pitch, u = (((k.head - int(floor(along))) % ring) + ring) % ring;
        Bar bar = bars[u / pitch];
        bool lit = u % pitch < int(3 * k.scale) && abs(out - wide / 2) <= max(bar.level * (wide / 2 - k.scale), k.scale / 2);
        return float4(lit ? colors[bar.shade].rgb : 0, 1) * cover;
    }
    """

    final class Frame: NSView {
        /// Top and bottom with the corners, then the sides between them. One layer over the whole screen would keep the GPU busy with nothing.
        private let strips = (0..<4).map { _ in CAMetalLayer() }
        /// No frame on its way to the screen reads the bars being written: they are half a ring away.
        private let bars = gpu?.makeBuffer(length: MemoryLayout<Bar>.stride * kept, options: .storageModeShared)
        private let heat = gpu?.makeBuffer(length: kept * 4 * rows, options: .storageModeShared)
        /// The beats on their way or the oscilloscope. A layer has three pictures at most, so the fourth part is always free.
        private let live = gpu?.makeBuffer(length: 4 * share, options: .storageModeShared)
        private var turn = 0
        /// Beats that run out of the island, meet at the bottom and burst.
        private var hits: [(born: Double, force: Float, seed: Int)] = [], count = 0
        /// The palette for this frame. In the cover's colors the frame keeps to those of the wallpaper's line; only the spectrogram needs all of them.
        private func tones() -> [SIMD4<Float>] {
            let covered = look.cover != nil, all = look.island.tones(covered: covered), lead = look.island.dye.lead, near = covered && look.kind != .heat
            return all.indices.map { SIMD4((near && $0 > 63 ? Dye.near(all, lead, Float($0 - 63) / 192) : all[$0]) / 255, 1) }
        }
        private var spectrum = [SIMD2<Float>](repeating: .zero, count: bands)
        /// How hard the bass hits in each channel next to its own recent peak, and marks that fall slowly.
        private var level = SIMD2<Float>.zero, peak = SIMD2<Float>.zero, crest = SIMD2<Float>.zero
        private var link: CADisplayLink?
        private var shown = 0.0, last = 0.0, filled = 0, scale: CGFloat = 0, watching = false
        /// Depth and edges, moving on the island's kind of spring.
        private var now = SIMD3<Double>.zero, speed = SIMD3<Double>.zero
        var look: FrameLayers {
            didSet {
                wake()
            }
        }

        init(_ look: FrameLayers) {
            self.look = look
            super.init(frame: .zero)
            wantsLayer = true
            for strip in strips {
                strip.device = gpu
                strip.pixelFormat = .bgra8Unorm
                strip.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
                strip.isOpaque = false
                strip.isHidden = true
                layer?.addSublayer(strip)
            }
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return watch(false) }
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = .init(minimum: 60, maximum: 60, preferred: 60)
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            self.link = link
            wake()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            needsLayout = true
        }

        private func watch(_ on: Bool) {
            guard on != watching else { return }
            watching = on
            look.island.meters.watch(on)
        }

        private func wake() {
            guard look.depth > 0, let link, link.isPaused else { return }
            (now, speed) = (SIMD3(0, look.edges.x, look.edges.y), .zero)
            watch(true)
            link.isPaused = false
        }

        override func layout() {
            super.layout()
            scale = window?.backingScaleFactor ?? 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let w = bounds.width, h = bounds.height, high = deep + radius
            for (strip, frame) in zip(strips, [CGRect(x: 0, y: h - high, width: w, height: high), CGRect(x: 0, y: 0, width: w, height: high),
                                               CGRect(x: 0, y: high, width: deep, height: h - 2 * high), CGRect(x: w - deep, y: high, width: deep, height: h - 2 * high)]) where w > 0 && h > 2 * high {
                strip.contentsScale = scale
                strip.frame = frame
                strip.drawableSize = CGSize(width: frame.width * scale, height: frame.height * scale)
            }
            CATransaction.commit()
        }

        @objc private func tick(_ link: CADisplayLink) {
            let time = link.targetTimestamp, pass = min(time - last, 0.1)
            last = time
            let goal = SIMD3(Double(look.depth), look.edges.x, look.edges.y)
            // It never bounces: past the edge there is nothing to show.
            let spring = look.island.emerging ? look.island.spring : Spring(duration: 0.36)
            for i in 0..<3 { spring.update(value: &now[i], velocity: &speed[i], target: goal[i], deltaTime: pass) }
            let gone = look.depth == 0 && now.x < 0.25
            if strips[0].isHidden != gone {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for strip in strips { strip.isHidden = gone }
                CATransaction.commit()
            }
            if gone {
                watch(false)
                link.isPaused = true
                return
            }
            guard scale > 0, bounds.width > 0, let bars, let heat, let live, let pipeline = FrameLayers.pipeline, let commands = FrameLayers.queue?.makeCommandBuffer() else { return }
            fill(bars.contents().bindMemory(to: Bar.self, capacity: kept), heat.contents().bindMemory(to: UInt8.self, capacity: kept * 4 * rows), pass)
            let tones = tones()

            let s = Float(scale), pitch = Int(4 * scale), wide = Float((now.x * scale).rounded())
            // From the island to the middle of the bottom, measured as in the shader.
            let r = Float(radius) * s, top = min(wide, Float(thin) * s)
            let flat = Float(bounds.width) * s / 2 - wide - r, bends = (2 * r + (top + 3 * wide) / 4) * .pi / 2
            let sides = Float(bounds.height) * s - wide - top - 2 * r, way = 2 * flat + bends + sides - Float(min(now.y, now.z)) * s
            turn = (turn + 1) % 4
            let fresh = live.contents() + turn * share
            if self.look.kind == .clash { burst(fresh.bindMemory(to: UInt8.self, capacity: share), min(max(Int((way / (4 * s)).rounded()), 1), dashes), time) }
            if self.look.kind == .scope { trace(fresh.bindMemory(to: SIMD2<Float>.self, capacity: dots), min(max(Int(way), 1), dots)) }
            var look = Look(size: SIMD2(Float(bounds.width), Float(bounds.height)) * s, origin: .zero, edges: self.look.still ? SIMD2(repeating: 1e6) : SIMD2(Float(now.y), Float(now.z)) * s,
                            depth: wide, top: top, radius: r, scale: s, head: Int32(Int(shown * scale) % (kept * pitch)),
                            kind: self.look.kind.number, level: level, peak: peak, way: way, jolt: SIMD4(lowHalf: self.look.island.jolt, highHalf: SIMD2(self.look.island.twins, 0)))
            for strip in strips {
                guard strip.drawableSize.width > 0, let drawable = strip.nextDrawable() else { continue }
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = drawable.texture
                pass.colorAttachments[0].loadAction = .dontCare
                pass.colorAttachments[0].storeAction = .store
                guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { continue }
                look.origin = SIMD2(Float(strip.frame.minX), Float(bounds.height - strip.frame.maxY)) * s
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
                encoder.setFragmentBuffer(bars, offset: 0, index: 1)
                encoder.setFragmentBuffer(heat, offset: 0, index: 2)
                encoder.setFragmentBytes(spectrum, length: MemoryLayout<SIMD2<Float>>.stride * bands, index: 3)
                encoder.setFragmentBytes(tones, length: MemoryLayout<SIMD4<Float>>.stride * tones.count, index: 4)
                encoder.setFragmentBuffer(live, offset: turn * share, index: 5)
                encoder.setFragmentBuffer(live, offset: turn * share, index: 6)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                commands.present(drawable)
            }
            commands.commit()
        }

        /// Takes the new part of the waveform, four steps to a bar, and of the spectrogram, then what is loud right now.
        private func fill(_ bars: UnsafeMutablePointer<Bar>, _ heat: UnsafeMutablePointer<UInt8>, _ pass: Double) {
            let meters = look.island.meters
            meters.lock.withLock {
                // The sound comes in uneven portions; the frame glides behind it at an even pace, like the strip.
                let goal = Double(meters.step) - 6
                shown += pass * SoundMeters.pace
                shown = max(abs(goal - shown) > 60 ? goal : min(shown + (goal - shown) * min(pass * 3, 1), Double(meters.step)), 0)
                let head = Int(shown) / 4
                if head < filled || head - filled > SoundMeters.columns / 4 - 4 {
                    bars.update(repeating: Bar(), count: kept)
                    heat.update(repeating: 0, count: kept * 4 * rows)
                    filled = head
                }
                for index in filled...head {
                    var bar = Bar()
                    for step in index * 4..<min(index * 4 + 4, meters.step) {
                        let column = meters.wave[step % SoundMeters.columns], level = min(max(column.top, -column.bottom) * meters.gain, 1)
                        if level > bar.level { bar = Bar(level: level, shade: SoundMeters.shades[column.color] ?? 0) }
                    }
                    bar.level *= bar.level // loud music is evenly loud; this sets the beats apart
                    bars[index % kept] = bar
                    for step in index * 4..<index * 4 + 4 {
                        // The spectrogram is that much behind the sound.
                        let column = max(step - SoundMeters.delay, 0) % SoundMeters.columns * SoundMeters.rows
                        for row in 0..<rows {
                            // The brightest of the rows that share this one, or the thin threads would drop out.
                            let cells = column + row * SoundMeters.rows / rows..<column + (row + 1) * SoundMeters.rows / rows
                            heat[step % (kept * 4) * rows + row] = UInt8(cells.map { SoundMeters.shades[meters.picture[$0]] ?? 0 }.max()!)
                        }
                    }
                }
                filled = head
                if look.kind == .spectrum { listen(to: meters) }
                if look.kind == .level { hit(by: meters, Float(pass)) }
            }
        }

        func hit(_ force: Float) {
            guard look.kind == .clash, let link, !link.isPaused else { return }
            count += 1
            hits.append((CACurrentMediaTime(), max(force, 0.35), count))
        }

        /// Draws the beats into cells, both halves one after the other: a tail behind each one, then a flash and sparks where the two halves met.
        private func burst(_ cells: UnsafeMutablePointer<UInt8>, _ length: Int, _ time: Double) {
            let flight = 0.85, size = Float(length), tail = max(length / 6, 1)
            hits.removeAll { time - $0.born > flight + 1 }
            for cell in 0..<2 * dashes { for row in 0..<rows { cells[cell * rows + row] = row == rows / 2 || row == rows / 2 - 1 ? 28 : 0 } }
            func dab(_ side: Int, _ cell: Int, _ span: Range<Int>, _ shade: Float) {
                guard cell >= 0, cell < length else { return }
                for row in span.clamped(to: 0..<rows) {
                    let place = (side * dashes + cell) * rows + row
                    cells[place] = max(cells[place], UInt8(min(max(shade, 0), 255)))
                }
            }
            func chance(_ seed: Int) -> Float { let x = sin(Double(seed) * 127.1 + 3.7) * 43758.5; return Float(x - x.rounded(.down)) }
            for (born, force, seed) in hits {
                let age = max(time - born, 0), head = Int(age / flight * Double(length)), after = Float(age - flight)
                for back in 0..<tail {
                    let part = (1 - Float(back) / Float(tail)) * force, high = max(Int((part * Float(rows / 2)).rounded()), 1)
                    for side in 0..<2 { dab(side, head - back, rows / 2 - high..<rows / 2 + high, 55 + 200 * part) }
                }
                guard after >= 0 else { continue }
                let flash = force * exp(-after * 6), wide = Int(size * 0.09 * flash)
                for cell in 0..<wide { for side in 0..<2 { dab(side, length - 1 - cell, 0..<rows, 255 * flash * (1.1 - Float(cell) / Float(wide))) } }
                for spark in 0..<Int(110 * force) {
                    let life = 1 - after / (0.35 + 0.6 * chance(seed * 61 + spark)), row = Int(chance(seed * 17 + spark) * Float(rows - 3))
                    guard life > 0 else { continue }
                    let cell = length - 2 - Int(size * (0.02 + 0.3 * force * chance(seed * 31 + spark)) * (1 - exp(-after * 3.2)))
                    for next in 0...spark % 2 { dab(spark / 2 % 2, cell + next, row..<row + 3, 40 + 215 * life) }
                }
            }
        }

        /// The strip's oscilloscope over a longer piece of sound: the way is long, and a wave of bass has to fit in it more than once.
        private func trace(_ dots: UnsafeMutablePointer<SIMD2<Float>>, _ length: Int) {
            dots.update(repeating: .zero, count: FrameLayers.dots)
            let meters = look.island.meters
            _ = meters.lock.withLock { meters.trace(12000, wide: length) { dots[$0] = SIMD2($1, $2) } }
        }

        private func listen(to meters: SoundMeters) {
            guard meters.rate > 0 else { return }
            let size = Float(SoundMeters.size), end = SoundMeters.size / 2 - 1, growth = pow(SoundMeters.high / SoundMeters.low, 1 / Float(bands))
            var bin = SoundMeters.low * size / meters.rate
            for i in 0..<bands {
                let k = min(max(Int(bin), 1), end - 1), last = min(Int(bin * growth), end), hertz = bin * meters.rate / size
                func share(_ values: UnsafeMutablePointer<Float>) -> Float {
                    var value = values[k] + (values[k + 1] - values[k]) * min(max(bin - Float(k), 0), 1)
                    if last > k { for j in k + 1...last { value = max(value, values[j]) } }
                    let share = MetersView.share(of: value, at: hertz, meters.gain)
                    return share * share // there is little room, so the loud has to stand out
                }
                spectrum[i] = SIMD2(share(meters.spectrum), share(meters.peaks))
                bin *= growth
            }
            // The loudest one takes the whole depth.
            let most = max(spectrum.map(\.y).max()!, 0.1)
            for i in 0..<bands { spectrum[i] /= most }
        }

        private func hit(by meters: SoundMeters, _ pass: Float) {
            var bass = SIMD2<Float>.zero
            if meters.written > 3000, meters.rate > 0 {
                let ease = 1 - exp(-2 * Float.pi * 140 / meters.rate)
                var low = SIMD2<Float>.zero
                for index in meters.written - 2800..<meters.written {
                    low += ease * (SIMD2(meters.left[meters.at(index)], meters.right[meters.at(index)]) - low)
                    if index >= meters.written - 900 { bass = simd_max(bass, abs(low)) } // the filter has settled by then
                }
            }
            crest = simd_max(simd_max(bass, crest * exp(-pass / 6)), SIMD2(repeating: 0.01))
            let part = bass / crest
            level = simd_max(part * part * part, level * exp(-pass / 0.1))
            peak = simd_max(level, peak - pass * 0.35)
        }
    }

    static func light(_ c: SIMD3<Float>) -> Float { (c * [0.2126, 0.7152, 0.0722]).sum() }

    /// The same color with its hue turned around, for the doubles of a line: no cover has them all.
    static func turned(_ c: SIMD3<Float>, _ turn: Float) -> SIMD3<Float> {
        let axis = SIMD3<Float>(repeating: 1 / Float(3).squareRoot())
        return simd_clamp(c * cos(turn) + simd_cross(axis, c) * sin(turn) + axis * simd_dot(axis, c) * (1 - cos(turn)), SIMD3(repeating: 0), SIMD3(repeating: 255))
    }

    /// The same palette for a calm or a hard track: from faded to acid. A black and white one catches fire in the strip's own colors.
    static func burn(_ tones: [SIMD3<Float>], _ burning: Heat?) -> [SIMD3<Float>] {
        guard let burning else { return tones }
        let heat = burning.hard, over = burning.over
        func vivid(_ c: SIMD3<Float>) -> Float { (c.max() - c.min()) / max(c.max(), 1) }
        let gray = tones.allSatisfy { vivid($0) < 0.08 }, own = SoundMeters.colors, fire = min(max((heat - 0.25) / 0.5, 0), 1)
        return tones.enumerated().map { i, tone in
            let at = Float(i) / Float(max(tones.count - 1, 1)), mine = own[Int(at * 255)]
            var c = gray ? simd_mix(tone, SIMD3(Float(mine & 255), Float(mine >> 8 & 255), Float(mine >> 16 & 255)), SIMD3(repeating: fire)) : tone
            // The ends of the palette drift apart, so a hard track gets more hues than its cover has. Kicks swing all of them.
            let turn = heat * heat * (at - 0.5) * (0.9 + 2.2 * over) + burning.swing * 0.4 * over
            c = turned(c, turn)
            let top = c.max()
            guard top > 0 else { return c }
            let most = min(1 / max(vivid(c), 0.01), 8), juice = heat < 0.4 ? 0.5 + heat / 0.8 : 1 + (most - 1) * min((heat - 0.4) / 0.35, 1)
            let light = pow(top / 255, 1.15 - 0.55 * heat - 0.3 * over) * 255
            c = simd_clamp((top - (top - c) * juice) * (light / top), SIMD3(repeating: 0), SIMD3(repeating: 255))
            c.y = max(c.y, (c.z - c.x) * 0.6 * over) // pure blue is the darkest color of all: electric it is
            return c
        }
    }

    /// The strip's palette in a cover's colors: up to three of its strongest hues from dark to light, each step about as bright as in the strip's own.
    static func tones(of cover: NSImage?) -> [SIMD3<Float>] {
        let side = 32
        guard let image = cover?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return SoundMeters.colors.map { SIMD3(Float($0 & 255), Float($0 >> 8 & 255), Float($0 >> 16 & 255)) } }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let pixels = canvas.data!.assumingMemoryBound(to: UInt8.self), parts = 24
        var sums = [SIMD4<Float>](repeating: .zero, count: parts) // color by hue, weighed by how vivid it is
        for i in 0..<side * side {
            let c = SIMD3(Float(pixels[i * 4]), Float(pixels[i * 4 + 1]), Float(pixels[i * 4 + 2])), vivid = c.max() - c.min()
            guard vivid > 20 else { continue }
            let sector = c.max() == c.x ? (c.y - c.z) / vivid + 6 : c.max() == c.y ? (c.z - c.x) / vivid + 2 : (c.x - c.y) / vivid + 4
            sums[Int(sector * Float(parts) / 6) % parts] += SIMD4(c * vivid, vivid)
        }
        var hues: [SIMD3<Float>] = []
        let most = sums.map(\.w).max()!
        while hues.count < 3, let best = sums.indices.max(by: { sums[$0].w < sums[$1].w }), sums[best].w > max(most * 0.12, 255 * 8) {
            let c = SIMD3(sums[best].x, sums[best].y, sums[best].z) / sums[best].w, pure = c - c.min() * 0.7
            hues.append(pure * (255 / pure.max()))
            for near in -1...1 { sums[(best + near + parts) % parts] = .zero }
        }
        hues.sort { light($0) < light($1) }
        if hues.isEmpty { hues = [SIMD3(repeating: 255)] } // a black and white cover
        // Yellow and orange as dark as that would be brown, so they keep a part of their own brightness.
        let steps: [(hue: Int, bright: Float, part: Float)] = [(0, 22, 0), (0, 57, 0.45), (hues.count / 2, 96, 0.75), (hues.count - 1, 180, 0), (hues.count - 1, 249, 0)]
        return SoundMeters.ramp([.zero] + steps.map { step in
            let c = hues[step.hue], own = light(c), bright = max(step.bright, min(own, 230) * step.part)
            return own > bright ? c * (bright / own) : c + (255 - c) * ((bright - own) / (255 - own))
        })
    }

    func makeNSView(context: Context) -> Frame {
        let view = Frame(self)
        island.hit = { [weak view] in view?.hit($0) }
        return view
    }
    func updateNSView(_ view: Frame, context: Context) { view.look = self }
}
