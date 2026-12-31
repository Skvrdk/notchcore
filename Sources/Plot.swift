import AppKit
import simd

/// The graph beside a formula, another kind for each derivation, in the order of `Formula.courses`.
/// It draws itself line by line and then goes on moving with the sound.
final class Plot {
    let layer = CALayer()
    private let axes = CAShapeLayer(), area = CAShapeLayer(), second = CAShapeLayer(), line = CAShapeLayer(), marks = CAShapeLayer(), dots = CAShapeLayer()
    private var kind = -1, wave = Formula.Wave(high: 0, hertz: 55), coming: (kind: Int, wave: Formula.Wave)?
    private var age: Float = 0, time: Float = 0, seen: Float = 0
    /// How far the derivation is, how many circles roll and how finely the area is divided (both on their way there), how far the butterfly has flown.
    var part = 0
    private var circles: Float = 1, fine: Float = 2, aim: Float = 2, held: Float = 0, flown: Float = 0
    /// What the last steps of a derivation add to its graph, from 0 to 1, and the rings on their way: when and where each one began, and its color.
    private var late: Float = 0, rings: [(born: Float, x: Float, odd: Bool)] = []

    init() {
        for one in [axes, area, second, line, marks, dots] { (one.fillColor, one.contentsScale, one.lineJoin) = (nil, 2, .round); layer.addSublayer(one) }
        (axes.lineWidth, second.lineWidth, line.lineWidth, marks.lineWidth) = (1.3, 1.6, 2.2, 1.6)
        (axes.strokeColor, marks.strokeColor, dots.fillColor) = (CGColor(gray: 1, alpha: 0.38), CGColor(gray: 1, alpha: 0.75), CGColor(gray: 1, alpha: 1))
        (layer.shadowOffset, layer.shadowRadius, layer.shadowOpacity) = (.zero, 7, 0.8)
        layer.opacity = 0
    }

    /// The old graph goes before the new one begins.
    func begin(_ kind: Int, _ wave: Formula.Wave) { coming = (kind, wave) }
    func clear() { (kind, coming, seen, layer.opacity) = (-1, nil, 0, 0) }

    /// Pendulums on both sides of the longest one, each a little faster and shorter than the one before: they start together, run apart into waves and meet again.
    static let pendulums = 9, meeting: Float = 9.5
    static func swing(_ i: Int, _ time: Float) -> Float { cos(2 * .pi * Float(7 + i) * time / meeting) }

    /// Where what sounds is at a time, as a part of the width, and how long a ring lives.
    private static let life: Float = 2.6
    private static func source(_ time: Float) -> Float { 0.17 * sin(time * 0.6) }

    /// How often the two sines of the figure swing, by the tone that sounds.
    static func knot(_ hertz: Float) -> (Float, Float) { [(3, 2), (4, 3), (5, 4), (5, 3)][((Int((12 * log2(hertz / 440)).rounded()) % 4) + 4) % 4] }

    /// The strongest tone, slowed down to three swings a second, with the others that sound beside it, wound around a circle `speed` times a second, and where the middle of the wound line lies.
    static func wound(_ at: Float, _ speed: Float, _ mates: [SIMD2<Float>] = []) -> SIMD2<Float> {
        let all = mates.reduce(SIMD2(cos(6 * .pi * at), 1)) { $0 + $1.y * SIMD2(cos(6 * .pi * $1.x * at), 1) }, far = 0.5 + 0.5 * all.x / all.y
        return far * SIMD2(cos(2 * .pi * speed * at), sin(2 * .pi * speed * at))
    }
    static func weight(_ speed: Float, _ mates: [SIMD2<Float>] = []) -> SIMD2<Float> { (0..<160).reduce(SIMD2<Float>.zero) { $0 + wound(Float($1) / 40, speed, mates) } / 160 }
    /// The weight at each speed: every tone that sounds has its peak.
    private var found: [Float] = []

    /// Lorenz's butterfly.
    static let flight: [SIMD3<Float>] = {
        var at = SIMD3<Float>(1, 1, 20), out: [SIMD3<Float>] = []
        for _ in 0..<9000 {
            at += 0.006 * SIMD3(10 * (at.y - at.x), at.x * (28 - at.z) - at.y, at.x * at.y - 8 / 3 * at.z)
            out.append(at)
        }
        return out
    }()

    /// The columns under half a wave: on the way to a finer division each one still has something of the wider column it was cut from.
    static func columns(_ fine: Float) -> [Float] {
        let level = max(fine.rounded(.up), 1), way = Formula.ease(fine - level + 1), count = Int(pow(2, level))
        func high(_ i: Int, _ count: Int) -> Float { sin((Float(i) + 0.5) / Float(count) * .pi) }
        return (0..<count).map { high($0 / 2, count / 2) * (1 - way) + high($0, count) * way }
    }

    func step(_ pass: Float, cell: Float, hop: Float, ink: CGColor, faint: CGColor, other: CGColor, kick: Bool) {
        (age, time) = (age + pass, time + pass)
        if let new = coming {
            seen = max(seen - pass / 0.25, 0)
            if seen == 0 { (kind, wave, coming, age) = (new.kind, new.wave, nil, 0); (circles, fine, aim, held, flown) = (1, 2, 2, 0, 0); (late, rings) = (0, []); found = kind == 4 ? (0...120).map { simd_length(Self.weight(1.5 + Float($0) / 40, wave.mates)) } : [] }
        } else { seen = min(seen + pass / 0.2, 1) }
        guard kind >= 0 else { return }
        circles += ([1, 2, 3, 6][min(part, 3)] - circles) * (1 - exp(-pass / 0.35))
        late = min(max(late + (part >= [0: 4, 3: 2, 5: 3][kind, default: 99] ? pass : -pass) / 1.1, 0), 1)
        // A ring starts with every kick, or by itself when there is none for long.
        if kind == 2, age > 0.3, age - (rings.last?.born ?? -9) > (kick ? 0.25 : 0.9) { rings.append((age, Self.source(age) * cell * 4, rings.last?.odd != true)) }
        rings.removeAll { age - $0.born > Self.life }
        // Every kick cuts the columns in two; when they are as fine as it goes, it joins them again.
        held += pass
        if kick, held > 0.9, age > 1.2 { (aim, held) = (fine > aim - 0.1 && aim >= 6 ? 5 : aim <= 2 ? 3 : aim + (fine > aim ? -1 : 1), 0) }
        fine += min(max(aim - fine, -pass / 0.5), pass / 0.5)
        flown += pass * (150 + 220 * min(hop, 1))
        layer.opacity = seen
        layer.shadowColor = ink
        (line.strokeColor, second.strokeColor, area.fillColor) = (ink, other, faint)
        line.lineWidth = kind == 5 || kind == 10 ? 1.1 : kind == 4 || kind == 8 ? 1.6 : 2.2
        second.lineWidth = kind == 9 || kind == 10 ? 1.1 : 1.6
        draw(cell * 4, cell * 1.05, min(hop, 1))
    }

    private func draw(_ w: Float, _ h: Float, _ hop: Float) {
        let p = Formula.ease(age / 1.1), left = -w / 2, pitch = min(max(log2(wave.hertz / 55), -0.5), 6)
        let axes = CGMutablePath(), area = CGMutablePath(), second = CGMutablePath(), line = CGMutablePath(), marks = CGMutablePath(), dots = CGMutablePath()
        var dashed = true
        func at(_ x: Float, _ y: Float) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
        func curve(_ path: CGMutablePath, _ from: Float, _ to: Float, _ by: Float = 2, _ f: (Float) -> Float) {
            guard to > from else { return }
            path.move(to: at(from, f(from)))
            for x in stride(from: from + by, to: to, by: by) { path.addLine(to: at(x, f(x))) }
            path.addLine(to: at(to, f(to)))
        }
        func stroke(_ path: CGMutablePath, _ a: CGPoint, _ b: CGPoint) { path.move(to: a); path.addLine(to: b) }
        /// Things with depth are seen a little from above and turn slowly to and fro.
        func deep(_ x: Float, _ y: Float, _ z: Float, _ yaw: Float) -> CGPoint {
            let far = z * cos(yaw) - x * sin(yaw), near = 1 - far / 1100
            return at((x * cos(yaw) + z * sin(yaw)) * near, y * near + far * 0.16)
        }
        func dot(_ at: CGPoint, _ size: CGFloat = 3.5) { dots.addEllipse(in: CGRect(x: at.x - size, y: at.y - size, width: 2 * size, height: 2 * size)) }
        switch kind {
        case 0:
            // The power of e is a screw, the sine is what is seen of it from the side. In the last step a second screw turns the other way, and their depths cancel out.
            let long = w, r = h * 0.31 * (0.86 + 0.14 * hop), yaw = 0.74 + 0.16 * sin(time * 0.3), end = long / 2, start = end - long * p, count = Int(long * p / 3) + 1
            func angle(_ x: Float) -> Float { (x - end) * (0.05 + 0.004 * pitch) + time * 2.4 }
            func along(_ i: Int, _ side: Float) -> CGPoint { let x = min(start + Float(i) * 3, end); return deep(x, r * sin(angle(x)), r * side * cos(angle(x)), yaw) }
            stroke(axes, deep(start, 0, 0, yaw), deep(end, 0, 0, yaw))
            line.addLines(between: (0...count).map { along($0, 1) })
            marks.addLines(between: (0...count).map { along($0, 0) })
            let grown = Int(Float(count) * Formula.ease(late))
            if grown > 1 { second.addLines(between: (count - grown...count).map { along($0, -1) }) }
            axes.addLines(between: (0...40).map { let a = Float($0) / 20 * .pi; return deep(end, r * sin(a) * p, r * cos(a) * p, yaw) })
            for side: Float in late > 0.5 ? [1, -1] : [1] {
                let tip = along(count, side)
                stroke(marks, deep(end, 0, 0, yaw), tip)
                dot(tip)
            }
            dashed = false
        case 1:
            let top = h * 0.48, half = w * 0.42 * p, last = Self.pendulums - 1, clock = max(age - 1, 0)
            stroke(axes, at(-half - 12, top), at(half + 12, top))
            func ball(_ k: Int, _ clock: Float) -> CGPoint {
                // A period is as long as the root of the length.
                let i = abs(k), string = h * 0.94 * pow(7 / Float(7 + i), 2) * Formula.ease(age / 0.9 - 0.4 * Float(i) / Float(last)), lean = (0.55 + 0.12 * hop) * Self.swing(i, clock)
                return at(half * Float(k) / Float(last) + Float(k.signum()) * string * sin(lean) * 0.7, top - string * cos(lean) + string * sin(lean) * 0.16)
            }
            let balls = (-last...last).map { ball($0, clock) }
            for (k, one) in zip(-last...last, balls) { stroke(axes, at(half * Float(k) / Float(last), top), one); dot(one, 4) }
            line.addLines(between: balls)
            second.addLines(between: (-last...last).map { ball($0, max(clock - 0.16, 0)) }) // where they have just been
            dashed = false
        case 2:
            // What sounds glides to and fro: before it the rings come closer together, behind it they are farther apart.
            let flat: Float = 0.3, fast = w * 0.34 / Self.life, here = Self.source(age) * w, low = -h * 0.08
            stroke(axes, at(left, low), at(left + w * p, low))
            for one in rings {
                let old = age - one.born, r = old * fast, x = one.x, open = .pi * Formula.ease((1 - old / Self.life) / 0.35)
                // It goes away by closing its arc.
                for side: Float in [0, .pi] {
                    (one.odd ? line : second).addLines(between: (0...30).map { let a = side + open / 2 * (Float($0) / 15 - 1); return at(x + r * cos(a), low + r * flat * sin(a)) })
                }
            }
            let ball = at(here, low + h * (0.1 + 0.34 * hop) * p)
            stroke(marks, at(here, low), ball)
            dot(ball, 5)
            // One length of the wave.
            let edges = rings.map { $0.x + (age - $0.born) * fast }
            if edges.count > 2 {
                let (a, b) = (edges[edges.count - 3], edges[edges.count - 2]), y = -h * 0.47
                stroke(marks, at(a, y), at(b, y))
                for x in [a, b] { stroke(marks, at(x, y - 5), at(x, y + 5)); stroke(axes, at(x, y), at(x, low)) }
            }
            dashed = false
        case 3:
            // Two tones are two screws. Added up they are one, which swells and shrinks as often as they meet.
            let long = w * 0.94, r = h * 0.2 * (0.88 + 0.12 * hop), yaw = 0.42 + 0.18 * sin(time * 0.3), way = Formula.ease(late * 1.5), end = left * 0.94 + long * p, count = Int(long * p / 2.5) + 1, apart = h * 0.26 * (1 - way)
            func screw(_ x: Float, _ much: Float) -> SIMD2<Float> { let a = x * much + time * much * 30; return SIMD2(sin(a), cos(a)) * r }
            for (path, own, its, side) in [(line, Float(0.115), Float(0.088), Float(1)), (second, 0.088, 0.115, -1)] where side > 0 || way < 1 {
                path.addLines(between: (0...count).map { let x = min(left * 0.94 + Float($0) * 2.5, end), to = screw(x, own) + screw(x, its) * way; return deep(x, to.x + side * apart, to.y, yaw) })
            }
            // The body it swells in.
            let grown = max(late * 3 - 2, 0)
            if grown > 0 {
                for x in stride(from: left * 0.94, through: left * 0.94 + long * grown, by: 13) {
                    let far = simd_length(screw(x, 0.115) + screw(x, 0.088))
                    second.addLines(between: (0...20).map { let a = Float($0) / 10 * .pi; return deep(x, far * sin(a), far * cos(a), yaw) })
                }
            }
            dashed = false
        case 4:
            // What Fourier's integral does: where the speed of winding meets the tone, the middle of the line leaves the centre.
            let r = h * 0.47, middle = left + r + 12, from = middle + r + 40, wide = w / 2 - from, tall = 0.85 / max(found.max() ?? 1, 0.05), speed = 3 + 1.25 * sin(time * 0.42), size = 0.92 + 0.08 * hop
            for turn: Float in [0, .pi / 2] { let to = SIMD2(cos(turn), sin(turn)) * r * 1.08 * p; stroke(axes, at(middle - to.x, -to.y), at(middle + to.x, to.y)) }
            stroke(axes, at(from, -h * 0.42), at(from + wide * p, -h * 0.42))
            stroke(axes, at(from, -h * 0.42), at(from, -h * 0.42 + h * 0.9 * p))
            line.addLines(between: (0...max(Int(380 * p), 1)).map { let to = Self.wound(Float($0) / 95, speed, wave.mates) * r * size; return at(middle + to.x, to.y) })
            second.addLines(between: (0...max(Int(120 * p), 1)).map { at(from + wide * Float($0) / 120, h * (self.found[$0] * tall - 0.42)) })
            dashed = false
            guard p >= 1 else { break }
            let weight = Self.weight(speed, wave.mates), here = at(middle + weight.x * r * 2, weight.y * r * 2), there = at(from + wide * (speed - 1.5) / 3, h * (simd_length(weight) * tall - 0.42))
            for one in [here, there] { dots.addEllipse(in: CGRect(x: one.x - 4, y: one.y - 4, width: 8, height: 8)) }
        case 5:
            // A squared sine is a row of true squares; the mean is one beam as long as the row, half as large as the largest of them.
            let long = w * 0.8, high = h * 0.6 * (0.85 + 0.15 * hop), yaw = 0.62 + 0.14 * sin(time * 0.3), count = 34, low = -h * 0.3
            func frame(_ x: Float, _ side: Float) -> [CGPoint] { [(0, 0), (side, 0), (side, side), (0, side), (0, 0)].map { deep(x, low + $0.0, $0.1 - high / 2, yaw) } }
            stroke(axes, deep(-long / 2, low, -high / 2, yaw), deep(-long / 2 + long * p, low, -high / 2, yaw))
            for i in 0..<count where Float(i) / Float(count) < p {
                let x = long * (Float(i) / Float(count - 1) - 0.5), one = frame(x, high * abs(sin(x * (0.021 + 0.002 * pitch) - time * 1.1)))
                line.addLines(between: one)
                area.addLines(between: one)
            }
            if late > 0 {
                let a = frame(-long / 2, high / Float(2).squareRoot()), b = frame(long * (Formula.ease(late) - 0.5), high / Float(2).squareRoot())
                for side in [a, b] { second.addLines(between: side) }
                for k in 0..<4 { stroke(second, a[k], b[k]) }
            }
            dashed = false
        case 6:
            // Circles roll on circles, one more with each term of the sum.
            let r = h * 0.36 * (0.9 + 0.12 * hop), middle = left + h * 0.68, from = middle + h * 0.7, turn = time * 1.5
            func sum(_ turn: Float, _ draws: Bool = false) -> SIMD2<Float> {
                var to = SIMD2<Float>.zero
                for k in 0..<6 {
                    let odd = Float(2 * k + 1), far = r / odd * min(max(circles - Float(k), 0), 1), was = to
                    guard far > 0.3 else { break }
                    to += far * SIMD2(cos(odd * turn), sin(odd * turn))
                    if draws {
                        axes.addEllipse(in: CGRect(x: CGFloat(middle + was.x - far * p), y: CGFloat(was.y - far * p), width: CGFloat(2 * far * p), height: CGFloat(2 * far * p)))
                        stroke(marks, at(middle + was.x, was.y), at(middle + to.x, to.y))
                    }
                }
                return to
            }
            let tip = sum(turn, true)
            stroke(axes, at(from, 0), at(from + (w / 2 - from) * p, 0))
            stroke(axes, at(from, -h / 2 * p), at(from, h / 2 * p))
            curve(line, from, from + (w / 2 - from) * p) { sum(turn - ($0 - from) * 0.031).y }
            stroke(second, at(middle + tip.x, tip.y), at(from, tip.y))
            for one in [at(middle + tip.x, tip.y), at(from, tip.y)] { dots.addEllipse(in: CGRect(x: one.x - 3.5, y: one.y - 3.5, width: 7, height: 7)) }
        case 7:
            let far = SIMD2(h * 0.98, h * 0.5), (a, b) = Self.knot(wave.hertz)
            func swing(_ s: Float) -> CGPoint { let to = far * (0.88 + 0.08 * hop) * SIMD2(sin(a * s), sin(b * s + time * 0.55)); return at(to.x, to.y) }
            axes.addRect(CGRect(x: CGFloat(-far.x * p), y: CGFloat(-far.y * p), width: CGFloat(2 * far.x * p), height: CGFloat(2 * far.y * p)))
            line.addLines(between: (0...max(Int(320 * p), 1)).map { swing(Float($0) / 160 * .pi) })
            guard p >= 1 else { break }
            let spot = swing(time * 1.1)
            stroke(second, CGPoint(x: spot.x, y: CGFloat(-far.y)), CGPoint(x: spot.x, y: CGFloat(far.y)))
            stroke(second, CGPoint(x: CGFloat(-far.x), y: spot.y), CGPoint(x: CGFloat(far.x), y: spot.y))
            dots.addEllipse(in: CGRect(x: spot.x - 4.5, y: spot.y - 4.5, width: 9, height: 9))
        case 8:
            // The older half of its way has the other color.
            let end = min(1200 + Int(flown), Self.flight.count - 1), turn = 0.6 + 0.5 * sin(time * 0.25) // never edge on
            func seen(_ i: Int) -> CGPoint { let one = Self.flight[i]; return at((one.x * cos(turn) + one.y * sin(turn)) * h * 0.05, (one.z - 25) * h * 0.021) }
            let first = end - Int(1200 * p)
            func part(_ from: Int, _ to: Int) -> [CGPoint] { stride(from: from, to: to, by: 3).map(seen) + [seen(to)] }
            if first < end - 600 { second.addLines(between: part(first, end - 600)) }
            line.addLines(between: part(max(first, end - 600), end))
            let spot = seen(end)
            dots.addEllipse(in: CGRect(x: spot.x - 4.5, y: spot.y - 4.5, width: 9, height: 9))
            dashed = false
        case 9:
            let wide = w * 0.84, from = -wide / 2, low = -h * 0.46, high = h * 0.88 * (0.9 + 0.1 * hop), all = Self.columns(fine), step = wide / Float(all.count)
            stroke(axes, at(left, low), at(left + w * p, low))
            stroke(axes, at(from, low), at(from, low + h * 0.96 * p))
            for (i, one) in all.enumerated() {
                let one = CGRect(x: CGFloat(from + Float(i) * step), y: CGFloat(low), width: CGFloat(step), height: CGFloat(one * high * Formula.ease(age / 0.8 - 0.5 * Float(i) / Float(all.count))))
                guard one.height > 0.5 else { continue }
                area.addRect(one)
                second.addRect(one)
            }
            curve(line, from, from + wide * p) { low + high * sin(max(($0 - from) / wide, 0) * .pi) }
            dashed = false
        default:
            let turn = time * 0.22, count = 18
            func seen(_ x: Float, _ y: Float) -> CGPoint {
                let r = 13 * hypot(x, y) + 0.001, up = h * 0.52 * (0.75 + 0.45 * hop) * (sin(r) / r + 0.8 * sin(r - time * 3) / (r + 2.5))
                return at((x * cos(turn) - y * sin(turn)) * w * 0.33, (x * sin(turn) + y * cos(turn)) * h * 0.27 - h * 0.12 + up)
            }
            for i in 0...count where Float(i) / Float(count) <= p {
                let row = Float(i) / Float(count) * 2 - 1
                line.addLines(between: (0...36).map { seen(Float($0) / 18 - 1, row) })
                second.addLines(between: (0...36).map { seen(row, Float($0) / 18 - 1) })
            }
            dashed = false
        }
        (self.axes.path, self.area.path, self.second.path, self.line.path, self.marks.path, self.dots.path) = (axes, area, second, line, marks, dots)
        self.second.lineDashPattern = dashed ? [4, 5] : nil
    }
}
