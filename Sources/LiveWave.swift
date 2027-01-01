import AudioToolbox
import Foundation
import os

/// Splits sound into four bands, bass to treble, and reports how loud each one is next to its own recent peak.
struct BandMeter {
    /// A band-pass filter (RBJ cookbook, constant peak gain).
    private struct Filter {
        var b0: Float, a1: Float, a2: Float
        var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

        init(center: Float, rate: Float) {
            let w = 2 * Float.pi * center / rate, alpha = sin(w) / 1.6 // Q = 0.8
            (b0, a1, a2) = (alpha / (1 + alpha), -2 * cos(w) / (1 + alpha), (1 - alpha) / (1 + alpha))
        }

        mutating func apply(_ x: Float) -> Float {
            let y = b0 * (x - x2) - a1 * y1 - a2 * y2
            (x2, x1, y2, y1) = (x1, x, y1, y)
            return y
        }
    }

    private var filters: [Filter] = []
    private var rate: Float = 0
    private var peaks: [Float] = [0, 0, 0, 0]
    /// Music carries much less energy in the treble; these even the bars out.
    private let weights: [Float] = [1, 1.3, 2.5, 4]

    /// Levels from 0 to 1, or nil for silence.
    mutating func feed(_ samples: UnsafeBufferPointer<Float>, channels: Int, rate: Float) -> [Float]? {
        let frames = samples.count / max(channels, 1)
        guard frames > 0, rate > 0 else { return nil }
        if rate != self.rate {
            self.rate = rate
            filters = [80, 350, 1400, 6000].map { Filter(center: min($0, rate * 0.4), rate: rate) }
        }
        var energy: [Float] = [0, 0, 0, 0]
        for frame in 0..<frames {
            var sample: Float = 0
            for channel in 0..<channels { sample += samples[frame * channels + channel] }
            for i in 0..<4 {
                let band = filters[i].apply(sample / Float(channels))
                energy[i] += band * band
            }
        }
        let loudness = zip(energy, weights).map { ($0 / Float(frames)).squareRoot() * $1 }
        guard let loudest = loudness.max(), loudest > 1e-4 else { return nil }
        // Peaks fade over a few seconds, so quiet tracks move as much as loud ones.
        let fade = exp(-Float(frames) / rate / 4)
        let top = max(loudest, (peaks.max() ?? 0) * fade)
        return (0..<4).map { i in
            peaks[i] = max(loudness[i], peaks[i] * fade, top * 0.5)
            return pow(loudness[i] / peaks[i], 0.8)
        }
    }
}

/// Hears the beats: the moments when bass, middle and treble get louder at once, looked for every 2.7 ms.
/// It keeps the pulse of the last eight seconds: on it a soft hit is enough, beside it only a hard one counts. Dense tracks hide their kicks from a plain threshold.
// shortcut: tuned on eight real mixes and synthetic kicks (scratch test, 149 of 182 beats, about 10 ms late); look at `easy` and `hard` if a track is heard wrongly.
struct BeatMeter {
    /// The rise of each 8 ms, eight seconds of them.
    private static let pace = 125.0, kept = 1000, chunk = 128, weights: [Float] = [1, 0.8, 0.35]
    private var slow: [Float] = [0, 0, 0], tops: [Float] = [0, 0, 0], level: [Float] = [0, 0, 0], usual: [Float] = [-7, -7, -7], crest: [Float] = [1e-3, 1e-3, 1e-3]
    private var filled = 0, rise: Float = 0, most: Float = 0.6, quiet: Float = 1, ready = true, clock = 0.0
    /// `clicks`: the same of the middle alone.
    private var curve = [Float](repeating: 0, count: BeatMeter.kept), clicks = [Float](repeating: 0, count: BeatMeter.kept), click: Float = 0, at = 0
    /// Seconds between two beats, when one of them was and how strong they are.
    private(set) var pulse: (period: Double, phase: Double, strength: Float)?
    /// Seconds since a beat whose bass has not come yet: the click of a kick runs ahead of it.
    private var waiting: Float?
    /// The latest kick, how well the kicks keep to the pulse, and which of its beats was looked at last.
    private var struck = -9.0, sure = 0, looked = -9.0
    /// The beats of the last bars, and the one that was told ahead of time last.
    private var heard: [(at: Double, force: Float)] = [], told = -9.0, checked = -9.0, missed = -99.0

    /// How strong the beat is that is due within `lead` seconds, each told once: a kick on the pulse while they keep to it, or one that came at the same place in the last two bars.
    mutating func foresees(_ lead: Double) -> Float? {
        guard let pulse, lead > 0 else { return nil }
        let next = pulse.phase + ((clock - pulse.phase) / pulse.period).rounded(.up) * pulse.period
        if next - clock <= lead, next - looked > pulse.period / 2 {
            looked = next
            // Where the kicks end one is told in vain, not a second.
            sure = abs(next - pulse.period - struck) < 0.06 ? min(sure + 1, 4) : max(sure - 2, 0)
            // A beat that was left out of the last bar, with its neighbours there, will be again.
            func came(_ back: Double) -> Bool { heard.contains { abs($0.at - next + back * pulse.period) < 0.06 } }
            if sure > 2, next - told > 0.2, came(4) || !came(5) || !came(3) { told = next; return 1 }
        }
        // Broken beats leave the pulse, but they repeat, too. If one that was told did not come, the pattern is not trusted for two bars.
        if clock > told + 0.06, checked != told {
            checked = told
            if !heard.contains(where: { abs($0.at - told) < 0.06 }) { missed = told }
        }
        guard checked == told, clock > missed + 8 * pulse.period, let last = heard.last else { return nil }
        for bar in [4 * pulse.period, 8 * pulse.period] {
            for one in heard where one.at + bar > clock && one.at + bar - clock <= lead && one.at + bar - told > 0.2 && one.at + bar - last.at > 0.2 {
                guard heard.contains(where: { abs($0.at + bar - one.at) < 0.025 }) else { continue }
                told = one.at + bar
                return one.force
            }
        }
        return nil
    }

    /// `found` gets the strength of a beat: 1 for a kick, less for claps, hats and what falls beside the pulse.
    mutating func feed(_ samples: UnsafeBufferPointer<Float>, channels: Int, rate: Float, _ found: (Float) -> Void) {
        guard channels > 0, rate > 0 else { return }
        let low = 1 - exp(-2 * Float.pi * 130 / rate), high = 1 - exp(-2 * Float.pi * 2600 / rate)
        for frame in 0..<samples.count / channels {
            var x: Float = 0
            for channel in 0..<channels { x += samples[frame * channels + channel] / Float(channels) }
            x = x.isFinite ? min(max(x, -8), 8) : 0 // one broken sample would stay in the filters for good
            slow[0] += low * (x - slow[0]); slow[1] += low * (slow[0] - slow[1]); slow[2] += high * (x - slow[2])
            tops[0] = max(tops[0], abs(slow[1])); tops[1] = max(tops[1], abs(slow[2] - slow[0])); tops[2] = max(tops[2], abs(x - slow[2]))
            filled += 1
            guard filled == Self.chunk else { continue }
            if let force = step(Float(Self.chunk) / rate) {
                if force >= 1 { struck = clock }
                heard.append((clock, force))
                heard.removeAll { $0.at < clock - 12 } // four bars at 90 a minute
                found(force)
            }
            (filled, tops) = (0, [0, 0, 0])
        }
    }

    private mutating func step(_ pass: Float) -> Float? {
        var now: Float = 0, middle: Float = 0
        for i in 0..<3 {
            level[i] = max(tops[i], level[i] * exp(-pass / (i == 0 ? 0.03 : 0.012)))
            crest[i] = max(level[i], crest[i] * exp(-pass / 6))
            let loud = log(level[i] + crest[i] * 0.03 + 1e-4)
            now += Self.weights[i] * max(loud - usual[i], 0)
            if i == 1 { middle = min(max(loud - usual[i], 0), 2) }
            usual[i] += (loud - usual[i]) * (1 - exp(-pass / (loud > usual[i] ? 0.05 : 0.02)))
        }
        now = min(now, 2) // music that starts out of silence would drown the next beats
        clock += Double(pass)
        click = max(click, middle)
        quiet += pass
        rise = max(rise, now)
        if clock * Self.pace >= Double(at + 1) {
            curve[at % Self.kept] = rise
            clicks[at % Self.kept] = click
            (at, rise, click) = (at + 1, 0, 0)
            if at % 50 == 0, at > 300 { listen() }
        }
        most = max(now, most * exp(-pass / 2), 0.35)
        let bass = level[0] > crest[0] * 0.27
        if let waited = waiting {
            guard bass || waited > 0.012 else { waiting = waited + pass; return nil }
            waiting = nil
            return bass ? 1 : 0.5
        }
        var need = 0.6 * most, near = true
        if let pulse {
            let turns = (clock - pulse.phase) / pulse.period, off = (turns - turns.rounded()) * pulse.period
            near = off > -0.028 && off < 0.052
            need = pulse.strength * (near ? off < 0 ? 0.65 : 0.3 : 1.2)
            if !near, (turns.rounded(.up) - turns) * pulse.period < 0.25 { need = .infinity } // the beat itself would be lost
        }
        if now < min(need, most) * 0.5 { ready = true }
        guard ready, now > need, quiet > (near && pulse != nil ? 0.22 : 0.25) else { return nil } // at most four a second on average, so it never turns into a strobe
        (ready, quiet) = (false, 0)
        if near, !bass { waiting = 0; return nil }
        return near ? 1 : 0.5
    }

    /// Which gap the rises repeat at best, then its exact length and place.
    private mutating func listen() {
        // The clicks count twice: bass between the kicks gets louder just as suddenly, but it has none.
        let n = min(at, Self.kept), rises = (0..<n).map { curve[(at - n + $0) % Self.kept] }, attacks = (0..<n).map { clicks[(at - n + $0) % Self.kept] }, both = zip(rises, attacks).map { $0 + $1 }, mean = both.reduce(0, +) / Float(n), x = both.map { $0 - mean }
        func like(_ lag: Int) -> Float {
            zip([1, 2, 4], [Float(1), 0.7, 0.5]).reduce(0) { sum, one in
                let far = lag * one.0
                guard far < n - 100 else { return sum }
                return sum + one.1 * (0..<n - far).reduce(Float(0)) { $0 + x[$1] * max(x[$1 + far], x[min($1 + far + 1, n - 1)]) } / Float(n - far)
            }
        }
        let marks = (40...83).map { ($0, like($0)) } // 90 to 188 beats a minute
        guard mean > 1e-3, let top = marks.max(by: { $0.1 < $1.1 }), top.1 > 0 else { pulse = nil; return }
        let first = Double(at - n) / Self.pace
        var best = (score: Float(0), gap: 0.0, from: 0), kept = best
        /// How strong the beats are on average, the late ones above all.
        func score(_ gap: Double, _ from: Double, _ rises: [Float]) -> Float {
            var sum: Float = 0, all: Float = 0, t = from
            while Int(t) + 1 < n {
                let i = Int(t), fresh = 0.4 + 0.6 * Float(i) / Float(n)
                sum += fresh * max(rises[i], rises[i + 1])
                all += fresh
                t += gap
            }
            return sum / all
        }
        func fit(_ lag: Double) -> (score: Float, gap: Double, from: Int) {
            var best = (score: Float(0), gap: 0.0, from: 0)
            for gap in stride(from: max(lag - 1, 32), through: lag + 1.2, by: 0.1) {
                for from in 0..<Int(gap) {
                    let score = score(gap, Double(from), both)
                    if score > best.score { best = (score, gap, from) }
                    // The same pulse as before: it does not hop to the offbeat for a little more.
                    if let pulse, score > kept.score, abs(gap / Self.pace - pulse.period) < 0.012 {
                        let off = (first + Double(from + 1) / Self.pace - pulse.phase) / pulse.period
                        if abs(off - off.rounded()) * pulse.period < 0.03 { kept = (score, gap, from) }
                    }
                }
            }
            return best
        }
        best = fit(Double(top.0))
        // Every third half-beat repeats well too, but there kicks and the bass between them take turns.
        if top.0 >= 48 { let faster = fit(Double(top.0) * 2 / 3); if faster.score > best.score * 1.25 { best = faster } }
        if kept.score * 1.35 > best.score { best = kept }
        // Up to 234 a minute: as strong a beat half-way in between means that it is twice as fast, but only with the same click. Bass between the kicks has none.
        // Still faster ones would flash more than four times a second.
        if best.gap >= 64 {
            let from = Double(best.from), twice = score(best.gap / 2, from, both)
            /// How strong the ones in between are next to the others.
            func between(_ all: Float, _ beats: Float) -> Float { 2 * all / max(beats, 1e-3) - 1 }
            let was = pulse.map { $0.period < 0.31 } ?? false
            if between(twice, best.score) > (was ? 0.7 : 0.9), between(score(best.gap / 2, from, attacks), score(best.gap, from, attacks)) > (was ? 0.5 : 0.9) { (best.score, best.gap) = (twice, best.gap / 2) }
        }
        // The place of the latest beat, so that a small error in the gap does not add up.
        let last = Double(best.from) + ((Double(n - 1 - best.from) / best.gap).rounded(.down)) * best.gap
        pulse = best.score > 1.7 * mean ? (best.gap / Self.pace, first + (last + 1) / Self.pace, score(best.gap, Double(best.from), rises)) : nil
    }
}

/// Listens to what the Mac plays through a Core Audio tap. The sound is measured in memory and never kept.
/// Without the system audio permission macOS delivers silence, which reads the same as "nothing to show".
final class LiveWave {
    /// Called on the main queue: four levels, or nil when there is no sound to follow.
    var onLevels: ([Float]?) -> Void = { _ in }
    /// Called on the main queue with the strength of each beat.
    var onBeat: (Float) -> Void = { _ in }
    /// Called on the main queue a moment before a beat, so that a picture is there together with its sound.
    var onSoon: (Float) -> Void = { _ in }
    /// How much later than the player says the song is heard, with the shift that the user has set.
    var onLate: (Double) -> Void = { _ in }

    /// The strip of meters measures the same sound in its own way.
    var meters: SoundMeters?

    private let queue = DispatchQueue(label: "local.notchcore.wave", qos: .userInteractive)
    /// The sound arrives on a queue of its own: stopping waits for the last portion, which on the same queue would wait for the stop, forever.
    private let sound = DispatchQueue(label: "local.notchcore.sound", qos: .userInteractive)
    // Used only on `queue`.
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?
    /// Seconds of silence to put up with before listening anew.
    private var patience = 2.0
    // Used only on `sound`.
    private var meter = BandMeter(), beats = BeatMeter()
    private var lastSound = 0.0, lastReport = 0.0, silent = true
    /// Sound that is not heard yet, and for how many seconds it is held back.
    private var held: [Float] = [], delay = 0.0, age = 0.0
    /// How much earlier than heard a kick has to be drawn: the speakers do not wait for the pictures.
    var lead = 0.0

    func start() { queue.async { self.open() } }
    func stop() { queue.async { self.patience = 2; self.close() } }
    func restart() { queue.async { if self.procedure != nil { self.patience = 2; self.close(); self.open() } } }

    private func open() {
        guard procedure == nil else { return }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return close() }

        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else { return close() }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notchcore", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device) == noErr else { return close() }
        // Smaller portions come sooner; the usual 512 samples are 11 ms. It is the tap's own device, the speakers keep theirs.
        Self.write(device, kAudioDevicePropertyBufferFrameSize, UInt32(256))
        let rate = Float(format.mSampleRate)
        let status = AudioDeviceCreateIOProcIDWithBlock(&procedure, device, sound) { [weak self] now, input, time, _, _ in
            let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).first
            guard let self, let buffer, let data = buffer.mData else { return }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            self.age = (Double(AudioConvertHostTimeToNanos(now.pointee.mHostTime)) - Double(AudioConvertHostTimeToNanos(time.pointee.mHostTime))) / 1e9
            self.hold(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count), channels: Int(buffer.mNumberChannels), rate: rate)
        }
        adjust()
        guard status == noErr, AudioDeviceStart(device, procedure) == noErr else { return close() }
        sound.sync { lastSound = ProcessInfo.processInfo.systemUptime }
        watch(tap)
    }

    /// A tap opened while the Mac switches to headphones can stay silent for good; only a new one hears the music.
    private func watch(_ current: AudioObjectID) {
        queue.asyncAfter(deadline: .now() + patience) { [weak self] in
            guard let self, self.procedure != nil, self.tap == current else { return }
            self.adjust() // headphones tell their delay only after a moment, and the setting may have changed
            if ProcessInfo.processInfo.systemUptime - self.sound.sync(execute: { self.lastSound }) < self.patience {
                self.patience = 2
                return self.watch(current)
            }
            self.patience = min(self.patience * 2, 30) // real silence is not worth a new tap every two seconds
            self.close()
            self.open()
        }
    }

    private func close() {
        if let procedure {
            AudioDeviceStop(device, procedure)
            AudioDeviceDestroyIOProcID(device, procedure)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        (procedure, device, tap) = (nil, AudioObjectID(kAudioObjectUnknown), AudioObjectID(kAudioObjectUnknown))
        sound.sync {
            (meter, beats, held) = (BandMeter(), BeatMeter(), [])
            report(nil)
        }
    }

    private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ value: T) -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain), value = value, size = UInt32(MemoryLayout<T>.size)
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return value
    }
    private static func write(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: UInt32) {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), value = value
        AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    /// How many seconds pass until the sound that the tap has just seen leaves the speakers or headphones, by the device's own word.
    static func lateness() -> Double {
        let all = kAudioObjectPropertyScopeGlobal, out = kAudioObjectPropertyScopeOutput
        let device = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, all, AudioObjectID(kAudioObjectUnknown)), rate = read(device, kAudioDevicePropertyNominalSampleRate, all, 0.0)
        guard rate > 0 else { return 0 }
        let stream = read(device, kAudioDevicePropertyStreams, out, AudioObjectID(kAudioObjectUnknown)) // the first of them
        let frames = [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyBufferFrameSize].reduce(read(stream, kAudioStreamPropertyLatency, all, UInt32(0))) { $0 + read(device, $1, out, UInt32(0)) }
        return Double(frames) / rate
    }
    /// What the pictures need themselves: to notice a beat, to draw it and to reach the screen.
    private static let own = 0.045
    // shortcut: at most a second, so AirPlay with its two stays out of step; hold the sound longer and let `watch` know if somebody plays there.
    static func delay(_ lateness: Double, shift: Double) -> Double { min(max(lateness - own + shift, 0), 1) }
    static func lead(_ lateness: Double, shift: Double) -> Double { min(max(own - lateness - shift, 0), 0.08) }

    /// Called on `queue`: headphones without a wire play later than the tap hears, and the pictures have to wait for them.
    private func adjust() {
        let late = Self.lateness(), shift = number("soundShift") / 1000, new = Self.delay(late, shift: shift), portion = Self.read(device, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, UInt32(0))
        DispatchQueue.main.async { self.onLate(min(late + shift, 1)) }
        sound.async {
            self.lead = Self.lead(late, shift: shift)
            guard abs(new - self.delay) > 0.004 || self.lastReport == 0 else { return }
            self.delay = new
            Logger(subsystem: "local.notchcore", category: "sound").notice("portion \(portion), output late by \(late * 1000) ms, tap by \(self.age * 1000) ms, held for \(new * 1000) ms")
        }
    }

    /// Passes on what is old enough.
    func hold(_ samples: UnsafeBufferPointer<Float>, channels: Int, rate: Float) {
        let keep = Int(delay * Double(rate)) * channels
        if keep == 0, held.isEmpty { return measure(samples, channels: channels, rate: rate) }
        held += samples
        let ready = held.count - keep
        guard ready > 0 else { return }
        held.withUnsafeBufferPointer { measure(.init(rebasing: $0[..<ready]), channels: channels, rate: rate) }
        held.removeFirst(ready)
    }

    func measure(_ samples: UnsafeBufferPointer<Float>, channels: Int, rate: Float) {
        meters?.feed(samples, channels: channels, rate: rate)
        let levels = meter.feed(samples, channels: channels, rate: rate), now = ProcessInfo.processInfo.systemUptime
        beats.feed(samples, channels: channels, rate: rate) { beat in
            if levels != nil { DispatchQueue.main.async { self.onBeat(beat) } }
        }
        if levels != nil, let force = beats.foresees(lead) { DispatchQueue.main.async { self.onSoon(force) } }
        if let pulse = beats.pulse, let meters { meters.lock.withLock { meters.pulse = Float(60 / pulse.period) } }
        if let levels {
            lastSound = now
            guard now - lastReport >= 0.03 else { return } // 30 updates a second; Core Animation fills in the rest
            lastReport = now
            report(levels)
        } else if now - lastSound > 1 {
            report(nil)
        }
    }

    private func report(_ levels: [Float]?) {
        if levels == nil, silent { return }
        silent = levels == nil
        DispatchQueue.main.async { self.onLevels(levels) }
    }
}
