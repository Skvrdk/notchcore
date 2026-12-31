import Accelerate
import AppKit
import CoreText
import simd

/// A formula as it is printed in books: every sign is a shape with a place and a size of its own, so that it can travel into the next formula.
/// It is written like TeX: `\\frac{a}{b}`, `\\sqrt{a}`, `\\sum{from}{to}`, `a^{b}`, `a_{b}`, `\\sin`, and `[a]` puts a part into a frame.
struct Typeset {
    struct Sign { var name: String, shape: CGPath, x: CGFloat, y: CGFloat, wide: CGFloat, high: CGFloat }
    var signs: [Sign] = [], wide: CGFloat = 0, up: CGFloat = 0, down: CGFloat = 0

    private static let font = CTFontCreateWithName("STIXTwoMath-Regular" as CFString, 100, nil), axis: CGFloat = 0.258
    private static let bar = CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil)

    init(_ text: String, _ size: CGFloat) {
        var at = 0
        self = Self.row(Array(text), &at, nil, size)
    }
    private init() {}

    private mutating func add(_ other: Typeset, _ x: CGFloat, _ y: CGFloat) {
        signs += other.signs.map { var sign = $0; sign.x += x; sign.y += y; return sign }
        (up, down, wide) = (max(up, other.up + y), max(down, other.down - y), max(wide, x + other.wide))
    }
    private mutating func line(_ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ high: CGFloat) {
        signs.append(Sign(name: "bar", shape: Self.bar, x: x, y: y, wide: wide, high: high))
        up = max(up, y + high)
    }

    /// Letters lean, as they do in mathematics; digits and signs stand.
    private static func sign(_ letter: Character, _ size: CGFloat, upright: Bool = false) -> (one: Typeset, box: CGRect) {
        let code = letter.unicodeScalars.first!.value
        let lean: UInt32
        switch code {
        case 0x2D: lean = 0x2212
        case _ where upright: lean = code
        case 0x68: lean = 0x210E
        case 0x61...0x7A: lean = 0x1D44E + code - 0x61
        case 0x41...0x5A: lean = 0x1D434 + code - 0x41
        case 0x3B1...0x3C9: lean = 0x1D6FC + code - 0x3B1
        default: lean = code
        }
        var glyphs = [CGGlyph](repeating: 0, count: 2), move = CGSize.zero, out = Typeset()
        let units = Array(String(Character(UnicodeScalar(lean)!)).utf16)
        guard CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) else { return (out, .zero) }
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &move, 1)
        var small = CGAffineTransform(scaleX: 0.01, y: 0.01)
        guard let shape = CTFontCreatePathForGlyph(font, glyphs[0], &small) else { return (out, .zero) }
        let box = shape.boundingBoxOfPath
        out.signs = [Sign(name: String(letter), shape: shape, x: 0, y: 0, wide: size, high: size)]
        (out.wide, out.up, out.down) = (move.width / 100 * size, box.maxY * size, -box.minY * size)
        return (out, box)
    }
    /// A sign drawn out to reach from `low` to `high`.
    private static func tall(_ letter: Character, _ size: CGFloat, _ low: CGFloat, _ high: CGFloat, thin: CGFloat) -> Typeset {
        var (one, box) = sign(letter, size)
        guard !one.signs.isEmpty else { return one }
        let grown = (high - low) / box.height, wide = min(grown, size * thin)
        (one.signs[0].wide, one.signs[0].high, one.signs[0].y) = (wide, grown, low - box.minY * grown)
        one.signs[0].x = -box.minX * wide
        (one.wide, one.up, one.down) = (box.width * wide, high, -low)
        return one
    }

    private static func part(_ text: [Character], _ at: inout Int, _ size: CGFloat) -> Typeset {
        guard at < text.count else { return Typeset() }
        at += 1
        if text[at - 1] == "{" { return row(text, &at, "}", size) }
        var first = 0
        return row([text[at - 1]], &first, nil, size)
    }

    private static func row(_ text: [Character], _ at: inout Int, _ end: Character?, _ size: CGFloat) -> Typeset {
        var out = Typeset(), last = Typeset(), base: CGFloat = 0, big = false, open = true
        func put(_ one: Typeset, _ before: CGFloat = 0, _ after: CGFloat = 0) {
            out.add(one, out.wide + before * size, 0)
            (last, base, big, open) = (one, out.wide, false, false)
            out.wide += after * size
        }
        while at < text.count {
            let letter = text[at]
            at += 1
            if letter == end { return out }
            switch letter {
            case " ": continue
            case "^", "_":
                let small = part(text, &at, size * 0.68), room = out.wide
                if letter == "^" { out.add(small, base + 0.05 * size, big ? last.up - 0.42 * size : max(0.36 * size, last.up - 0.36 * size)) }
                else { out.add(small, base + (big ? -0.36 : 0.03) * size, big ? -last.down + 0.12 * size : -0.2 * size) }
                out.wide = max(out.wide, room) + (big ? 0.08 : 0.02) * size
            case "(":
                let inner = row(text, &at, ")", size), reach = max(inner.up - axis * size, inner.down + axis * size, 0.46 * size) + 0.03 * size
                var whole = Typeset()
                for one in [tall("(", size, axis * size - reach, axis * size + reach, thin: 1.25), inner, tall(")", size, axis * size - reach, axis * size + reach, thin: 1.25)] { whole.add(one, whole.wide + 0.05 * size, 0) }
                put(whole, 0.02, 0.05)
            case "[":
                var inner = row(text, &at, "]", size)
                let gap = 0.14 * size, frame = CGRect(x: -gap, y: -inner.down - gap, width: inner.wide + 2 * gap, height: inner.up + inner.down + 2 * gap)
                inner.signs.append(Sign(name: "frame", shape: CGPath(rect: frame, transform: nil), x: 0, y: 0, wide: 1, high: 1))
                put(inner, 0.16, 0.16)
            case "\\":
                var name = ""
                while at < text.count, text[at].isLetter, text[at].isASCII { name.append(text[at]); at += 1 }
                if name == "frac" {
                    let above = part(text, &at, size * 0.92), below = part(text, &at, size * 0.92), wide = max(above.wide, below.wide) + 0.16 * size, thick = 0.055 * size, middle = axis * size
                    var whole = Typeset()
                    whole.add(above, (wide - above.wide) / 2, middle + thick / 2 + 0.17 * size + above.down)
                    whole.line(0, middle - thick / 2, wide, thick)
                    whole.add(below, (wide - below.wide) / 2, middle - thick / 2 - 0.17 * size - below.up)
                    whole.wide = wide
                    put(whole, 0.08, 0.08)
                } else if name == "sqrt" {
                    let inner = part(text, &at, size), top = max(inner.up, 0.6 * size) + 0.16 * size, thick = 0.055 * size
                    var whole = tall("√", size, -inner.down - 0.08 * size, top, thin: 1.1)
                    let left = whole.wide
                    whole.line(left - 0.02 * size, top - thick, inner.wide + 0.12 * size, thick)
                    whole.add(inner, left + 0.04 * size, 0)
                    whole.wide = left + inner.wide + 0.1 * size
                    put(whole, 0.05, 0.08)
                } else if name == "sum" {
                    let below = part(text, &at, size * 0.6), above = part(text, &at, size * 0.6), one = tall("∑", size, (axis - 0.62) * size, (axis + 0.62) * size, thin: 1.4), wide = max(one.wide, below.wide, above.wide)
                    var whole = Typeset()
                    whole.add(one, (wide - one.wide) / 2, 0)
                    whole.add(above, (wide - above.wide) / 2, (axis + 0.74) * size + above.down)
                    whole.add(below, (wide - below.wide) / 2, (axis - 0.74) * size - below.up)
                    whole.wide = wide
                    put(whole, 0.05, 0.1)
                } else if name == "int" {
                    put(tall("∫", size, (axis - 1.05) * size, (axis + 1.05) * size, thin: 1.5), 0.05)
                    big = true
                } else {
                    var word = Typeset()
                    for letter in name { word.add(sign(letter, size, upright: true).one, word.wide, 0) }
                    put(word, 0.14, 0.06)
                }
            case "=", "≈", "+", "-", "·":
                let room = open && letter == "-" ? 0 : size < 24 ? 0.06 : 0.22
                put(sign(letter, size).one, room, room)
                open = true
            case ",": put(sign(letter, size).one, 0, size < 24 ? 0.05 : 0.4)
            default: put(sign(letter, size).one, 0, letter.isLetter ? 0.03 : 0)
            }
        }
        return out
    }

    /// Which signs of the old formula become which of the new one: the longest line of signs that both have in the same order.
    static func kept(_ old: [String], _ new: [String]) -> [(old: Int, new: Int)] {
        var best = [[Int]](repeating: [Int](repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in old.indices.reversed() { for j in new.indices.reversed() { best[i][j] = old[i] == new[j] && old[i] != "frame" ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1]) } }
        var (i, j) = (0, 0), out: [(old: Int, new: Int)] = []
        while i < old.count, j < new.count {
            if old[i] == new[j], old[i] != "frame" { out.append((i, j)); i += 1; j += 1 } else if best[i + 1][j] >= best[i][j + 1] { i += 1 } else { j += 1 }
        }
        return out
    }
}

/// Two small derivations behind the oscilloscope's line: from the strongest tone of the bass, in the middle of the upper left quarter, and of the voices, in the lower right one.
/// A formula is written stroke by stroke, a part of it is framed, and with a kick it turns into the next one.
final class Formula {
    /// `mates`: the other tones around it, how high above it or below and how loud against it.
    struct Wave { var high: Float, hertz: Float, mates: [SIMD2<Float>] = [] }

    // MARK: what is heard

    static let span = 8192, bass: ClosedRange<Float> = 40...250, voices: ClosedRange<Float> = 250...5000
    private static let dft = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(span), .FORWARD)!
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: span, isHalfWindow: false)

    typealias Spectrum = (re: [Float], im: [Float])
    static func spectrum(_ sound: [Float]) -> Spectrum {
        let none = [Float](repeating: 0, count: span)
        var re = none, im = none
        vDSP_DFT_Execute(dft, vDSP.multiply(sound, window), none, &re, &im)
        return (re, im)
    }

    /// The strongest sine between two frequencies.
    static func strongest(_ heard: Spectrum, _ rate: Float, _ from: Float, _ to: Float) -> Wave {
        let (re, im) = heard, bin = rate / Float(span), first = max(Int((from / bin).rounded(.up)), 1), last = min(max(Int(to / bin), first), span / 2 - 2)
        func loud(_ k: Int) -> Float { hypot(re[k], im[k]) }
        let k = (min(first, last)...last).max { loud($0) < loud($1) }!
        // The true top lies between the bins.
        let (a, b, c) = (log(loud(k - 1) + 1e-9), log(loud(k) + 1e-9), log(loud(k + 1) + 1e-9)), bend = a - 2 * b + c
        let off = bend < 0 ? min(max((a - c) / 2 / bend, -0.5), 0.5) : 0, flat = abs(off) < 0.001 ? 1 : sin(.pi * off) / (.pi * off) / (1 - off * off)
        return Wave(high: loud(k) * 4 / Float(span) / flat, hertz: (Float(k) + off) * bin)
    }

    /// The strongest tones on both sides of this one, far enough not to be its own foot in the spectrum.
    static func mates(_ heard: Spectrum, _ rate: Float, _ wave: Wave) -> [SIMD2<Float>] {
        let f = wave.hertz, gap = max(0.12 * f, 3 * rate / Float(span))
        return [(0.5 * f, f - gap), (f + gap, 1.5 * f)].filter { $0.0 + 1.5 * rate / Float(span) < $0.1 && $0.0 > 20 }.map { from, to in
            let one = strongest(heard, rate, from, to)
            return SIMD2(one.hertz / f, min(one.high / max(wave.high, 1e-6), 1))
        }
    }

    /// Of the palette the color that is farthest from the line's, so that the two of a graph never run together. The one from before stays until another is clearly farther.
    static func mate(_ colors: [SIMD3<Float>], of color: SIMD3<Float>, last: Int) -> Int {
        func far(_ i: Int) -> Float { simd_distance(bright(colors[i]), bright(color)) }
        let best = stride(from: 90, through: 240, by: 10).max { far($0) < far($1) }!
        return far(best) > 1.3 * far(last) ? best : last
    }
    /// If the whole cover has one color, a much lighter shade of it.
    static func beside(_ mate: SIMD3<Float>, _ color: SIMD3<Float>) -> SIMD3<Float> {
        let near = 1 - min(simd_distance(bright(mate), bright(color)) / 90, 1)
        return simd_mix(bright(mate), SIMD3(repeating: 255), SIMD3(repeating: 0.65 * near))
    }
    static func bright(_ c: SIMD3<Float>) -> SIMD3<Float> { c.max() > 1 && c.max() < 225 ? c * (225 / c.max()) : c }

    /// How far the upper formula goes up from the middle of its quarter: only when the line, `crest` high, would run over it, and not farther than the menu bar.
    static func lift(_ crest: Float, _ quarter: Float, _ cell: Float) -> Float {
        let room = 0.62 * cell
        return min(max(crest + 8 + room - quarter / 2, 0), max(quarter / 2 - room, 0))
    }

    /// The derivations, with the loudness and the pitch that are heard now.
    static func courses(_ wave: Wave) -> [[String]] {
        func short(_ x: Float) -> String { String(format: x < 10 ? "%.2f" : x < 100 ? "%.1f" : "%.0f", x) }
        let hertz = wave.hertz.rounded(), a = short(min(max(wave.high, 0.01), 9.99)), f = String(Int(hertz)), (m, n) = Plot.knot(hertz), p = Int(m), q = Int(n)
        return [
            ["y=\(a)\\sin(2π·\(f)t)", "y=\(a)\\sin([2π·\(f)]t)", "y=\(a)\\sin(ωt)", "y=\(a)[\\sin(ωt)]", "y=\(a)·\\frac{e^{iωt}-e^{-iωt}}{2i}"],
            ["T=\\frac{1}{f}", "T=\\frac{1}{[f]}", "T=\\frac{1}{\(f)}", "T≈\(short(1000 / hertz))\\ms", "T=2π\\sqrt{\\frac{l}{g}}"],
            ["λ=\\frac{c}{f}", "λ=[\\frac{c}{f}]", "λ=\\frac{343}{\(f)}", "λ≈\(short(343 / hertz))\\m", "f_{1}=f\\frac{c}{c-v}"],
            ["y=\\sin(αt)+\\sin(βt)", "y=[\\sin(αt)+\\sin(βt)]", "y=2\\sin(\\frac{α+β}{2}t)\\cos(\\frac{α-β}{2}t)", "y=2\\sin(\\frac{α+β}{2}t)[\\cos(\\frac{α-β}{2}t)]"],
            ["F(ω)=\\int_{-∞}^{∞}f(t)e^{-iωt}dt", "F(ω)=\\int_{-∞}^{∞}f(t)[e^{-iωt}]dt", "F(ω)=\\int_{-∞}^{∞}f(t)(\\cos(ωt)-i\\sin(ωt))dt"],
            ["P=\\frac{1}{T}\\int_{0}^{T}y^{2}dt", "P=\\frac{1}{T}\\int_{0}^{T}[y^{2}]dt", "P=\\frac{1}{T}\\int_{0}^{T}A^{2}\\sin^{2}(ωt)dt", "P=\\frac{A^{2}}{2}", "\\sqrt{P}=\\frac{A}{\\sqrt{2}}", "\\sqrt{P}=\\frac{\(a)}{\\sqrt{2}}"],
            ["y=\\sin(ωt)", "y=\\sin(ωt)+\\frac{\\sin(3ωt)}{3}", "y=\\sin(ωt)+\\frac{\\sin(3ωt)}{3}+\\frac{\\sin(5ωt)}{5}", "y=\\sum{k=1,3,5}{∞}\\frac{\\sin(kωt)}{k}"],
            ["x=\\sin(\(p)t),y=\\sin(\(q)t)", "x=\\sin(\(p)t),y=\\sin([\(q)t])", "x=\\sin(\(p)t),y=\\sin(\(q)t+φ)"],
            ["\\frac{dx}{dt}=σ(y-x)", "\\frac{dy}{dt}=x(ρ-z)-y", "\\frac{dz}{dt}=xy-βz"],
            ["S≈\\sum{k=1}{n}\\sin(x_{k})Δx", "S=\\int_{0}^{π}\\sin(x)dx", "S=\\cos(0)-\\cos(π)", "S=2"],
            ["r=\\sqrt{x^{2}+y^{2}}", "z=\\frac{\\sin(r)}{r}", "z=\\frac{\\sin([r])}{r}", "z=\\frac{\\sin(r-ωt)}{r}"],
        ]
    }

    // MARK: on the screen

    static let size: CGFloat = 38, widest: CGFloat = 720
    static func set(_ text: String) -> Typeset {
        let one = Typeset(text, size)
        return one.wide > widest ? Typeset(text, size * widest / one.wide) : one
    }

    private struct Place { var x, y, wide, high: CGFloat }
    /// A sign on the screen: on its way from one place to another, being written, or being taken back.
    private struct Ink { let layer: CAShapeLayer, name: String, to: Place; var from: Place?, wait: Float = 0, leaves = false }
    private struct Board { var inks: [Ink] = [], course: [String] = [], step = 0, kind = -1, time: Float = 9, moving = false }

    let layer = CALayer()
    private let places = [CALayer(), CALayer()], plots = [Plot(), Plot()]
    /// They take turns: the second one comes a little later.
    private var boards = [Board(), Board(time: 0)], shown: Float = 0, kicked = false
    private var ink = SIMD3<Float>.zero, pair = SIMD3<Float>(repeating: 255), age: Float = 0, crest: Float = 0, lifted: Float = 0
    /// Seconds that a change takes, that a formula stays at least when a kick comes, and at most.
    private static let change: Float = 1.2, rest: Float = 2, most: Float = 4.5

    init() {
        layer.isHidden = true
        for one in places {
            (one.shadowOffset, one.shadowRadius, one.shadowOpacity, one.rasterizationScale) = (.zero, 9, 0.9, 2)
            layer.addSublayer(one)
        }
        for one in plots { layer.addSublayer(one.layer) }
    }

    func kick() { kicked = true }

    /// `middle` is where the axes cross, `top` the upper edge under the menu bar, `cell` a square of the grid, `crest` how far the line goes up; `drawn`: with a graph beside each formula, in the quarter that is free, in `other` color where it has two.
    func step(_ pass: Float, on: Bool, _ meters: SoundMeters, wide: CGFloat, middle: CGFloat, top: CGFloat, hop: Float, cell: CGFloat, crest: Float, drawn: Bool, color: SIMD3<Float>, other: SIMD3<Float>) {
        shown = on ? min(shown + pass / 0.8, 1) : max(shown - pass / 0.3, 0)
        defer { kicked = false }
        guard shown > 0 else {
            if !layer.isHidden { layer.isHidden = true; for one in places { one.sublayers = nil }; for one in plots { one.clear() }; boards = [Board(), Board(time: 0)] }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.isHidden = false
        layer.opacity = shown * (0.7 + 0.3 * min(hop, 1))
        pair += (other - pair) * (1 - exp(-pass / 0.5))
        // Up at once, down only after the line has been low for a while.
        self.crest = max(crest, self.crest * exp(-pass / 5))
        lifted += (Self.lift(self.crest, Float(top - middle), Float(cell)) - lifted) * (1 - exp(-pass / 0.4))
        for i in 0..<2 {
            let y = i == 0 ? (middle + top + 2 * CGFloat(lifted)).rounded() / 2 : (middle / 2).rounded()
            places[i].position = CGPoint(x: (wide * (i == 0 ? 0.25 : 0.75)).rounded(), y: y)
            (plots[i].layer.position, plots[i].layer.isHidden) = (CGPoint(x: (wide * (i == 0 ? 0.75 : 0.25)).rounded(), y: y + (i == 0 ? 0 : 12)), !drawn)
        }
        age += pass
        let tinted = age > 0.12 && simd_distance(ink, color) > 6 // together with the line, but the signs need not be drawn anew in every frame
        if tinted { (ink, age) = (color, 0); for one in places { one.shadowColor = paint(ink) } }
        for i in 0..<2 {
            let was = boards[i].time, last = boards[i].step + 1 >= boards[i].course.count, stay = boards[i].inks.isEmpty ? 1 : kicked ? Self.rest : Self.most
            boards[i].time += pass
            if on, was > stay * (last ? 1.4 : 1) { turn(i, last, meters) }
            if boards[i].moving || tinted { draw(i) }
            guard drawn else { continue }
            plots[i].step(pass, cell: Float(cell), hop: hop, ink: paint(simd_mix(ink, SIMD3(repeating: 255), SIMD3(repeating: 0.25))), faint: paint(ink, 0.25), other: paint(pair), kick: kicked)
        }
    }

    /// The next formula, or the first one of another derivation, which begins only while there is something to hear.
    private func turn(_ i: Int, _ last: Bool, _ meters: SoundMeters) {
        var board = boards[i]
        if last {
            guard let wave = listen(meters, i == 0 ? Self.bass : Self.voices) else { return }
            let all = Self.courses(wave), others = [board.kind, boards[1 - i].kind]
            board.kind = all.indices.filter { !others.contains($0) }.randomElement()!
            (board.course, board.step) = (all[board.kind], 0)
            plots[i].begin(board.kind, wave)
        } else { board.step += 1 }
        plots[i].part = board.step
        let set = Self.set(board.course[board.step]), old = board.inks.filter { !$0.leaves }, kept = last ? [] : Typeset.kept(old.map(\.name), set.signs.map(\.name))
        var inks: [Ink] = []
        let stays = Dictionary(uniqueKeysWithValues: kept.map { ($0.new, $0.old) }), fresh = set.signs.indices.filter { stays[$0] == nil }
        for (n, sign) in set.signs.enumerated() {
            let to = Place(x: sign.x - set.wide / 2, y: sign.y - (set.up - set.down) / 2, wide: sign.wide, high: sign.high), known = stays[n].map { old[$0] }
            let layer = known?.layer ?? CAShapeLayer()
            var size = CGAffineTransform(scaleX: to.wide, y: to.high)
            layer.path = sign.shape.copy(using: &size)
            layer.contentsScale = 2
            if known == nil { places[i].addSublayer(layer) }
            let order = Float(fresh.firstIndex(of: n) ?? 0) / Float(max(fresh.count, 1))
            inks.append(Ink(layer: layer, name: sign.name, to: to, from: known?.to, wait: (last ? 0.25 : 0.1) + 0.5 * order))
        }
        let gone = Set(kept.map(\.old))
        for (n, one) in old.enumerated() where !gone.contains(n) {
            var one = one
            (one.from, one.wait, one.leaves) = (one.to, last ? 0.3 * Float(old.count - n) / Float(old.count) : 0, true)
            inks.append(one)
        }
        (board.inks, board.time, board.moving) = (inks, 0, true)
        boards[i] = board
    }

    /// The faster the track, the faster everything here goes: 1 at 120 beats a minute, and while the tempo is not known.
    static func pace(_ tempo: Float) -> Float { tempo > 0 ? min(max(pow(tempo / 120, 1.3), 0.6), 2) : 1 }
    static func ease(_ x: Float) -> Float { let x = min(max(x, 0), 1); return x * x * (3 - 2 * x) }

    private func draw(_ i: Int) {
        let k = boards[i].time / Self.change, light = simd_mix(ink, SIMD3(repeating: 255), SIMD3(repeating: 0.5))
        for one in boards[i].inks {
            let layer = one.layer, frame = one.name == "frame"
            var there: Float = 1, x = CGFloat(1), y = CGFloat(1), at = CGPoint(x: one.to.x, y: one.to.y)
            if one.leaves { there = 1 - Self.ease((k - one.wait) / 0.3) } else if let from = one.from {
                let way = CGFloat(Self.ease(k / 0.75))
                at = CGPoint(x: from.x + (one.to.x - from.x) * way, y: from.y + (one.to.y - from.y) * way)
                x = (from.wide + (one.to.wide - from.wide) * way) / one.to.wide
                y = (from.high + (one.to.high - from.high) * way) / one.to.high
            } else { there = min(max((k - one.wait) / 0.4, 0), 1) }
            // The outline runs around the sign first, then it is filled.
            let full = frame ? 0 : Self.ease((there - 0.5) * 2)
            layer.position = at
            layer.setAffineTransform(CGAffineTransform(scaleX: x, y: y))
            layer.strokeEnd = CGFloat(Self.ease(there * (frame ? 1 : 1.5)))
            layer.lineWidth = frame ? 2 : 1.2
            layer.strokeColor = there <= 0 || full >= 1 ? nil : paint(frame ? ink : light)
            layer.fillColor = full > 0 ? paint(light, full) : nil
        }
        guard boards[i].moving else { return }
        boards[i].moving = k < 1.1
        if k >= 1.1 {
            for one in boards[i].inks where one.leaves { one.layer.removeFromSuperlayer() }
            boards[i].inks.removeAll(where: \.leaves)
        }
        places[i].shouldRasterize = !boards[i].moving // the glow is worked out once and then only shown
    }

    private func paint(_ c: SIMD3<Float>, _ much: Float = 1) -> CGColor { CGColor(srgbRed: CGFloat(c.x) / 255, green: CGFloat(c.y) / 255, blue: CGFloat(c.z) / 255, alpha: CGFloat(much)) }

    /// The last fifth of a second.
    private func sound(_ meters: SoundMeters) -> ([Float], Float, Float)? {
        meters.lock.withLock {
            guard meters.rate > 0, meters.written >= Self.span else { return nil }
            return ((0..<Self.span).map { let i = meters.at(meters.written - Self.span + $0); return (meters.left[i] + meters.right[i]) / 2 }, meters.rate, meters.gain)
        }
    }

    /// Its strongest tone, or nil in silence.
    private func listen(_ meters: SoundMeters, _ range: ClosedRange<Float>) -> Wave? {
        guard let (sound, rate, gain) = sound(meters) else { return nil }
        let heard = Self.spectrum(sound)
        var wave = Self.strongest(heard, rate, range.lowerBound, range.upperBound)
        wave.mates = Self.mates(heard, rate, wave)
        wave.high *= gain
        return wave.high > 0.004 ? wave : nil
    }
}
