import simd

/// What the oscilloscope's line turns into on the wallpaper: a figure of `Shapes` for a moment at a drop, a slow solid on a calm track.
enum Sketch {
    /// Points in every shape, the straight line included, so that one can flow into another.
    static let places = 2300

    /// One of the three ticked figures that were not `shown` for the longest time, by chance; nil when none is ticked.
    static func chosen(_ names: String, of all: [(String, String)] = Shapes.all, after shown: [String]) -> String? {
        let on = all.map(\.0).filter(names.split(separator: ",").map(String.init).contains)
        let late = shown.filter(on.contains).suffix(max(on.count - 3, 1))
        return on.filter { !late.contains($0) }.randomElement() ?? on.first
    }

    /// Between the drops a figure comes with a strong kick that begins sixteen beats, once it is time again; ten seconds later with any.
    static func due(_ idle: Float, every: Float, _ left: Float?, beat: Float) -> Bool {
        guard idle > every else { return false }
        guard let left, idle < every + 10 else { return true }
        return left < 0.4 * beat || left > 15.6 * beat
    }

    /// How far each point is from the middle, in points, and how much of the sound it takes.
    static func flat(_ size: SIMD2<Float>) -> [SIMD3<Float>] {
        (0..<places).map { SIMD3((Float($0) / Float(places - 1) - 0.5) * size.x, 0, 1) }
    }

    /// The change of tracks, `time` seconds in: the line gets thin and runs into a dot, then shoots out of it and unrolls from the middle with a swing.
    /// `x` is the place on it, from -1 to 1. Gives where that place is now, and how much of its height is there.
    static func roll(_ x: Float, _ time: Float) -> (x: Float, high: Float) {
        func part(_ from: Float, _ to: Float) -> Float { min(max((time - from) / (to - from), 0), 1) }
        if time < turn { let run = part(0.04, 0.26), thin = part(0, 0.13); return (x * (1 - run * run), 1 - 0.96 * thin * (2 - thin)) }
        let left = 1 - part(turn, turn + 0.32), since = time - turn - 0.06 - 0.3 * abs(x)
        return (x * (1 - left * left * left), since < 0 ? 0.04 : 1 - 0.96 * exp(-6 * since) * cos(13 * since))
    }
    /// When the dot opens, and when all of it is over.
    static let turn: Float = 0.32, rolled: Float = 1.58

    /// The sound at the end of the line flows into that at its beginning, so that a closed line has no gap where the two meet.
    static func close(_ line: inout [SIMD2<Float>], _ shades: inout [UInt8], _ much: Float) {
        let count = line.count, last = count / 8
        guard much > 0, last > 0, shades.count == count else { return }
        for i in 1...last {
            let k = count - i, part = much * (1 - Float(i - 1) / Float(last))
            line[k] += (line[i - 1] - line[k]) * part
            shades[k] = UInt8(Float(shades[k]) + (Float(shades[i - 1]) - Float(shades[k])) * part)
        }
    }

    static func mix(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>], _ much: Float) -> [SIMD3<Float>] {
        let part = SIMD3<Float>(repeating: much * much * (3 - 2 * much))
        return zip(a, b).map { simd_mix($0, $1, part) }
    }
}

/// The line as a string: the pointer that touches it takes it along, and it rings when it is let go.
struct Pluck {
    /// Points between two places of the string; how far it can be pulled before it slips off.
    static let gap: Float = 8, most: Float = 170, near: Float = 40
    private static let speed: Float = 2400, reach: Float = 170, steps = 8
    private(set) var off: [Float] = [], held = false
    private var pace: [Float] = [], last: SIMD2<Float>?, rest: Float = 0, grip: Float = 0, idle: Float = 0
    var still: Bool { !held && off.allSatisfy { $0 == 0 } }

    /// `hand` is the pointer: from the left edge, and above the line at rest; `may` is asked before it takes the string.
    mutating func step(_ pass: Float, wide: Float, hand: SIMD2<Float>?, may: () -> Bool) {
        let count = Int(wide / Self.gap) + 1
        if off.count != count { (off, pace, held) = (.init(repeating: 0, count: count), .init(repeating: 0, count: count), false) }
        (rest, grip) = (max(rest - pass, 0), held ? grip + pass : 0)
        guard let hand, hand.x >= 0, hand.x <= wide else { (held, last) = (false, nil); return swing(pass, nil) }
        let at = min(max(Int((hand.x / Self.gap).rounded()), 1), count - 2), was = last ?? hand, moves = simd_distance(was, hand) > 1
        last = hand
        idle = moves ? 0 : idle + pass
        if !held, rest == 0, moves, abs(hand.y - off[at]) < Self.near || (was.y - off[at]) * (hand.y - off[at]) < 0, may() { held = true }
        // A quick stroke pulls it for a moment too, and a pointer that is left lying there does not keep it.
        if held, abs(hand.y) > Self.most && grip > 0.08 || idle > 1.5 { slip() }
        swing(pass, held ? (at, off[at] + (min(max(hand.y, -Self.most), Self.most) - off[at]) * (1 - exp(-pass * 30))) : nil)
    }

    /// A hard kick tears it away, but not before it could be seen in the hand.
    mutating func tear() { if grip > 0.7 { slip() } }
    mutating func slip() { if held { (held, rest) = (false, 0.35) } }

    private mutating func swing(_ pass: Float, _ hand: (at: Int, high: Float)?) {
        if hand == nil, still { return }
        let time = min(pass, 1 / 50) / Float(Self.steps), pull = pow(Self.speed / Self.gap, 2), back = pow(Self.speed / Self.reach, 2), fade = exp(-time * (hand == nil ? 2 : 12))
        for _ in 0..<Self.steps {
            for i in 1..<off.count - 1 { pace[i] = (pace[i] + ((off[i - 1] + off[i + 1] - 2 * off[i]) * pull - off[i] * back) * time) * fade }
            for i in 1..<off.count - 1 { off[i] += pace[i] * time }
            if let hand { (off[hand.at], pace[hand.at]) = (hand.high, 0) }
        }
        if hand == nil, off.allSatisfy({ abs($0) < 0.3 }), pace.allSatisfy({ abs($0) < 6 }) { (off, pace) = (.init(repeating: 0, count: off.count), .init(repeating: 0, count: off.count)) }
    }

    /// How far the string is out of its place, `x` points from the left.
    func at(_ x: Float) -> Float {
        guard off.count > 1 else { return 0 }
        let place = min(max(x / Self.gap, 0), Float(off.count - 1) - 0.001), i = Int(place)
        return off[i] + (off[i + 1] - off[i]) * (place - Float(i))
    }
}
