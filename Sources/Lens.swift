import Metal
import QuartzCore
import simd

/// The jump of the wallpaper: when the seal has held for a moment, it draws the space in like a lens, and then the space rushes past it.
/// What is bent is the living picture itself: the line, the grid and the words. In flight each direction is a pitch, a kick pushes and sends a wave, and the rim of light is the sound's own line.
final class Lens {
    /// The course of a jump: the space is drawn in, flies while the track is at its top, and spreads out again.
    struct Jump {
        static let flying: Float = 2.5
        /// Seconds from the seal's first line to the flight: a part of them it only holds, then it squeezes.
        var away: Float = 2
        private var hold: Float { away * 0.3 }
        private var squeezing: Float { away * 0.7 }
        private var held: Float = 0, age: Float = -1, low: Float = 0, out: Float = 0
        var on: Bool { age >= 0 }
        var ending: Bool { out > 0 }
        /// Nothing brings the flight back any more.
        var over: Bool { out > 1 }
        private static func step(_ from: Float, _ to: Float, _ x: Float) -> Float { let t = min(max((x - from) / (to - from), 0), 1); return t * t * (3 - 2 * t) }
        /// How far the space is drawn in, how much of it is flight, and how much of the lens can be seen.
        var squeeze: Float { pow(Self.step(0, squeezing, age), 1.3) * (1 - 0.55 * Self.step(squeezing, squeezing + 0.7, age)) * (1 - Self.step(0.4, 2.2, out)) }
        var flight: Float { Self.step(squeezing - 0.05, squeezing + 0.6, age) * (1 - Self.step(0, 1.2, out)) }
        var shown: Float { Self.step(0, 0.3, age) * (1 - Self.step(2.2, 2.5, out)) }

        /// It was drawn in for a drop that has not come yet.
        private var coming = false
        var waiting: Bool { on && coming }

        /// `seal`: it is there and whole. Up to three weaker seconds don't end the flight, nor does a track that is no longer at its top but still hard (`stays`), nor does a calm that waits for its drop; without music it ends at once and faster.
        /// `awaits`: the track runs up to a drop, so the space stays drawn in until it comes, and the drop itself throws it open.
        mutating func step(_ pass: Float, live: Bool, seal: Bool, top: Bool, stays: Bool = false, waits: Bool = false, awaits: Bool = false, climbs: Bool = false, drop: Bool = false) {
            guard on else {
                held = live && seal ? held + pass : 0
                if live, seal, drop { (age, low, out, held, coming) = (squeezing + 0.6, 0, 0, 0, false); return }
                if held >= hold, top || awaits { (age, low, out, held, coming) = (0, 0, 0, 0, awaits) }
                return
            }
            if live, drop, coming || out > 0 || age < squeezing { (age, low, out, coming) = (squeezing + 0.6, 0, 0, false); return }
            if live, awaits, !over, coming || age < squeezing - 0.05 {
                (coming, low, age, out) = (true, 0, min(age + pass, squeezing - 0.06), max(out - 2 * pass, 0))
                return
            }
            if coming, live, top, out == 0 { coming = false }
            if coming { // right before a drop there is often nothing to be heard of it, so it takes eight seconds to give up, and none pass while a run-up is heard
                low = climbs ? 0 : low + pass
                if low > 8 || !live || out > 0 { out += pass * (live ? 1 : 2.5) }
                if out >= 2.5 { age = -1 }
                return
            }
            low = top || stays || waits ? 0 : low + pass
            if live, top || stays || awaits, out > 0, !over, !coming { out = max(out - 2 * pass, 0); return } // it changes its mind
            if out > 0 || !live || low > 3 && age > squeezing + Self.flying { out += pass * (live ? 1 : 2.5) } else { age += pass }
            if out >= 2.5 { age = -1 }
        }
    }

    /// One picture of the wallpaper, and its place in points from the upper left corner.
    struct Part { var texture: MTLTexture, place: CGRect, light: Float = 1 }
    /// The wallpaper's own looks: the grid's cell and light, the color of the words, and what a hard track does to the grid.
    struct Ground { var cell: Float, grid: Float, ink: SIMD3<Float>, strain: Float, swell: Float, clock: Float }

    struct Look {
        /// Width, height, cell and light of the grid.
        var size: SIMD4<Float>
        /// Squeeze, flight, the way that was flown, time.
        var move: SIMD4<Float>
        /// Kick, bass, and the grid's strain and swell.
        var force: SIMD4<Float>
        var ink: SIMD4<Float>
        var ages: SIMD4<Float>, forces: SIMD4<Float>
        var colors: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        init(size: SIMD4<Float>, move: SIMD4<Float>, force: SIMD4<Float>, ink: SIMD4<Float>, ages: SIMD4<Float>, forces: SIMD4<Float>, tints c: [SIMD4<Float>]) {
            (self.size, self.move, self.force, self.ink, self.ages, self.forces, colors) = (size, move, force, ink, ages, forces, (c[0], c[1], c[2], c[3], c[4], c[5]))
        }
    }
    /// Columns of the line in half of the ring; both of their ends fit the four kilobytes that a frame may bring along.
    private static let points = 480
    /// Traces of the ring that fly outwards, the points of each, and the seconds between them.
    private static let echoes = 6, steps = 128, pace: Float = 0.13
    /// Everything moves in it, so a dot to a point is sharp enough; each more would cost as much again.
    static let sharp: CGFloat = 1
    let layer = CAMetalLayer()
    private let gpu: MTLDevice, show: MTLRenderPipelineState, light: MTLRenderPipelineState, text: MTLRenderPipelineState, sings: MTLRenderPipelineState
    private let clouds: MTLTexture
    private var sheet: MTLTexture?, letters: [MTLTexture?] = [nil, nil], drawn: [CGImage?] = [nil, nil]
    private(set) var jump = Jump()
    /// The song's words in flight, whether they wait for a drop, whether one just came, and whether there was a kick since the last frame.
    private let chant = Chant()
    private var calm = false, dropped = false, struck = false, near = 3.0
    /// What of the drop is still felt, how many there were, how much the calm holds back, and whether everything holds its breath.
    private var burst: Float = 0, seen = -1, brake: Float = 0, breath = false
    /// The leap into the flight, which is faster than the flight itself; a drop brings it back.
    private var launch: Float = 0
    /// What gathers during the run-up to a drop, and how far the sparks have been drawn in.
    private var charge: Float = 0, inflow: Float = 0
    /// The front that opens the flight: seconds since it left the seal, and the squeeze and the flight that are still there outside of it; the last is the seal's size.
    private var front: Float = 9, before = SIMD3<Float>(0, 0, 1)
    /// The colors of the flight before the calm: a drop has them at once, while the hardness still climbs.
    private var vivid: [SIMD3<Float>] = []
    /// The seal's size: it shrinks with the space, more so before a drop, and leaps up with it.
    /// The rings turn faster in flight, and faster and faster on the way to a drop.
    var spin: Float { 1 + 0.5 * flight + 1.2 * rush * jump.flight + 1.4 * charge * brake }
    var size: Float { swell * (1 - 0.09 * surge) }
    private var swell: Float { opens(before.z, (1 - 0.42 * squeezing) * (1 - 0.16 * charge * brake) * (1 + 0.14 * burst * jump.flight)) }
    private var rush: Float { max(launch, burst * opens(0, 1)) }
    /// A drop throws everything open at once, but not within a single frame: that would be a jerk.
    private var opened: Float = 9
    private func opens(_ from: Float, _ to: Float) -> Float { let t = pow(min(opened / 0.36, 1), 0.75); return from + (to - from) * t * t * (3 - 2 * t) }
    /// At full speed everything trembles a little with the bass, the seal too: in heights of the screen.
    var shake: SIMD2<Float> { SIMD2(sin(time * 61) + 0.6 * sin(time * 97), sin(time * 73 + 1) + 0.6 * sin(time * 109)) * (0.0022 * flight * min(0.25 + bass + beat + rush, 1.6) + 0.0016 * charge * charge * brake) }
    private var trail = [[Float]](repeating: .init(repeating: 0, count: Lens.steps + 1), count: Lens.echoes), left = [Float](repeating: 9, count: Lens.echoes), might = [Float](repeating: 0, count: Lens.echoes), turn = 0, since: Float = 0
    /// In flight the calm slows it down and draws the space in again; a drop throws it open.
    var squeeze: Float { opens(before.x, squeezing) }
    private var squeezing: Float { let c = jump.squeeze, t = brake * jump.flight; return (c + (1 - c) * t) * (1 - 0.4 * burst * jump.flight) }
    var flight: Float { opens(before.y, jump.flight * (1 - 0.94 * brake)) }
    /// The bass steps on the gas: how hard the last kick pushed, and how much of it is felt right now. Between the kicks the flight coasts, or nobody would notice.
    private var gas: Float = 0, surge: Float = 0
    /// Music without a bass flies evenly (0), with one it goes in thrusts (1).
    private var thrust: Float = 0, bassy = false
    private var ages = SIMD4<Float>(repeating: 9), forces = SIMD4<Float>.zero, next = 0
    private var time: Float = 0, far: Float = 0, beat: Float = 0, bass: Float = 0, peak: Float = 0.3, bands = [Float](repeating: 0, count: SoundMeters.pitches)

    private var tints: [SIMD4<Float>] = [], ahead: Float?
    /// What the strip beside the notch needs to fly along.
    var signal: NotchFlight.Signal? {
        guard jump.on, tints.count == 6 else { return nil }
        return .init(gather: jump.ending ? 0 : squeeze * (1 - flight), flight: flight, far: far, time: time, inflow: inflow, beat: beat, bass: bass,
                     push: min(max(surge, 0.55 * (1 - thrust), 0.25 * bass) + 0.4 * rush, 1.3), ending: jump.over, ahead: ahead, tints: tints, bands: bands, at: CACurrentMediaTime())
    }

    init?(_ gpu: MTLDevice?) {
        guard let gpu, let library = try? gpu.makeLibrary(source: Glass.shader + Self.shader + Chant.shader, options: nil), let show = Glass.pipeline(library, "whole", "warp", .bgra8Unorm), let sings = Glass.pipeline(library, "saying", "sings", .bgra8Unorm, (.one, .oneMinusSourceAlpha)) else { return nil }
        func part(_ fragment: String, _ mask: MTLColorWriteMask) -> MTLRenderPipelineState? {
            let all = MTLRenderPipelineDescriptor(), color = all.colorAttachments[0]!
            (all.vertexFunction, all.fragmentFunction, color.pixelFormat, color.writeMask) = (library.makeFunction(name: "part"), library.makeFunction(name: fragment), .bgra8Unorm, mask)
            (color.isBlendingEnabled, color.sourceRGBBlendFactor, color.destinationRGBBlendFactor, color.sourceAlphaBlendFactor, color.destinationAlphaBlendFactor) = (true, .one, .oneMinusSourceColor, .one, .one)
            return try? gpu.makeRenderPipelineState(descriptor: all)
        }
        guard let light = part("light", [.red, .green, .blue]), let text = part("text", .alpha), let clouds = Self.clouds(gpu) else { return nil }
        (self.gpu, self.show, self.light, self.text, self.sings, self.clouds) = (gpu, show, light, text, sings, clouds)
        (layer.device, layer.pixelFormat, layer.isOpaque, layer.isHidden, layer.opacity) = (gpu, .bgra8Unorm, true, true, 0)
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    /// A kick pushes the flight and sends a wave through the space, at most four in a second.
    /// One that was foreseen counts for the real one, which follows at once.
    func kick(_ force: Float, soon: Bool = false) {
        guard jump.on, ages.min() > (soon ? 0.2 : 0.24), !soon || brake < 0.2 else { return } // in the calm before a drop nothing is foreseen
        (beat, struck) = (min(force, 1), true)
        if bassy, setting("acidLurch") { gas = max(gas, 0.5 + 0.5 * beat) }
        (ages[next], forces[next]) = (0, beat)
        next = (next + 1) % 4
    }

    func end() { (jump, sheet, letters, drawn) = (Jump(), nil, [nil, nil], [nil, nil]); chant.clear(); (layer.isHidden, layer.opacity) = (true, 0) }

    func step(_ pass: Float, _ meters: SoundMeters, live: Bool, seal: Bool, top: Bool, stays: Bool, awaits: Bool) {
        let was = jump.on, course = meters.lock.withLock { meters.course }, hears = live && course.settled && setting("acidBrake")
        // A rest only slows the flight down a little; it is held back for the last seconds before a drop.
        let drop = hears && seen >= 0 && course.drops > seen, tension = hears ? max(course.closing, 0.35 * course.lull) : 0, held = SIMD3(squeeze, flight, swell), flew = jump.flight
        (seen, breath, ahead) = (course.drops, hears && course.breath, hears ? course.ahead : nil)
        near = Double(course.ahead ?? course.count.due ?? 3) - 0.3 // it takes a moment to gather
        burst = drop ? max(course.force, 0.7) : burst * exp(-pass / 0.7)
        front += pass
        opened += pass
        gas *= exp(-pass / 0.17)
        surge += (gas * flight - surge) * (1 - exp(-pass / 0.012)) // most of it in the first frame, or it lags behind the kick
        bassy = course.bassy
        thrust += ((bassy ? 1 : 0) - thrust) * (1 - exp(-pass / 0.3))
        let goal = breath ? 1 : hears ? max(course.closing, 0.2 * course.lull) : 0
        charge += (goal - charge) * min(pass / (drop || burst > 0.3 ? 0.1 : 0.5), 1)
        inflow += pass * (breath ? 0.04 : 0.42 + 1.5 * charge)
        brake += (tension - brake) * min(pass / (tension < brake ? 0.07 : 0.2), 1) // a drop is fast, but no jump cut
        jump.away = Float(number("acidAway"))
        jump.step(pass, live: live, seal: seal, top: top && (course.full || !setting("acidBrake")), stays: stays, waits: hears && course.waits, awaits: hears && awaits, climbs: hears && course.runup > 0.3, drop: drop)
        if drop, jump.flight > 0.5 { (beat, ages[next], forces[next], next, before, front) = (1, 0, 1.5, (next + 1) % 4, held, 0); opened = 0 }
        launch = flew == 0 && jump.flight > 0 ? 1 : launch * exp(-pass / 0.8)
        dropped = drop || launch == 1
        if launch == 1, !drop { (before, front) = (SIMD3(squeeze, 0, 1), 0) }
        if was, !jump.on { (sheet, letters, drawn) = (nil, [nil, nil], [nil, nil]); chant.clear() } // the memory goes back
    }

    /// `now`: the place in the song. Only the last seconds before a drop hold back as much as it takes for a line to gather.
    func sing(_ pass: Float, at now: Double, _ lyrics: [LyricLine]) {
        calm = !jump.ending && (jump.waiting || brake > (calm ? 0.3 : 0.45))
        let ways = (UserDefaults.standard.string(forKey: "acidWords") ?? "").split(separator: ",").compactMap { Chant.Way(rawValue: String($0)) }
        chant.step(pass, at: now, lyrics, ways: ways, flies: !calm && flight > 0.5, calm: calm && setting("acidPhrase"), left: near, drop: dropped, kick: struck)
        struck = false
    }

    /// The lowest and the highest place of the sound in each column of the ring.
    private func listen(_ meters: SoundMeters, _ live: Bool, _ pass: Float) -> [SIMD2<Float>] {
        var now = [Float](repeating: 0, count: SoundMeters.pitches), wave = [SIMD2<Float>](repeating: .zero, count: Self.points + 1)
        if live {
            meters.lock.withLock {
                guard meters.rate > 0, meters.written > 4096 else { return }
                now = meters.pitches()
                meters.trace(2600, wide: wave.count) { wave[$0] = SIMD2($1, $2) }
            }
        }
        peak = max(peak * exp(-pass / 4), now.max() ?? 0, 0.3)
        for i in 0..<now.count {
            let goal = pow(now[i] / peak, 1.8)
            bands[i] += (goal - bands[i]) * min(pass / (goal > bands[i] ? 0.03 : 0.16), 1)
        }
        bass = bands[0..<14].reduce(0, +) / 14
        for i in 0..<Self.echoes { left[i] += pass * (setting("acidLurch") ? 1.3 - 0.7 * thrust + 1.3 * surge + 0.8 * rush : 1 + 0.8 * rush) }
        since += pass
        if flight > 0.3, since > Self.pace {
            since = 0
            turn = (turn + 1) % Self.echoes
            let wide = Self.points / Self.steps
            trail[turn] = (0...Self.steps).map { k in // its sharpest place in each piece
                let piece = wave[min(k * Self.points / Self.steps, Self.points - wide)...].prefix(wide + 1), low = piece.map(\.x).min()!, high = piece.map(\.y).max()!
                return high > -low ? high : low
            }
            (left[turn], might[turn]) = (0, min(0.45 + 0.8 * beat + 0.3 * bass, 1.2))
        }
        return wave
    }

    /// `anew`: the pictures have changed since the last frame. `words`: the line that is sung and the next one, in the same places as on the wallpaper.
    func draw(_ parts: [Part], words: [(CGImage?, CGRect)], _ ground: Ground, _ colors: [SIMD3<Float>], _ meters: SoundMeters, live: Bool, tempo: Float, pass: Float, anew: Bool = true) {
        let size = layer.bounds.size, width = Int(layer.drawableSize.width), height = Int(layer.drawableSize.height)
        guard width > 0, height > 0, colors.count == 256 else { return }
        var anew = anew
        if sheet?.width != width || sheet?.height != height { anew = true; sheet = Glass.texture(gpu, .bgra8Unorm, width, height, levels: 6, [.renderTarget, .shaderRead]) }
        guard let sheet, let drawable = layer.nextDrawable(), let commands = MetersView.queue?.makeCommandBuffer() else { return }
        for (i, (image, _)) in words.enumerated() where image !== drawn[i] { (drawn[i], letters[i]) = (image, image.flatMap(load)) }

        var wave = listen(meters, live, pass)
        time += pass
        ages += pass
        beat *= exp(-pass / 0.13)
        let pace = min(max((tempo > 0 ? tempo : 120) / 120, 0.7), 1.5)
        far += pass * (0.02 + flight * (1.9 + 3.2 * rush) * (setting("acidLurch") ? 1.2 * pace * (1 - thrust) + (0.18 * pace + 0.1 * bass) * thrust + 1.9 * surge : 0.4 * pace + 0.5 * bass + 0.6 * beat))

        let all = MTLRenderPassDescriptor()
        (all.colorAttachments[0].texture, all.colorAttachments[0].loadAction, all.colorAttachments[0].storeAction) = (sheet, .clear, .store)
        all.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        if anew, let encoder = commands.makeRenderCommandEncoder(descriptor: all) {
            func put(_ texture: MTLTexture, _ place: CGRect, _ light: Float) {
                var place = SIMD4(Float(place.minX / size.width), Float(place.minY / size.height), Float(place.width / size.width), Float(place.height / size.height)), light = light
                encoder.setVertexBytes(&place, length: 16, index: 0)
                encoder.setFragmentBytes(&light, length: 4, index: 0)
                encoder.setFragmentTexture(texture, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            encoder.setRenderPipelineState(light)
            for part in parts where part.light > 0.01 && part.texture.usage.contains(.shaderRead) { put(part.texture, part.place, part.light) }
            encoder.setRenderPipelineState(text)
            for (i, (_, place)) in words.enumerated() { if let texture = letters[i] { put(texture, place, (i == 0 ? 1 : 0.48) * (1 - jump.flight) * (1 - chant.holds)) } }
            encoder.endEncoding()
        }
        if anew, let blit = commands.makeBlitCommandEncoder() { blit.generateMipmaps(for: sheet); blit.endEncoding() }

        func juice(_ all: [SIMD3<Float>]) -> Float { stride(from: 80, to: 256, by: 35).reduce(0) { $0 + all[$1].max() - all[$1].min() } }
        if vivid.isEmpty || brake < 0.02 && burst < 0.05 || juice(colors) > juice(vivid) { vivid = colors }
        let fresh = SIMD3<Float>(repeating: min(burst * opens(0, 1) * 1.6, 1))
        func color(_ i: Int) -> SIMD4<Float> { let c = simd_mix(colors[80 + i * 35], vivid[80 + i * 35], fresh) / 255; return SIMD4(c / max(c.max(), 0.01), 1) }
        tints = (0..<6).map(color)
        var look = Look(size: SIMD4(Float(size.width), Float(size.height), ground.cell, ground.grid), move: SIMD4(squeeze, flight, far, time), force: SIMD4(beat, bass + 0.7 * rush, ground.strain, ground.swell),
                        ink: SIMD4(ground.ink / 255, ground.clock), ages: ages, forces: forces, tints: tints)
        Glass.paint(commands, drawable.texture, .dontCare) { encoder in
            encoder.setRenderPipelineState(show)
            encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
            encoder.setFragmentBytes(&bands, length: 4 * bands.count, index: 1)
            encoder.setFragmentBytes(&wave, length: 8 * wave.count, index: 2)
            var trail = left + might + trail.flatMap { $0 }
            encoder.setFragmentBytes(&trail, length: 4 * trail.count, index: 3)
            var gate = [SIMD4(shake.x, shake.y, self.size, front < 1 ? 0.12 + 2.6 * pow(front, 1.35) : 9), SIMD4(before.x, before.y, charge * brake, inflow), SIMD4(surge, setting("acidLurch") ? 0.45 * (1 - thrust) : 0, 0, 0)]
            encoder.setFragmentBytes(&gate, length: 48, index: 4)
            encoder.setFragmentTexture(sheet, index: 0)
            encoder.setFragmentTexture(clouds, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            chant.draw(encoder, sings, half: Float(size.width / size.height) / 2, light: SIMD2(min(max(flight * 2 - 0.4, 0), 1), jump.shown), tense: charge * brake, beat: beat, surge: surge, time: time, tints: tints)
        }
        commands.present(drawable)
        commands.commit()
    }

    /// Two different clouds that repeat without a seam: made once, because noise for every dot of every frame is dear.
    private static func clouds(_ gpu: MTLDevice) -> MTLTexture? {
        let side = 256
        var all = [Float](repeating: 0, count: side * side * 2)
        for part in 0..<2 {
            var weight: Float = 0.5
            for octave in 0..<5 {
                let cells = 4 << octave, size = side / cells
                func luck(_ x: Int, _ y: Int) -> Float { let v = sin(Float((x % cells) * 127 + (y % cells) * 311 + octave * 74 + part * 53) * 0.7371) * 43758.547; return v - v.rounded(.down) }
                for y in 0..<side { for x in 0..<side {
                    let (i, j) = (x / size, y / size), u = Float(x % size) / Float(size), v = Float(y % size) / Float(size), a = u * u * (3 - 2 * u), b = v * v * (3 - 2 * v)
                    let top = luck(i, j) + (luck(i + 1, j) - luck(i, j)) * a, low = luck(i, j + 1) + (luck(i + 1, j + 1) - luck(i, j + 1)) * a
                    all[(y * side + x) * 2 + part] += (top + (low - top) * b) * weight
                } }
                weight /= 2
            }
        }
        let texture = Glass.texture(gpu, .rg8Unorm, side, side, .shaderRead, .shared)
        texture?.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: all.map { UInt8(min(max($0, 0), 1) * 255) }, bytesPerRow: side * 2)
        return texture
    }

    private func load(_ image: CGImage) -> MTLTexture? {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data), let texture = Glass.texture(gpu, .rgba8Unorm, image.width, image.height, .shaderRead, .shared) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.bytesPerRow)
        return texture
    }

    static let shader = """
    struct Look { float4 size, move, force, ink, ages, forces, colors[6]; };

    vertex Page part(uint corner [[vertex_id]], constant float4 &place [[buffer(0)]]) {
        float2 c = float2(corner & 1, corner >> 1), at = place.xy + c * place.zw;
        return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), c };
    }
    fragment float4 light(Page page [[stage_in]], constant float &light [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler s(filter::linear);
        return float4(picture.sample(s, page.place).rgb * light, 0);
    }
    fragment float4 text(Page page [[stage_in]], constant float &light [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler s(filter::nearest);
        return picture.sample(s, page.place).a * light;
    }

    static float hash(float x) { x = fract(x * 0.1031 + 0.37); x *= x + 33.33; return fract(x * (x + x)); }
    static float2x2 turn(float a) { float s = sin(a), c = cos(a); return float2x2(float2(c, s), float2(-s, c)); }
    static float3 tint(constant Look &look, float x) { x = min(abs(fract(x) * 2 - 1), 0.999) * 5; return mix(look.colors[int(x)], look.colors[int(x) + 1], fract(x)).rgb; }

    // Where the light that comes to this place set out from: the space is drawn in and twisted around the seal.
    static float2 bend(float2 p, float k) { float r = length(p); return turn(k * 1.5 * exp(-r * 2.6)) * p * (1 + k * 0.42 / (r * r + 0.05)); }

    // A line stays thin on the screen however much the space is squeezed; past that it becomes even light.
    static float net(float2 g, float2 w, float wide) {
        float2 d = abs(fract(g + 0.5) - 0.5) / max(w, 1e-4), l = clamp(wide - d, 0.0, 1.0);
        l = mix(l, clamp(w * 1.6, 0.0, 1.0) * 0.8, smoothstep(0.25, 0.7, w));
        return max(l.x, l.y);
    }
    // The wallpaper's pictures at a place, in heights of the screen from the seal's middle; beyond its sides the line goes on mirrored. The last number is the words' light.
    static float4 picture(constant Look &look, float2 q, texture2d<float> sheet) {
        constexpr sampler s(filter::linear, mip_filter::linear, s_address::mirrored_repeat, t_address::clamp_to_edge, max_anisotropy(2));
        float2 place = q * look.size.y / look.size.xy + float2(0.5, 0.45);
        float squeeze = look.move.x, inside = smoothstep(0.0, 0.05, place.y) * smoothstep(1.0, 0.95, place.y), beyond = step(0.0, place.y) * step(place.y, 1.0);
        return sheet.sample(s, place) * beyond * float4(float3(mix(1.0, inside, min(squeeze * 6, 1.0)) * (1 - 0.25 * squeeze)), step(abs(place.x - 0.5), 0.5) * (1 + squeeze));
    }
    // Its ground and grid.
    static float3 ground(constant Look &look, float2 q) {
        float2 size = look.size.xy, at = q * size.y, up = float2(at.x + size.x * 0.5, size.y * 0.55 - at.y);
        float squeeze = look.move.x, strain = look.force.z * (1 - 0.85 * squeeze), swell = look.force.w, clock = look.ink.w;
        // The same bulge and ripples as on the wallpaper itself.
        float away = length(at) / 430;
        float2 ripple = float2(sin(up.y / 74 + clock * 2.3) + 0.6 * sin(up.y / 31 - clock * 3.7), -sin(up.x / 92 - clock * 1.9) - 0.6 * sin(up.x / 37 + clock * 3.1));
        float2 g = strain <= 0 ? at : at - strain * (at * (0.4 * swell * exp(-away * away)) + ripple * (2.5 + 7 * swell));
        float2 w = float2(length(fwidth(g))) * 0.8;
        float lines = net(g / look.size.z, w / look.size.z, 1.3 + 0.4 * squeeze) * (0.19 + 0.26 * strain + 0.4 * squeeze);
        lines = max(lines, net(g / look.size.z * 2, w / look.size.z * 2, 1.2) * 0.34 * squeeze);
        float2 axis = clamp(1.9 - abs(g) / w, 0.0, 1.0);
        return look.ink.rgb * (max(lines, max(axis.x, axis.y) * (0.34 + 0.26 * strain + 0.2 * squeeze)) * look.size.w + 0.035);
    }

    // Rays: every one belongs to a pitch, from the bass below to the treble above, the same on both sides.
    static float3 rays(constant Look &look, constant float *bands, float2 p, float longer, float hue, float hole, float flown, float heard) {
        float r = length(p), a = atan2(p.y, p.x) / (2 * M_PI_F) + 0.5;
        float3 all = 0;
        for (int i = 0; i < 5; i++) {
            float n = 70 + i * 47, slot = floor(a * n), id = slot + i * 991, x = abs(fract(a * n) - 0.5) * 2;
            float up = 0.5 - 0.5 * sin(((slot + 0.5) / n - 0.5) * 2 * M_PI_F), loud = mix(0.45, bands[clamp(int(up * 57), 0, 63)], heard);
            float wide = (0.3 + 0.5 * hash(id + 3)) * mix(1.0, 0.55, longer) * (0.75 + 0.6 * loud);
            if (x >= wide) continue; // beside the ray it is dark
            float f = fract(hash(id) + flown * (0.35 + 0.65 * hash(id + 5)));
            float head = hole + f * f * f * 1.5, tail = hole + pow(max(f - longer * (0.12 + 0.75 * loud) * (0.5 + hash(id + 9)), 0.0), 3.0) * 1.5 - 0.004;
            if (r <= tail || r >= head + 0.004) continue;
            float across = smoothstep(wide, wide * 0.3, x), along = smoothstep(tail, mix(tail, head, 0.7) + 0.002, r) * smoothstep(head + 0.004, head, r);
            all += mix(tint(look, hue + up * 0.45 + hash(id + 1) * 0.15 + r * 0.2), float3(1), 0.35 * along * along * (0.5 + loud)) * across * along * (0.35 + 0.9 * hash(id + 2)) * smoothstep(0.0, 0.12, f) * (0.3 + 1.5 * loud);
        }
        return all;
    }

    // Glowing gas on the walls of the way: thin fibres and wide clouds at two depths, which rush past; it lights up where the music sounds.
    static float3 gas(constant Look &look, constant float *bands, texture2d<float> clouds, float2 p, float far, float hue, float time) {
        constexpr sampler s(filter::linear, address::repeat);
        float r = max(length(p), 0.02), a = atan2(p.y, p.x) / (2 * M_PI_F) + 0.5, deep = 0.3 / r;
        float2 warped = clouds.sample(s, float2(a * 2, deep * 0.3 + far * 0.35), level(0)).rg - 0.5;
        float2 at = float2(a * 4 + warped.x * 0.3 + deep * 0.12, deep * 0.26 + far * 0.85 + warped.y * 0.2);
        float2 near = clouds.sample(s, at, level(0)).rg * 0.72 + clouds.sample(s, at * 4 + 0.3, level(0)).gr * 0.28;
        float2 back = clouds.sample(s, float2(a * 2 - warped.y * 0.3 - deep * 0.08 + time * 0.004, deep * 0.4 + far * 0.5), level(0)).rg;
        float fibre = pow(1 - abs(near.x * 2.1 - 1), 16.0), veil = smoothstep(0.5, 0.78, near.y), cloud = smoothstep(0.48, 0.8, back.x);
        float up = 0.5 - 0.5 * sin((a - 0.5) * 2 * M_PI_F) , pitch = up * 57;
        int i = clamp(int(pitch), 0, 62);
        float loud = mix(bands[i], bands[i + 1], fract(pitch));
        float3 one = tint(look, hue + up * 0.45 + near.y * 0.35), two = tint(look, hue + 0.35 + back.y * 0.5);
        return (one * (fibre * 1.1 + veil * 0.45) + two * cloud * 0.4) * (0.3 + 1.1 * loud) * smoothstep(0.1, 0.65, r) + two * cloud * veil * 0.25;
    }

    fragment float4 warp(Page page [[stage_in]], constant Look &look [[buffer(0)]], constant float *bands [[buffer(1)]], constant float2 *wave [[buffer(2)]], constant float *trail [[buffer(3)]], constant float4 *gate [[buffer(4)]], texture2d<float> sheet [[texture(0)]], texture2d<float> clouds [[texture(1)]]) {
        float far = look.move.z, time = look.move.w, front = gate[0].w, charge = gate[1].z, drawn = gate[1].w, beat = look.force.x, bass = look.force.y, hue = time * 0.05;
        float2 p = (page.place - float2(0.5, 0.45)) * look.size.xy / look.size.y - gate[0].xy;
        float surge = gate[2].x;
        p /= 1 + surge * 0.34 * smoothstep(0.3, 1.0, length(p)); // the sides rush towards the eye while the middle falls back
        float r = length(p), a = atan2(p.y, p.x);
        // Outside of the front the space is as it was before the leap; the front pushes it away.
        float half_ = abs(atan2(p.x, p.y)) / M_PI_F, at = half_ * \(points);
        int i = clamp(int(at), 0, \(points) - 1);
        float edge = front + (wave[i].x + wave[i].y) * 0.03 * min(front, 1.0), inside = smoothstep(edge + 0.03, edge - 0.03, r);
        float squeeze = mix(gate[1].x, look.move.x, inside), flight = mix(gate[1].y, look.move.y, inside);
        bool leaps = front < 5;
        float z = (1 + 0.04 * beat) * gate[0].z, rim = 0.44 * z + 0.03;
        // Kicks run outwards from the rim and push the space ahead of them.
        float3 pushed = 0;
        float2 moved = p;
        if (leaps) moved -= p / max(r, 0.01) * 0.12 * exp(-max(r - edge, 0.0) * 9) * (1 - inside);
        for (int n = 0; n < 4; n++) {
            float age = look.ages[n];
            if (age > 1.2) continue; // it has left the screen
            float x = r - rim - age * (0.35 + 1.5 * age), much = look.forces[n] * exp(-age * 2.2) * squeeze;
            moved -= p / max(r, 0.01) * exp(-x * x * 260) * much * 0.03;
            pushed += tint(look, hue + n * 0.17 + abs(a) / M_PI_F * 0.4) * (exp(-abs(x) * 130) + 0.35 * exp(-abs(x) * 26) * step(x, 0.0)) * much * 1.3 * (1 - 0.75 * flight);
        }
        float k = squeeze * (1 + 0.16 * beat * (1 - flight)), apart = 0.007 * squeeze;
        float2 from = bend(moved, k);
        float4 seen = picture(look, from, sheet);
        // Red and blue bend a little differently.
        float3 l = seen.rgb;
        if (leaps || look.move.y < 0.98) l.rb = float2(picture(look, bend(moved, k * (1 - apart)), sheet).r, picture(look, bend(moved, k * (1 + apart)), sheet).b);
        l += (look.ink.rgb * 0.8 + 0.2) * seen.a + ground(look, from);
        l *= 1 + squeeze * (0.4 + 1.6 * exp(-r * 3));
        l *= (1 - 0.9 * flight) / max(1.0, max(l.r, max(l.g, l.b))); // the brightest keeps its color instead of turning white
        // Sparks are drawn in along a spiral, then the rays rush out.
        float2 spiral = turn(squeeze * 2.1 * exp(-r * 2.2) + 0.35 * log(r + 0.05)) * p;
        if (flight < 1 && r > 0.36 * z) l += rays(look, bands, spiral, 0.08 + 0.14 * squeeze + 0.25 * charge, hue + 0.15, 0, -drawn - squeeze * 0.9, 0.5) * squeeze * (1 - flight) * smoothstep(0.36 * z, 0.5 * z, r) * (0.7 + 0.9 * charge);
        if (flight > 0 && r > rim) l += rays(look, bands, bend(p, 0.35 * squeeze) * 0.62, flight * (0.8 + 1.5 * max(surge, gate[2].y)), hue, 0.12, far, 1) * flight * (1.25 + 0.5 * bass) * smoothstep(rim, rim + 0.05, r);
        if (flight > 0 && r > rim) { // hair-thin and much faster ones close by: they are what speed is seen by
            float around = (a / (2 * M_PI_F) + 0.5) * 520, id = floor(around), f = fract(hash(id + 7) + far * (1.3 + 1.4 * hash(id + 31))), head = rim + f * f * 1.4, tail = rim + pow(max(f - 0.22 - 0.5 * surge, 0.0), 2.0) * 1.4;
            if (r <= head && r > tail && hash(id + 3) >= 0.45) l += mix(tint(look, hue + hash(id) * 0.6), float3(1), 0.45) * smoothstep(0.45, 0.1, abs(fract(around) - 0.5)) * smoothstep(tail, head, r) * flight * smoothstep(rim, 0.75, r) * (0.3 + 0.2 * min(bass, 1.3) + 0.5 * surge);
        }
        if (flight > 0 && r > rim) l += gas(look, bands, clouds, bend(p, 0.35 * squeeze) * 0.62, far, hue, time) * flight * (1 + 0.6 * bass + 0.5 * beat) * smoothstep(rim, rim + 0.08, r);
        l += pushed;
        l *= 1 - 0.8 * squeeze * smoothstep(rim, rim - 0.05, r);
        if (flight > 0 && r < rim) { // far ahead, behind the seal, everything turns into a whirl
            constexpr sampler s(filter::linear, address::repeat);
            float turned = a / (2 * M_PI_F) + 0.5, deep = log(r + 0.03);
            float2 one = clouds.sample(s, float2(turned * 2 + deep * 0.55 - time * 0.03, deep * 0.35 + far * 0.25), level(0)).rg;
            float2 two = clouds.sample(s, float2(turned * 4 + deep * 0.8 - time * 0.05, deep * 0.7 + far * 0.4), level(0)).rg;
            float arm = pow(smoothstep(0.3, 0.8, one.x), 1.5) + 0.6 * pow(1 - abs(two.y * 2.1 - 1), 8.0);
            l += tint(look, hue + 0.2 + one.y * 0.5) * arm * flight * 0.42 * (0.7 + 0.6 * bass) * smoothstep(rim, rim - 0.12, r);
            l += float3(1) * step(0.985, hash(floor(turned * 160) + floor(deep * 14 + far * 1.2) * 193)) * smoothstep(0.5, 0.1, length(float2(fract(turned * 160), fract(deep * 14 + far * 1.2)) - 0.5)) * flight * 0.55;
        }
        // The rim of light is the oscilloscope's own line, bent to a ring: dense columns with a white hot core. It is the same on both sides, so it closes.
        float swing = 0.05 + 0.035 * flight;
        float2 one = wave[i], two = wave[i + 1];
        float low = rim + min(one.x, two.y) * swing - 0.0012, high = rim + max(one.y, two.x) * swing + 0.0012, off = max(max(low - r, r - high), 0.0), loud = min(max(abs(one.x), abs(one.y)) * 1.3, 1.0);
        float lit = mix(0.6 + 0.4 * sin(a * 2 + time * 2), 1.0, flight);
        float3 hot = tint(look, hue + 0.1 + half_ * 0.55 + loud * 0.2);
        l = l * (1 - 0.75 * exp(-off * 90) * squeeze) + (mix(hot, float3(1), 0.25 + 0.5 * loud) * exp(-off * 700) * 0.95 + hot * (exp(-off * 60) * 0.5 + exp(-off * 14) * 0.28 * (0.6 + bass))) * min(squeeze * (1 + 0.9 * flight), 1.0) * lit * (1 + 0.4 * beat);
        // All the light that was drawn in gathers around the seal before a drop.
        l += (hot * exp(-abs(r - rim) * 9) * 0.55 + mix(hot, float3(1), 0.6) * exp(-abs(r - rim) * 60) * 0.5) * charge * charge * (0.85 + 0.15 * sin(time * 31));
        if (leaps) { // the front itself is the oscilloscope's line, too
            float d = abs(r - edge), fades = smoothstep(1.3, 0.3, front);
            l += (mix(hot, float3(1), 0.6) * exp(-d * 170) + tint(look, hue + 0.1 + half_ * 0.55) * (exp(-d * 26) * 0.55 + 0.35 * exp(-max(edge - r, 0.0) * 7) * inside * smoothstep(rim, rim + 0.1, r))) * fades;
        }
        // Its traces fly outwards and grow as they come closer.
        if (flight > 0) for (int e = 0; e < \(echoes); e++) {
            float age = trail[e], out = rim + age * 0.22 + age * age * 1.9;
            if (age > 0.78 || abs(r - out) > 0.16) continue;
            float k = half_ * \(steps);
            int j = clamp(int(k), 0, \(steps) - 1);
            constant float *line = trail + \(2 * echoes) + e * \(steps + 1);
            float v = mix(line[j], line[j + 1], fract(k)), slope = (line[j + 1] - line[j]) * \(steps) / M_PI_F * swing / rim, d = abs(r - out - v * swing * out / rim) / sqrt(1 + slope * slope);
            float wide = 1 + 3 * age;
            l += tint(look, hue + 0.1 + half_ * 0.55 + age * 0.5) * (exp(-d * 420 / wide) + 0.3 * exp(-d * 48)) * trail[\(echoes) + e] * smoothstep(0.0, 0.08, age) * smoothstep(0.78, 0.35, age) * flight * 0.85;
        }
        return float4(min(l, 1.0) + grain(page.at.xy), 1);
    }
    """
}
