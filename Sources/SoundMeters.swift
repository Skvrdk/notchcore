import Accelerate
import simd
import Foundation

private func space(_ count: Int) -> UnsafeMutablePointer<Float> {
    let memory = UnsafeMutablePointer<Float>.allocate(capacity: count)
    memory.initialize(repeating: 0, count: count)
    return memory
}

/// What a hard track does to the colors: how hard it is, how far beyond pure colors it goes, and to which side a kick has just swung them.
struct Heat: Equatable {
    var hard: Float, over: Float = 0, swing: Float = 0
    init(_ hard: Float, force: Float = 0, swing: Float = 0) {
        let x = min(max((hard - 0.45) / 0.35, 0), 1)
        (self.hard, over, self.swing) = (hard, x * x * (3 - 2 * x) * force, swing)
    }
}

/// Measures the sound for the strip of meters. Fed on the audio queue and read by the view, always under `lock`.
// shortcut: lengths are in samples and suit 44.1 and 48 kHz; at 96 kHz and up the bass gets coarser. Resample if that ever matters.
final class SoundMeters {
    /// Steps a second; each one is a column of the spectrogram and of the waveform.
    static let pace = 240.0
    static let rows = 200, columns = 512, size = 2048, low: Float = 30, high: Float = 18000
    /// The spectrogram is this many steps behind the sound: its window has to pass the moment first.
    static let delay = 8
    private static let kept = 16384, slots = 16

    struct Column { var top: Float = 0, bottom: Float = 0, color: UInt32 = 0 }

    let lock = NSLock()
    /// The last samples; index them with `at`.
    let left = space(SoundMeters.kept), right = space(SoundMeters.kept)
    let picture = UnsafeMutablePointer<UInt32>.allocate(capacity: SoundMeters.columns * SoundMeters.rows)
    private(set) var wave = [Column](repeating: Column(), count: SoundMeters.columns)
    /// How loud each frequency is now, and its slowly fading peak.
    let spectrum = space(SoundMeters.size / 2), peaks = space(SoundMeters.size / 2)
    private(set) var rate: Float = 0, written = 0, step = 0
    private(set) var loudness: Float = -70, needle: Float = 0
    /// Brings the loudest sound of the last seconds to full height. Players turn loud tracks down, and the pictures would hardly move.
    private(set) var gain: Float = 1
    private var crest: Float = 0
    /// From 0 for a lone piano to 1 for metal and hard techno. It outlives a pause: the next sounds correct it.
    private(set) var hardness: Float = 0
    /// For how many seconds the track has been close to the top, and how many bring it all the way up.
    private var grind: Float = 0
    private static let wear: Float = 6
    /// Beats a minute, 0 until it is known.
    private(set) var tempo: Float = 0
    /// The same by the beat meter, up to 234; it keeps up with fast tracks, but the course is tuned to `tempo`. Set and read it under `lock`.
    var pulse: Float = 0
    /// Whether it rests, runs up to a drop or drops.
    private(set) var course = Course()
    /// What is known of this track from the last time.
    private(set) var recall = Recall()
    /// How much louder the bass, the middle and the treble got in each sixtieth of a second of the last eight seconds, and what they are compared with.
    private var onsets = [Float](repeating: 0, count: 480), tide: [Float] = [0, 0, 0], ebb: [Float] = [-7, -7, -7]
    /// The deepest bass of this sixtieth of a second, without the drums above it.
    private var ground: Float = 0
    /// Peak level of each channel in decibels.
    private(set) var levels: [Float] = [-60, -60]
    private(set) var loudest: (hertz: Float, decibels: Float) = (0, -90)

    private var viewers = 0, next = 0.0
    private let dft = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(SoundMeters.size), .FORWARD)!
    private let window = space(SoundMeters.size), slope = space(SoundMeters.size), ramp = space(SoundMeters.size), sound = space(SoundMeters.size), silence = space(SoundMeters.size)
    private let re = space(SoundMeters.size), im = space(SoundMeters.size), inRe = space(SoundMeters.size), inIm = space(SoundMeters.size), timeRe = space(SoundMeters.size), timeIm = space(SoundMeters.size)
    private let heat = space(SoundMeters.slots * SoundMeters.rows)
    private var squares = [Float](repeating: 0, count: Int(SoundMeters.pace) * 3)
    /// The steps that hardness looks back on: 0.6 s. The loudness meter's own 3 s would miss short changes.
    private static let recent = Int(pace) * 3 / 5
    /// The highest peak of each twentieth of a second in the last three seconds, the one that is being measured, and how dirty the last 0.6 s were.
    private var tops = [Float](repeating: 0, count: 60), apex: Float = 0, dirts = [Float](repeating: -60, count: 12)
    private var volume: Float = 0
    /// Low-pass filters for the waveform's color and the loudness filter's memory, then the envelopes of bass, middle and treble.
    private var split: [[Float]] = [], weigh: [[Float]] = [], shelf: [Float] = [], cut: [Float] = []
    private(set) var bands: [Float] = [0, 0, 0]

    /// Black, purple, magenta, red, amber, almost white.
    static let colors = ramp([[0, 0, 0], [66, 0, 107], [204, 0, 184], [255, 56, 26], [255, 173, 31], [255, 250, 225]]).map(pack)
    /// Six stops to 256 shades.
    static func ramp(_ stops: [SIMD3<Float>]) -> [SIMD3<Float>] {
        (0..<256).map { index in
            let x = Float(index) / 255 * 5, k = min(Int(x), 4)
            return stops[k] + (stops[k + 1] - stops[k]) * (x - Float(k))
        }
    }
    /// Which of `colors` it is.
    static let shades = Dictionary(zip(colors, UInt32(0)...255), uniquingKeysWith: max)
    static func pack(_ c: SIMD3<Float>) -> UInt32 { UInt32(c.x) | UInt32(c.y) << 8 | UInt32(c.z) << 16 | 255 << 24 }
    static func color(_ x: Float) -> UInt32 { colors[x > 0 ? Int(min(x, 1) * 255) : 0] }

    init() {
        for i in 0..<Self.size {
            let turn = 2 * Float.pi * Float(i) / Float(Self.size)
            window[i] = 0.5 - 0.5 * cos(turn)
            slope[i] = .pi / Float(Self.size) * sin(turn)
            ramp[i] = window[i] * Float(i - Self.size / 2)
        }
        clear()
    }

    func at(_ index: Int) -> Int { index & (Self.kept - 1) }

    /// A new track: what the last one was like says nothing about its drops.
    func turn() { lock.withLock { course = Course() } }

    /// Which track plays (nil: nothing is to be remembered) and where it is.
    func follow(_ key: String?, at position: Double, plays: Bool) {
        let last: Recall? = lock.withLock {
            let new = key != recall.key || recall.again(position), last = recall
            if new { recall = Recall(key) }
            recall.locate(position, plays: plays)
            return new ? last : nil
        }
        guard let last else { return }
        Recall.turn(last, key) { [weak self] known in self?.lock.withLock { if self?.recall.key == key { self?.recall.known = known } } }
    }

    /// Nothing is measured while nobody looks.
    func watch(_ on: Bool) {
        lock.withLock {
            if on, viewers == 0 { clear() }
            viewers += on ? 1 : -1
        }
    }

    private func clear() {
        for memory in [left, right] { memory.update(repeating: 0, count: Self.kept) }
        for memory in [spectrum, peaks] { memory.update(repeating: 0, count: Self.size / 2) }
        heat.update(repeating: 0, count: Self.slots * Self.rows)
        picture.initialize(repeating: 255 << 24, count: Self.columns * Self.rows)
        wave = wave.map { _ in Column() }
        squares = squares.map { _ in 0 }
        (written, step, next, rate, loudness, needle, volume) = (0, 0, 0, 0, -70, 0, 0)
        (gain, crest, apex, grind) = (1, 0, 0, 0)
        (tops, dirts) = (tops.map { _ in 0 }, dirts.map { _ in -60 })
        course = Course()
        (tempo, pulse, onsets, tide, ebb) = (0, 0, onsets.map { _ in 0 }, [0, 0, 0], [-7, -7, -7])
        (levels, loudest, bands) = ([-60, -60], (0, -90), [0, 0, 0])
    }

    func feed(_ samples: UnsafeBufferPointer<Float>, channels: Int, rate: Float) {
        lock.lock()
        defer { lock.unlock() }
        guard viewers > 0, channels > 0, rate > 0 else { return }
        if rate != self.rate { tune(rate) }
        for frame in 0..<samples.count / channels {
            // One broken sample would stay in the filters for good.
            let l = samples[frame * channels], r = channels > 1 ? samples[frame * channels + 1] : l
            left[at(written)] = l.isFinite ? min(max(l, -8), 8) : 0
            right[at(written)] = r.isFinite ? min(max(r, -8), 8) : 0
            written += 1
            if Double(written) >= next + Double(rate) / Self.pace {
                measure(from: Int(next))
                next += Double(rate) / Self.pace
            }
        }
    }

    /// An oscilloscope: the lowest and the highest sample in each column of the last `length` samples. Returns the sample it starts with. Call it under `lock`.
    @discardableResult func trace(_ length: Int, wide: Int, _ add: (Int, Float, Float) -> Void) -> Int? {
        guard written > length + 3600, wide > 0 else { return nil }
        // The last time the bass went up through zero: starting there, the wave stands still instead of running.
        func sound(_ index: Int) -> Float { (left[at(index)] + right[at(index)]) / 2 }
        let ease = 1 - exp(-2 * Float.pi * 120 / max(rate, 1)), from = written - length
        var start = from - 800, bass: Float = 0
        for index in from - 2800..<from - 200 {
            let before = bass
            bass += ease * (sound(index) - bass)
            if before < 0, bass >= 0, index > from - 2200 { start = index }
        }
        let each = Float(length) / Float(wide)
        for i in 0..<wide {
            var low: Float = 2, high: Float = -2
            // Shares a sample with the next column, so the line has no gaps.
            for index in Int(Float(i) * each)...Int(Float(i + 1) * each) { let x = sound(start + index); (low, high) = (min(low, x), max(high, x)) }
            add(i, max(low * gain, -1), min(high * gain, 1))
        }
        return start
    }

    /// How high the sound is around a sample, from 0.5 for bass to 1 for treble: what colors the waveform. Call it under `lock`.
    func tone(at sample: Int) -> Float {
        let middle = step - Int(Double(written - sample) * Self.pace / Double(max(rate, 1))), steps = max(middle - 4, 0)...max(min(middle + 4, step - 1), 0)
        guard steps.count > 0, step > 0 else { return 0.5 }
        return steps.reduce(0) { $0 + max(Float(Self.shades[wave[$1 % Self.columns].color] ?? 0) / 255, 0.5) } / Float(steps.count)
    }

    private func tune(_ rate: Float) {
        self.rate = rate
        next = Double(written)
        split = [[0, 0, 0, 0], [0, 0, 0, 0]]
        weigh = [[0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0]]
        // The two filters of ITU-R BS.1770, the standard behind LUFS.
        func turn(_ hertz: Float, _ q: Float) -> (k: Float, a0: Float, back: [Float]) {
            let k = tan(.pi * hertz / rate), a0 = 1 + k / q + k * k
            return (k, a0, [2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0])
        }
        let high = turn(1681.9745, 0.70717525), v = pow(10, Float(3.9998438) / 20), b = pow(v, 0.49966678)
        let bend = b * high.k / 0.70717525, square = high.k * high.k
        shelf = [(v + bend + square) / high.a0, 2 * (square - v) / high.a0, (v - bend + square) / high.a0] + high.back
        cut = turn(38.13547, 0.50032705).back
    }

    private func measure(from start: Int) {
        analyze()
        let count = Float(max(written - start, 1))
        let slow = 1 - exp(-2 * Float.pi * 200 / rate), fast = 1 - exp(-2 * Float.pi * 2600 / rate), deep = 1 - exp(-2 * Float.pi * 90 / rate)
        crest *= exp(-1 / Float(Self.pace) / 8)
        var top: Float = 0, bottom: Float = 0, floor: Float = 0, loud: [Float] = [0, 0, 0], energy: Float = 0, weighted: Float = 0
        for channel in 0..<2 {
            let samples = channel == 0 ? left : right
            var s = split[channel], w = weigh[channel], peak: Float = 0
            for index in start..<written {
                let x = samples[at(index)]
                s[0] += slow * (x - s[0]); s[1] += slow * (s[0] - s[1]); s[2] += fast * (x - s[2]); s[3] += deep * (s[1] - s[3])
                floor = max(floor, abs(s[3]))
                loud[0] = max(loud[0], abs(s[1])); loud[1] = max(loud[1], abs(s[2] - s[1])); loud[2] = max(loud[2], abs(x - s[2]))
                (top, bottom, peak) = (max(top, x), min(bottom, x), max(peak, abs(x)))
                energy += x * x
                let y = shelf[0] * x + shelf[1] * w[0] + shelf[2] * w[1] - shelf[3] * w[2] - shelf[4] * w[3]
                let z = y - 2 * w[2] + w[3] - cut[0] * w[4] - cut[1] * w[5]
                (w[1], w[0], w[3], w[2], w[5], w[4]) = (w[0], x, w[2], y, w[4], z)
                weighted += z * z
            }
            (split[channel], weigh[channel]) = (s, w)
            crest = max(crest, peak)
            apex = max(apex, peak)
            levels[channel] = max(levels[channel] - 20 / Float(Self.pace), 20 * log10(peak + 1e-5))
        }
        // Down at once, so nothing is cut off; up slowly, so a quiet passage still looks quiet.
        let goal = min(0.97 / max(crest, 0.001), 6)
        gain = min(gain + (goal - gain) * 0.01, goal)
        squares[step % squares.count] = weighted / count
        loudness = -0.691 + 10 * log10(vDSP.mean(squares) + 1e-9)
        // Two equal steps, so the needle glides like a real one: about 300 ms to get there.
        let ease = 1 - exp(-1 / Float(Self.pace) / 0.065)
        volume += ((energy / 2 / count).squareRoot() - volume) * ease
        needle += (volume - needle) * ease

        bands = [max(loud[0] * 1.75, bands[0] * 0.92), max(loud[1] * 1.15, bands[1] * 0.88), max(loud[2] * 2.2, bands[2] * 0.84)]
        let (bass, middle, treble) = (bands[0] * bands[0], bands[1] * bands[1] * 1.3, bands[2] * bands[2] * 1.6)
        let tone = (0.56 * bass + 0.78 * middle + treble) / (bass + middle + treble + 1e-6)
        wave[step % Self.columns] = Column(top: min(top, 1), bottom: max(bottom, -1), color: Self.color(max(tone, 0.5)))
        step += 1
        for i in 0..<3 { tide[i] = max(tide[i], loud[i]) }
        ground = max(ground, floor)
        if step % 4 == 0 {
            let now = tide.map { log($0 + 1e-3) }
            onsets[step / 4 % onsets.count] = zip(now, ebb).reduce(0) { $0 + max($1.0 - $1.1, 0) }
            let (deep, ahead) = (ground * 2.5, recall.step(ground * 2.5, tide[1] * 1.15, tide[2] * 2.2, hardness)), drops = course.drops
            course.step(deep, tide[1] * 1.15, tide[2] * 2.2, tempo: tempo, ahead: ahead)
            if course.drops > drops, ahead == nil { recall.note() }
            (ebb, tide, ground) = (now, [0, 0, 0], 0)
        }
        if step % 240 == 0, step >= 960 { tempo = Self.tempo(Array(onsets[(step / 4 + 1) % onsets.count..<onsets.count] + onsets[0..<(step / 4 + 1) % onsets.count])) ?? tempo }
        if step % 12 == 0, step > Self.recent { judge() }
    }

    /// The double of an oscilloscope's line (lowest and highest place of each column): it repeats its shape wholly over it (`side` 1) or under it (-1), so that dense music does not tangle them in the middle.
    static func double(_ line: [SIMD2<Float>], _ side: Float, _ jolt: Float) -> [SIMD2<Float>] {
        var rim = line.map { min(max(($0 * side).max(), 0), 1) } // slopes gently from peak to peak
        for i in rim.indices.dropFirst() { rim[i] = max(rim[i], rim[i - 1] - 0.012) }
        for i in rim.indices.dropLast().reversed() { rim[i] = max(rim[i], rim[i + 1] - 0.012) }
        let far = Int(5 + 34 * jolt) * Int(side)
        return line.indices.map { i in
            let shape = simd_clamp(line[min(max(i + far, 0), line.count - 1)] * side, SIMD2(repeating: -0.8), SIMD2(repeating: 0.8))
            let y = side * (rim[i] + (1 - rim[i]) * (0.45 + 0.45 * shape + 0.18 * jolt))
            return SIMD2(y.min(), y.max())
        }
    }

    /// Hard music is squeezed up to its own peak and dirty: noise and distortion fill the gaps between the notes. Neither depends on the volume.
    // shortcut: tuned on five real tracks (the densest, metal, comes to -6 dB) and 26 loops; adjust the ranges if others land in the wrong place.
    private func judge() {
        let turn = step / 12
        tops[turn % tops.count] = apex
        apex = 0
        let peak = tops.max()!, power = (1...Self.recent).reduce(Float(0)) { $0 + squares[(step - $1) % squares.count] } / Float(Self.recent)
        let dense = -0.691 + 10 * log10(power + 1e-9) - 20 * log10(peak + 1e-5), bins = Int(300 * Float(Self.size) / rate)..<Int(8000 * Float(Self.size) / rate)
        var logs: Float = 0, sum: Float = 0
        for k in bins { let power = spectrum[k] * spectrum[k] + 1e-12; logs += log(power); sum += power }
        // One moment says little: a drum fills every gap, and the next instant they are empty again. Silence says nothing.
        if sum > peak * peak * 1e-7 { dirts.removeFirst(); dirts.append(10 * log10(exp(logs / Float(bins.count)) * Float(bins.count) / sum)) }
        let dirt = vDSP.mean(dirts), now = peak < 0.002 ? 0 : Self.hard(dense, dirt)
        // One that hammers on without a rest works its way up to the top.
        grind = min(max(grind + (now > 0.85 ? 0.05 : -0.1), 0), Self.wear)
        let goal = now > 0.7 ? now + (1 - now) * grind / Self.wear : now, off = abs(goal - hardness)
        // Follows a drop at once and a quiet part soon, but a beat's own ups and downs hardly at all.
        let haste = min(max((off - 0.06) / 0.2, 0), 1), time = 1.5 + ((goal > hardness ? 0.2 : 0.5) - 1.5) * haste
        hardness += (goal - hardness) * (1 - exp(-0.05 / time))
    }

    /// The beat between 92 and 184 a minute at which the onsets (sixty a second) repeat best, or nil if they do not repeat.
    // shortcut: half and double time are guessed by that range alone; weigh in the bass if a track lands an octave off.
    static func tempo(_ onsets: [Float]) -> Float? {
        // Blurred a little: a beat that falls between two of the sixtieths would look weaker than a wrong one that does not.
        let soft = onsets.indices.map { i in (-2...2).reduce(Float(0)) { $0 + onsets[min(max(i + $1, 0), onsets.count - 1)] * Float(3 - abs($1)) } / 9 }
        let mean = vDSP.mean(soft), x = soft.map { $0 - mean }, all = vDSP.sumOfSquares(x)
        guard all > 1e-3 else { return nil }
        let same = (0...160).map { lag in vDSP.dot(x[0..<(x.count - lag)], x[lag...]) / all * Float(x.count) / Float(x.count - lag) }
        func like(_ lag: Float) -> Float { let k = Int(lag); return same[k] + (same[k + 1] - same[k]) * (lag - Float(k)) }
        let marks = (92...184).map { beats in let lag = 3600 / Float(beats); return (Float(beats), like(lag) + 0.7 * like(2 * lag) + 0.5 * like(4 * lag) + 0.7 * like(lag / 2)) }
        guard let best = marks.max(by: { $0.1 < $1.1 }), best.1 > 0.25 else { return nil }
        return best.0
    }

    static func hard(_ dense: Float, _ dirt: Float) -> Float {
        func share(_ x: Float, _ low: Float, _ high: Float) -> Float { min(max((x - low) / (high - low), 0), 1) }
        let x = (share(dense, -12, -6.3) * share(dirt, -18, -4)).squareRoot()
        return x > 0.7 ? min(0.7 + (x - 0.7) * 1.36, 1) : x // real drops as hard as they get come to 0.92 and must reach the top; below 0.7 nothing changes
    }

    /// The spectrum, and a spectrogram with every bit of energy moved to its true pitch and moment: thin threads instead of blurred bands.
    private func analyze() {
        let n = Self.size, half = n / 2, size = Float(n), count = vDSP_Length(n)
        for i in 0..<n {
            let index = written - n + i
            sound[i] = index < 0 ? 0 : (left[at(index)] + right[at(index)]) / 2
        }
        vDSP_vmul(sound, 1, ramp, 1, inRe, 1, count)
        vDSP_DFT_Execute(dft, inRe, silence, timeRe, timeIm)
        // Two real signals in one transform: the window and its slope.
        vDSP_vmul(sound, 1, window, 1, inRe, 1, count)
        vDSP_vmul(sound, 1, slope, 1, inIm, 1, count)
        vDSP_DFT_Execute(dft, inRe, inIm, re, im)

        let octaves = log(Self.high / Self.low), middle = step - Int((size / 2 / rate * Float(Self.pace)).rounded())
        var best: Float = 0
        loudest = (0, -90)
        for k in 1..<half {
            let m = n - k, a = (re[k] + re[m]) / 2, b = (im[k] - im[m]) / 2, da = (im[k] + im[m]) / 2, db = (re[m] - re[k]) / 2
            let power = a * a + b * b, value = power.squareRoot() / (size / 4)
            spectrum[k] += (value - spectrum[k]) * (value > spectrum[k] ? 0.5 : 0.045)
            peaks[k] = max(peaks[k] * 0.9985, spectrum[k])
            guard power > 1e-7 else { continue }
            let hertz = (Float(k) - (db * a - da * b) / power * size / (2 * .pi)) * rate / size
            guard hertz > Self.low, hertz < Self.high else { continue } // rumble can come out as zero or less, which is no pitch
            if value > best { best = value; loudest = (hertz, 20 * log10(value)) }
            let row = min(Int(log(hertz / Self.low) / octaves * Float(Self.rows)), Self.rows - 1)
            let shift = min(max((timeRe[k] * a + timeIm[k] * b) / power / rate * Float(Self.pace), -2), 2)
            let slot = (middle + Int(shift.rounded()) + Self.slots * 4) % Self.slots
            heat[slot * Self.rows + row] += power / (size * size / 16) * pow(hertz / 1000, 0.6)
        }
        let done = step - Self.delay, slot = (done + Self.slots) % Self.slots
        guard done >= 0 else { return }
        for row in 0..<Self.rows {
            let energy = heat[slot * Self.rows + row] * gain * gain
            picture[done % Self.columns * Self.rows + Self.rows - 1 - row] = Self.color((10 * log10(energy + 1e-9) + 58) / 60)
            heat[slot * Self.rows + row] = 0
        }
    }
}
