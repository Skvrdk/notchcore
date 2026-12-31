import MetalKit
import SwiftUI

/// What comes out of the strip and plays with the windows. The drops are in a file of their own.
enum Toy: String, CaseIterable {
    case seismograph, bars, sand, spikes, strings, cubes, bolts, figure, sight, drops
    /// Not a toy to choose but a function of its own, which can be on together with any of them.
    case wave
    /// From the farthest to the nearest: the drops are on top, because they take the mouse.
    static let allCases: [Toy] = [.seismograph, .bars, .sand, .spikes, .strings, .cubes, .bolts, .figure, .sight, .drops]
    /// It lies on the desktop, under the windows and the icons.
    var under: Bool { self == .seismograph }

    /// The setting is a list of names. They are all on together or, in turns, a new one with each track.
    static func chosen(_ setting: String?, turns: Bool = false, track: Int = 0) -> [Toy] {
        let names = (setting ?? "").split(separator: ","), all = allCases.filter { names.contains(Substring($0.rawValue)) }
        return turns && !all.isEmpty ? [all[track % all.count]] : all
    }

    var title: String {
        switch self {
        case .sand: String(localized: "Песок")
        case .bars: String(localized: "Эквалайзер на окнах")
        case .wave: String(localized: "Волна по краям окон")
        case .strings: String(localized: "Струны")
        case .cubes: String(localized: "Кубики")
        case .figure: String(localized: "Гуляющая фигура")
        case .drops: String(localized: "Капли с мордочками")
        case .bolts: String(localized: "Разряды")
        case .spikes: String(localized: "Шипы")
        case .sight: String(localized: "Захват цели")
        case .seismograph: String(localized: "Сейсмограф под окнами")
        }
    }
}

/// A visible piece of a window's upper edge, or of the floor when no window has one.
struct Ledge {
    var plate: Plate, left: Float, right: Float
    /// How much free room there is over it.
    var head: Float
    var id: Int { plate.id }
    var width: Float { right - left }

    /// How much lower than the edge the rounded corner is there.
    static func dip(_ plate: Plate, _ x: Float) -> Float {
        let over = plate.round - min(x - plate.low.x, plate.high.x - x)
        return over > 0 ? plate.round - sqrt(max(plate.round * plate.round - over * over, 0)) : 0
    }

    /// `plates` are front to back. The floor is a plate too, the one with the number 0: its upper edge is the lower end of the free part of the screen.
    static func all(_ plates: [Plate], room: Plate, island: Plate) -> [Ledge] {
        var found: [Ledge] = []
        for (i, plate) in plates.enumerated() where plate.low.y > room.low.y + 26 && plate.low.y < room.high.y - 8 {
            found += pieces(of: plate, room, [island] + plates[..<i], most: 90)
        }
        if found.reduce(0, { $0 + $1.width }) < 160 {
            let floor = Plate(low: SIMD2(room.low.x, room.high.y), high: SIMD2(room.high.x, room.high.y + 60), round: 0)
            found += pieces(of: floor, room, [island] + plates, most: 44)
        }
        return found
    }

    /// Windows take most of the screen and leave no edges to play on: whatever moved there would be in the way.
    static func crowded(_ ledges: [Ledge], _ plates: [Plate], room: Plate) -> Bool {
        guard ledges.allSatisfy({ $0.id == 0 }) else { return false }
        var under = 0
        for i in 0..<27 {
            let share = SIMD2<Float>((Float(i % 9) + 0.5) / 9, (Float(i / 9) + 0.5) / 3), p = room.low + (room.high - room.low) * share
            if plates.contains(where: { $0.holds(p) }) { under += 1 }
        }
        return ledges.isEmpty || under > 13
    }

    private static func pieces(of plate: Plate, _ room: Plate, _ fronts: [Plate], most: Float) -> [Ledge] {
        let y = plate.low.y, from = max(plate.low.x, room.low.x), to = min(plate.high.x, room.high.x)
        guard to > from else { return [] }
        let cuts = ([from, to] + fronts.flatMap { [$0.low.x, $0.high.x] }.filter { $0 > from && $0 < to }).sorted()
        var found: [Ledge] = []
        for (a, b) in zip(cuts, cuts.dropFirst()) where b - a > 0.5 {
            let middle = (a + b) / 2, near = fronts.filter { $0.low.x < middle && $0.high.x > middle && $0.low.y < y }
            if near.contains(where: { $0.high.y > y - 14 }) { continue }
            let head = min(y - max(near.map(\.high.y).max() ?? 0, room.low.y), most)
            if let last = found.last, last.right == a, abs(last.head - head) < 1 { found[found.count - 1].right = b } else { found.append(Ledge(plate: plate, left: a, right: b, head: head)) }
        }
        return found.filter { $0.width > 12 }
    }
}

struct ToyView: NSViewRepresentable {
    let scene: Overlay.Scene
    let toy: Toy

    func makeNSView(context: Context) -> Stage { Stage(scene, toy) }
    func updateNSView(_ view: Stage, context: Context) { view.look = scene }
}

final class Stage: Overlay {
    /// One thing to draw: a line from `a` to `b`, a box around it, or a box with something inside.
    struct Stroke {
        enum Kind: Float { case line, box, grains, lamps, cube }
        var a: SIMD2<Float>, b: SIMD2<Float>
        /// Which color of the cover, from dark to bright; how bright; half of its thickness; how much it glows; and how much of it there is at all.
        var tone: Float, light: Float = 1, half: Float, glow: Float = 0, kind: Float, seed: Float = 0, all: Float = 1
        private var spare: Float = 0
        init(_ kind: Kind, _ a: SIMD2<Float>, _ b: SIMD2<Float>, half: Float, tone: Float, light: Float = 1, glow: Float = 0, seed: Float = 0, all: Float = 1) {
            (self.kind, self.a, self.b, self.half, self.tone, self.light, self.glow, self.seed, self.all) = (kind.rawValue, a, b, half, tone, light, glow, seed, all)
        }
    }
    /// A part of the screen to draw and the strokes on it.
    private struct Page { var key: Int, low: SIMD2<Float>, high: SIMD2<Float>, strokes: Range<Int>, exact = false }

    private static let shades = 32
    override class func colors(_ tones: [SIMD3<Float>], _ lead: Float) -> [SIMD3<Float>] {
        (0...shades).map { Dye.near(tones, lead, Float($0) / Float(shades)) / 255 }
    }

    let toy: Toy
    init(_ look: Scene, _ toy: Toy) {
        self.toy = toy
        super.init(look)
    }
    required init?(coder: NSCoder) { nil }

    /// From 0 to 1 while it comes and back while it leaves.
    private var life: Float = 0
    private var strokes: [Stroke] = [], pages: [Page] = [], panes: [Int: Pane] = [:]
    private var plates: [Plate] = [], room = Plate(low: .zero, high: .zero), island = Plate(low: .zero, high: .zero), looked = 0.0, moved = 0.0
    private var ledges: [Ledge] = []
    /// The toys hide while it is on.
    private var crowded = false
    /// How far each window has gone since the last frame, and how long it has been there.
    private var moves: [Int: SIMD2<Float>] = [:], ages: [Int: Float] = [:]
    private var hand = SIMD2<Float>.zero, push = SIMD2<Float>.zero, clock: Float = 0

    override func hit(_ force: Float, kick: Bool) { if !kick { snapped = force } }
    /// A clap or a hat has just come.
    private var snapped: Float = 0

    override func frame(_ pass: Float, _ screen: NSScreen, _ display: CGRect) {
        clock += pass
        let now = pointer
        (push, hand) = ((now - hand) / pass, now)
        if simd_length(push) > 6000 { push = .zero }
        follow(pass, screen, display)
        if crowded, life == 0 { // only waits for some room
            (kicked, snapped) = (false, 0)
            if !look.live { rest() }
            return
        }
        listen(pass)
        hear(pass)
        life = min(max(life + (look.live && !crowded ? pass / (look.island.breach == nil ? 0.4 : 0.1) : -pass / 0.35), 0), 1)
        if life == 0 { clear() }
        strokes.removeAll(keepingCapacity: true)
        pages.removeAll(keepingCapacity: true)
        labels.removeAll(keepingCapacity: true)
        switch life > 0 ? toy : nil {
        case .sand: sand(pass)
        case .bars: bars()
        case .wave: wave()
        case .strings: strings(pass)
        case .cubes: stack(pass)
        case .figure: figure(pass)
        case .bolts: discharges(pass)
        case .spikes: spikes(pass)
        case .sight: aim(pass)
        case .seismograph: seismograph(pass)
        case .drops, nil: break
        }
        (kicked, snapped) = (false, 0)
        draw()
        if life == 0, !look.live { rest() }
    }

    private func clear() {
        panes.values.forEach { $0.glass.removeFromSuperlayer() }
        panes = [:]
        (grains, piles, owed, cubes, lags, cords, trail, body) = ([], [:], 0, [], [:], [], [], nil)
        (bolts, sparks, thorns, sight, prey, paper, charge) = ([], [], [:], nil, -2, [], 0)
    }

    // MARK: The windows

    /// The places of the windows are asked for in every frame while something moves, and otherwise a few times a second.
    private func follow(_ pass: Float, _ screen: NSScreen, _ display: CGRect) {
        (room, island) = (free(screen), strip())
        guard !toy.under else { return } // it does not care for the windows
        let before = Dictionary(plates.map { ($0.id, $0) }) { first, _ in first }, fresh = last - looked > 0.15
        if fresh {
            looked = last
            plates = Plate.windows(on: display)
        } else if NSEvent.pressedMouseButtons & 1 == 1 || last - moved < 0.4 {
            for i in plates.indices.reversed() where ledges.contains(where: { $0.id == plates[i].id }) {
                if let now = Plate.window(plates[i].id, on: display) { plates[i] = now } else { plates.remove(at: i) }
            }
        }
        moves = [:]
        for plate in plates { if let was = before[plate.id], was.low != plate.low || was.high != plate.high { (moves[plate.id], moved) = (plate.low - was.low, last) } }
        ledges = Ledge.all(plates, room: room, island: island)
        crowded = Ledge.crowded(ledges, plates, room: room)
        let seen = Set(ledges.map(\.id))
        ages = ages.filter { seen.contains($0.key) }
        for id in seen { ages[id] = min((ages[id] ?? 0) + pass / 0.35, 1) }
    }
    private func grown(_ id: Int) -> Float { let x = ages[id] ?? 0; return x * x * (3 - 2 * x) * life }

    // MARK: The sound

    private static let bands = 64
    private var levels = [Float](repeating: 0, count: Stage.bands), caps = [Float](repeating: 0, count: Stage.bands), falls = [Float](repeating: 0, count: Stage.bands)
    /// The sound of each band rises: that plucks the strings.
    private var rises = [Float](repeating: 0, count: Stage.bands)
    /// The loudest each band has been lately: measured only against the bass, the treble would lie flat.
    private var crests = [Float](repeating: 0.3, count: Stage.bands)

    /// How loud each part of the spectrum is, from the bass to the treble.
    private func hear(_ pass: Float) {
        var goal = [Float](repeating: 0, count: Self.bands)
        let meters = look.island.meters
        if look.live {
            meters.lock.withLock {
                guard meters.rate > 0, meters.written > 4096 else { return }
                let bin = meters.rate / Float(SoundMeters.size), steps = pow(14000 / 36, 1 / Float(Self.bands))
                for i in 0..<Self.bands {
                    let from = 36 * pow(steps, Float(i)), place = from / bin, first = Int(place), end = max(Int(from * steps / bin), first)
                    // Between two bins the bass would come in steps.
                    let value = end > first + 1 ? (first...end).map { meters.spectrum[$0] }.max()! : meters.spectrum[first] + (meters.spectrum[first + 1] - meters.spectrum[first]) * (place - Float(first))
                    goal[i] = max(MetersView.share(of: value, at: from, meters.gain) - 0.3, 0) / 0.7
                }
            }
        }
        let loudest = max(crests.max()!, 0.3)
        for i in 0..<Self.bands {
            crests[i] = max(crests[i] * exp(-pass / 6), goal[i], 0.12)
            let share = goal[i] / (loudest * 0.4 + crests[i] * 0.6), was = levels[i], value = min(share * share * (0.4 + 0.6 * share), 1)
            levels[i] += (value - was) * (1 - exp(-pass / (value > was ? 0.02 : 0.13)))
            rises[i] = max(levels[i] - was, 0)
            falls[i] += pass * 1.6
            caps[i] = max(caps[i] - falls[i] * pass, 0)
            if levels[i] >= caps[i] { (caps[i], falls[i]) = (levels[i], 0) }
        }
    }
    private func level(_ x: Float, _ all: [Float]) -> Float {
        let place = min(max(x, 0), 1) * Float(Self.bands - 1), i = min(Int(place), Self.bands - 2)
        return all[i] + (all[i + 1] - all[i]) * (place - Float(i))
    }

    // MARK: Sand

    private static let cell: Float = 3
    private struct Grain { var place: SIMD2<Float>, speed: SIMD2<Float>, tone: Float }
    private struct Pile { var plate: Plate, heights: [Float] }
    private var grains: [Grain] = [], piles: [Int: Pile] = [:], owed: Float = 0

    private func throwUp(_ place: SIMD2<Float>, _ speed: SIMD2<Float>) {
        guard grains.count < 1800 else { return }
        grains.append(Grain(place: place, speed: speed, tone: .random(in: 0.3...1)))
    }

    private func sand(_ pass: Float) {
        let cell = Self.cell, edge = Self.flat(island)
        func surface(_ pile: Pile, _ c: Int) -> SIMD2<Float> {
            let x = (Float(c) + 0.5) * cell
            return SIMD2(pile.plate.low.x + x, pile.plate.low.y + Ledge.dip(pile.plate, pile.plate.low.x + x) - pile.heights[c])
        }

        // It runs out where the spectrum is loud, and a beat shakes out a lot at once.
        if life > 0.3, look.live {
            owed += pass * (150 + 620 * bass + 200 * treble) + (kicked ? 90 : 0)
            while owed >= 1 {
                owed -= 1
                let t = Float.random(in: 0...1), much = level(t, levels)
                guard Float.random(in: 0...1) < 0.3 + much else { continue }
                let x = edge.lowerBound + (edge.upperBound - edge.lowerBound) * t
                throwUp(SIMD2(x, island.high.y - 2), SIMD2(.random(in: -30...30), .random(in: 10...110)))
            }
        }

        // The piles go with their windows. What is not on a visible edge any more falls.
        var next: [Int: Pile] = [:]
        for ledge in ledges where next[ledge.id] == nil {
            let count = max(Int((ledge.plate.high.x - ledge.plate.low.x) / cell), 1)
            var pile = piles[ledge.id] ?? Pile(plate: ledge.plate, heights: [])
            if pile.heights.count > count { pile.heights.removeLast(pile.heights.count - count) } else { pile.heights += [Float](repeating: 0, count: count - pile.heights.count) }
            pile.plate = ledge.plate
            next[ledge.id] = pile
        }
        for (id, pile) in piles where next[id] == nil {
            for c in pile.heights.indices where pile.heights[c] > cell && .random(in: 0..<3) == 0 { throwUp(surface(pile, c), SIMD2(.random(in: -40...40), .random(in: -60...20))) }
        }
        for id in Array(next.keys) {
            guard var pile = next.removeValue(forKey: id) else { continue }
            let own = ledges.filter { $0.id == id }, move = moves[id] ?? .zero, shake = min(max(simd_length(move) - 5, 0) / 160, 0.15), low = pile.plate.low.x
            let spans = own.map { (first: max(Int(($0.left - low) / cell), 0), end: min(Int(($0.right - low) / cell), pile.heights.count), head: $0.head) }
            let near = abs(hand.y - pile.plate.low.y) < 44 && hand.x > low - 20 && hand.x < pile.plate.high.x + 20 && simd_length(push) > 50
            var clear = 0
            for span in spans + [(pile.heights.count, pile.heights.count, 0)] {
                for c in clear..<max(span.first, clear) where pile.heights[c] > 0 { // a window has covered it
                    if pile.heights[c] > cell { throwUp(surface(pile, c), SIMD2(.random(in: -40...40), .random(in: -80...0))) }
                    pile.heights[c] = 0
                }
                clear = max(span.end, clear)
            }
            let fade = exp(-pass / (look.live && toy == .sand ? 14 : 0.12))
            for span in spans where span.end > span.first {
                let most = min(span.head - 6, 36)
                for c in span.first..<span.end where pile.heights[c] > 0 {
                    pile.heights[c] = min(pile.heights[c] * fade, most)
                    if kicked, pile.heights[c] > cell, .random(in: 0..<100) < 34 {
                        pile.heights[c] -= cell
                        throwUp(surface(pile, c), SIMD2(.random(in: -60...60), -.random(in: 70...260)))
                    }
                    if shake > 0, pile.heights[c] > cell, .random(in: 0...1) < shake {
                        pile.heights[c] -= cell
                        throwUp(surface(pile, c), SIMD2(-move.x * 14 + .random(in: -30...30), -abs(move.x) * 5 + min(-move.y, 0) * 10 - .random(in: 20...70)))
                    }
                    // The pointer digs in it without a click.
                    let at = surface(pile, c)
                    if near, pile.heights[c] > cell, abs(at.x - hand.x) < 15, abs(at.y - hand.y) < 22 {
                        pile.heights[c] -= min(pile.heights[c] * 0.4, cell * 2)
                        throwUp(at, simd_clamp(push * 0.45, SIMD2(-500, -500), SIMD2(500, 60)) + SIMD2(.random(in: -40...40), -.random(in: 40...150)))
                    }
                }
                // Too steep slopes slide, and at the ends of the window it runs over.
                for round in 0..<2 {
                    for step in 0..<span.end - span.first {
                        let c = round == 0 ? span.first + step : span.end - 1 - step
                        guard pile.heights[c] > 0.05 else { continue }
                        let y = surface(pile, c).y
                        for side in round == 0 ? [1, -1] : [-1, 1] {
                            let n = c + side
                            if n >= span.first, n < span.end {
                                let steep = surface(pile, n).y - y - cell * 1.15
                                if steep > 0 { let much = min(steep * 0.35, pile.heights[c]); pile.heights[c] -= much; pile.heights[n] += much }
                            } else if n < 0 || n >= pile.heights.count, pile.heights[c] > cell, .random(in: 0..<4) == 0 {
                                pile.heights[c] -= cell
                                throwUp(SIMD2(surface(pile, c).x + Float(side) * 3, y), SIMD2(Float(side) * .random(in: 10...45), .random(in: 0...40)))
                            }
                        }
                    }
                }
            }
            next[id] = pile
        }
        piles = next

        // In the air.
        let start = strokes.count
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for i in grains.indices.reversed() {
            let was = grains[i].place
            grains[i].speed.y += 900 * pass
            grains[i].place += grains[i].speed * pass
            let grain = grains[i], p = grain.place
            var gone = p.y > room.high.y + 2 || p.x < room.low.x || p.x > room.high.x
            for ledge in ledges where !gone && grain.speed.y > 0 && p.x >= ledge.left && p.x < ledge.right {
                let plate = ledge.plate, bottom = plate.low.y + Ledge.dip(plate, p.x)
                guard p.y > bottom - 40, was.y < bottom + 4, let count = piles[ledge.id]?.heights.count else { continue }
                let c = min(Int((p.x - plate.low.x) / cell), count - 1), top = bottom - piles[ledge.id]!.heights[c]
                guard was.y <= top + 1 + cell, p.y >= top else { continue }
                if grain.speed.y > 330, .random(in: 0..<5) == 0 { // a few jump once more
                    grains[i].place.y = top - 1
                    grains[i].speed = SIMD2(grain.speed.x + .random(in: -70...70), -grain.speed.y * .random(in: 0.12...0.28))
                } else {
                    piles[ledge.id]!.heights[c] += cell
                    gone = true
                }
            }
            if gone { grains.swapAt(i, grains.count - 1); grains.removeLast(); continue }
            strokes.append(Stroke(.box, p - grain.speed * 0.006, p, half: 1.2, tone: grain.tone, light: 0.9 + 0.4 * bass, all: life))
            (low, high) = (simd_min(low, p - 8), simd_max(high, p + 8))
        }
        for (id, pile) in piles {
            let count = Float(pile.heights.count)
            for (c, height) in pile.heights.enumerated() where height > 0.5 {
                let at = surface(pile, c), much = level(Float(c) / count, levels)
                strokes.append(Stroke(.grains, SIMD2(at.x, at.y + height), at, half: cell / 2, tone: 0.34 + 0.4 * much, light: 0.75 + 0.6 * much, seed: Float((c &* 7919 &+ id) & 4095), all: life))
                (low, high) = (simd_min(low, at - 8), simd_max(high, SIMD2(at.x, at.y + height) + 8))
            }
        }
        if strokes.count > start { pages.append(Page(key: 0, low: low, high: high, strokes: start..<strokes.count)) }
    }

    // MARK: The spectrum on the windows

    private func bars() {
        for ledge in ledges {
            let start = strokes.count, plate = ledge.plate, inset = max(plate.round * 0.45, 4), wide = plate.high.x - plate.low.x - inset * 2, count = max(Int(wide / 8), 1), pitch = wide / Float(count), grow = grown(ledge.id)
            let most = min(ledge.head - 6, plate.id == 0 ? 38 : 68)
            guard most > 8, grow > 0 else { continue }
            for i in 0..<count {
                let x = plate.low.x + inset + (Float(i) + 0.5) * pitch
                guard x - pitch / 2 >= ledge.left, x + pitch / 2 <= ledge.right else { continue }
                let t = Float(i) / Float(max(count - 1, 1)), base = plate.low.y + Ledge.dip(plate, x) - 1.5, height = max(level(t, levels) * most * grow, 3.9 * grow), cap = max(level(t, caps) * most * grow, height) + 3
                strokes.append(Stroke(.lamps, SIMD2(x, base), SIMD2(x, base - height), half: pitch / 2 - 0.75, tone: 0.12, light: 1.05, seed: 0.88 / most, all: grow))
                strokes.append(Stroke(.box, SIMD2(x - pitch / 2 + 1.5, base - cap), SIMD2(x + pitch / 2 - 1.5, base - cap), half: 0.75, tone: 1, all: grow))
            }
            pages.append(Page(key: ledge.id * 16 + pages.filter { $0.key / 16 == ledge.id }.count, low: SIMD2(ledge.left - 4, plate.low.y - most - 10), high: SIMD2(ledge.right + 4, plate.low.y + 12), strokes: start..<strokes.count))
        }
    }

    // MARK: The oscilloscope around the windows

    /// The way around a window clockwise from the middle of its lower edge, or along the floor.
    static func around(_ plate: Plate, _ way: Float) -> (place: SIMD2<Float>, normal: SIMD2<Float>) {
        let low = plate.low, high = plate.high, r = plate.round
        if plate.id == 0 { return (SIMD2(low.x + way, low.y), SIMD2(0, -1)) }
        let wide = high.x - low.x - 2 * r, tall = high.y - low.y - 2 * r, turn = Float.pi / 2 * r
        var s = way
        func corner(_ x: Float, _ y: Float, _ from: Float) -> (SIMD2<Float>, SIMD2<Float>) {
            let a = from + s / max(r, 0.01), n = SIMD2(cos(a), sin(a))
            return (SIMD2(x, y) + n * r, n)
        }
        if s < wide / 2 { return (SIMD2((low.x + high.x) / 2 - s, high.y), SIMD2(0, 1)) }
        s -= wide / 2
        if s < turn { return corner(low.x + r, high.y - r, .pi / 2) }
        s -= turn
        if s < tall { return (SIMD2(low.x, high.y - r - s), SIMD2(-1, 0)) }
        s -= tall
        if s < turn { return corner(low.x + r, low.y + r, .pi) }
        s -= turn
        if s < wide { return (SIMD2(low.x + r + s, low.y), SIMD2(0, -1)) }
        s -= wide
        if s < turn { return corner(high.x - r, low.y + r, .pi * 1.5) }
        s -= turn
        if s < tall { return (SIMD2(high.x, low.y + r + s), SIMD2(1, 0)) }
        s -= tall
        if s < turn { return corner(high.x - r, high.y - r, 0) }
        s -= turn
        return (SIMD2(high.x - r - s, high.y), SIMD2(0, 1))
    }
    static func length(_ plate: Plate) -> Float {
        let far = plate.high - plate.low
        return plate.id == 0 ? far.x : 2 * (far.x + far.y) - (8 - 2 * .pi) * plate.round
    }

    /// The windows that get something all around them.
    private var rims: [Plate] {
        var found: [Plate] = []
        for ledge in ledges where found.count < 3 && !found.contains(where: { $0.id == ledge.id }) { found.append(ledge.plate) } // shortcut: the three front windows, more would cost more than they show
        return found
    }
    /// What may cover the surroundings of a window.
    private func fronts(of plate: Plate) -> [Plate] {
        [island] + plates.prefix { $0.id != plate.id }.filter { $0.low.x < plate.high.x + 48 && $0.high.x > plate.low.x - 48 && $0.low.y < plate.high.y + 48 && $0.high.y > plate.low.y - 48 }
    }
    /// Four pictures around the window: one would be mostly empty.
    private func frame(_ plate: Plate, _ all: Range<Int>) {
        let from = plate.low - 48, to = plate.high + 48, inner = (low: plate.low + 12, high: plate.high - 12), key = plate.id * 16
        if plate.id == 0 { return pages.append(Page(key: key, low: SIMD2(plate.low.x, plate.low.y - 48), high: SIMD2(plate.high.x, plate.low.y + 2), strokes: all, exact: true)) }
        pages.append(Page(key: key, low: from, high: SIMD2(to.x, inner.low.y), strokes: all, exact: true))
        pages.append(Page(key: key + 1, low: SIMD2(from.x, inner.high.y), high: to, strokes: all, exact: true))
        pages.append(Page(key: key + 2, low: SIMD2(from.x, inner.low.y), high: SIMD2(inner.low.x, inner.high.y), strokes: all, exact: true))
        pages.append(Page(key: key + 3, low: SIMD2(inner.high.x, inner.low.y), high: SIMD2(to.x, inner.high.y), strokes: all, exact: true))
    }

    private func wave() {
        for plate in rims {
            let length = Self.length(plate), count = min(Int(length / 3.5), 1600), grow = grown(plate.id), start = strokes.count
            var line = [Float](repeating: 0, count: count + 1)
            let meters = look.island.meters
            meters.lock.withLock { _ = meters.trace(min(Int(length * 2.2), 11000), wide: count + 1) { line[$0] = ($1 + $2) / 2 } }
            let fronts = fronts(of: plate), sway = (5 + 11 * bass) * grow * (1 + 0.35 * look.island.fury)
            let jolt = look.island.jolt.x
            if jolt > 0 { // the line breaks into steps
                for i in stride(from: 0, through: count, by: 7) {
                    let step = min(max(line[i] + (Float.random(in: 0...1) < 0.35 ? .random(in: -1...1) * jolt : 0), -1), 1)
                    for k in i...min(i + 6, count) { line[k] += (step - line[k]) * min(jolt * 1.6, 1) }
                }
            }
            // The echo first: the bright line lies over it. On a hard track its mirrored double winds around it.
            let twins = look.island.twins, twin = twins > 0 ? [(Float(1), Float(0.3), 1.1 * twins, Float(-1))] : []
            for (share, tone, light, side) in [(Float(0.45), Float(0.28), Float(0.6), Float(1))] + twin + [(1, 0.8, 1, 1)] {
                var before: SIMD2<Float>?
                for i in 0...count {
                    let way = length * Float(i) / Float(count), (place, normal) = Self.around(plate, min(way, length - 0.01)), quiet = min(min(way, length - way) / 70, 1) // the ends meet in silence
                    let value = line[i] * quiet * side, p = place + normal * (1.8 + (1 + value) * sway * share)
                    let hidden = !room.holds(p, wider: 1) || fronts.contains { $0.holds(p) }
                    if let from = before, !hidden {
                        strokes.append(Stroke(.line, from, p, half: side < 0 ? 1.3 : share == 1 ? 0.9 : 0.6, tone: min(tone + 0.25 * abs(value), 1), light: light, glow: share == 1 ? 0.25 + 0.5 * bass : 0, all: grow))
                    }
                    before = hidden ? nil : p
                }
            }
            frame(plate, start..<strokes.count)
        }
    }

    // MARK: Strings

    /// A string swings in three ways at once, each with its own pitch. `swing` is how far, `drive` how fast in the same units.
    struct Cord {
        var slot: Int, id: Int, x: Float, out: Float = 0, leaves = false
        var swing = SIMD3<Float>.zero, drive = SIMD3<Float>.zero, before = [SIMD3<Float>](repeating: .zero, count: 2)
        /// Turns the swing instead of adding forces, so that it can not blow up whatever the frame takes.
        mutating func step(_ pass: Float, pitch: Float) {
            before = [swing, before[0]]
            for i in 0..<3 {
                let turn = pitch * Float(i + 1) * 2 * .pi * pass, keep = exp(-pass * (1.7 + 1.5 * Float(i))), was = swing[i]
                swing[i] = keep * (was * cos(turn) + drive[i] * sin(turn))
                drive[i] = keep * (drive[i] * cos(turn) - was * sin(turn))
            }
        }
        static func bend(_ swing: SIMD3<Float>, _ t: Float) -> Float { swing.x * sin(.pi * t) + swing.y * sin(2 * .pi * t) + swing.z * sin(3 * .pi * t) }
    }
    /// Nothing may be between the strip and the window: a string would lie over someone's text.
    /// What is not straight keeps away from all windows but the one it goes to.
    private func open(_ a: SIMD2<Float>, _ b: SIMD2<Float>, beside id: Int? = nil) -> Bool {
        (1...24).allSatisfy { i in let p = a + (b - a) * (Float(i) / 25); return !plates.contains { $0.holds(p, wider: id == nil || $0.id == id ? 0 : 32) } }
    }
    private static let most = 8
    private var cords: [Cord] = []

    private func strings(_ pass: Float) {
        let edge = Self.flat(island), count = Self.most, ledges = ledges.sorted { $0.left < $1.left }, wide = ledges.reduce(0) { $0 + $1.width }
        func top(_ slot: Int) -> SIMD2<Float> { SIMD2(edge.lowerBound + (edge.upperBound - edge.lowerBound) * (Float(slot) + 0.5) / Float(count), island.high.y - 1) }
        func end(_ id: Int, _ x: Float) -> SIMD2<Float>? {
            guard let ledge = ledges.first(where: { $0.id == id && $0.plate.low.x + x > $0.left + 4 && $0.plate.low.x + x < $0.right - 4 }) else { return nil }
            return SIMD2(ledge.plate.low.x + x, ledge.plate.low.y + Ledge.dip(ledge.plate, ledge.plate.low.x + x))
        }
        for i in cords.indices.reversed() {
            let to = end(cords[i].id, cords[i].x)
            if to == nil || !open(top(cords[i].slot), to!) { cords[i].leaves = true }
            cords[i].out += cords[i].leaves ? -pass / 0.25 : pass / 0.45
            if cords[i].out <= 0 || (cords[i].leaves && to == nil) { cords.remove(at: i) } else { cords[i].out = min(cords[i].out, 1) }
        }
        if look.live, wide > 40 {
            for slot in 0..<count where !cords.contains(where: { $0.slot == slot }) {
                for aside in [0, 0.25, -0.25, 0.45, -0.45] as [Float] {
                    var at = (Float(slot) + 0.5 + aside) / Float(count) * wide
                    guard let ledge = ledges.first(where: { at -= $0.width; return at < 0 }) else { continue }
                    let x = min(max(ledge.right + at, ledge.left + 14), ledge.right - 14) - ledge.plate.low.x
                    guard let to = end(ledge.id, x), open(top(slot), to) else { continue }
                    let crosses = cords.contains { cord in end(cord.id, cord.x).map { ($0.x < to.x) != (cord.slot < slot) } ?? false }
                    if !crosses { cords.append(Cord(slot: slot, id: ledge.id, x: x)); break }
                }
            }
        }
        let start = strokes.count
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for i in cords.indices {
            guard let to = end(cords[i].id, cords[i].x) else { continue }
            let slot = cords[i].slot, a = top(slot), t = Float(slot) / Float(count - 1), out = cords[i].out * life, b = a + (to - a) * (out * out * (3 - 2 * out)), way = b - a, far = max(simd_length(way), 1), side = SIMD2(-way.y, way.x) / far, reach = min(far / 260, 1.3)
            // Each one listens to its own part of the spectrum, low on the left. The kicks pull the thick ones.
            let from = slot * Self.bands / count, rise = rises[from..<from + Self.bands / count].max()!, sign: Float = slot % 2 == 0 ? 1 : -1
            cords[i].drive += SIMD3(17, 8, 5) * (rise * reach * sign)
            if kicked { cords[i].drive += SIMD3(12, 5, 0) * ((1 - t * 0.75) * reach * sign) }
            if snapped > 0 { cords[i].drive += SIMD3(1, 4, 5) * (t * reach) }
            if let move = moves[cords[i].id] { cords[i].swing.x -= simd_dot(move, side) * 0.5 }
            // The pointer plucks them in passing.
            let along = simd_dot(hand - a, way) / (far * far), off = simd_dot(hand - a, side), was = off - simd_dot(push, side) * pass
            if along > 0.03, along < 0.97, off * was < 0 || abs(off) < 3, simd_length(push) > 60 { cords[i].swing.x = min(max(simd_dot(push, side) * 0.03, -26), 26) * reach }
            cords[i].step(pass, pitch: 2.6 + 0.55 * Float(slot))
            cords[i].swing.clamp(lowerBound: SIMD3(repeating: -30), upperBound: SIMD3(repeating: 30))
            let cord = cords[i], much = min(simd_length(cord.swing) / 14, 1), pieces = 44
            for (n, swing) in [cord.before[1], cord.before[0], cord.swing].enumerated() where n == 2 || much > 0.04 {
                var from = a
                for k in 1...pieces {
                    let q = Float(k) / Float(pieces), p = a + way * q + side * Cord.bend(swing, q)
                    strokes.append(Stroke(.line, from, p, half: (1.25 - 0.6 * t) * (n == 2 ? 1 : 0.7), tone: 0.45 + 0.4 * much + 0.15 * t, light: [0.28, 0.5, 0.85 + 0.3 * much][n], glow: n == 2 ? 0.15 + 0.6 * much : 0, all: life))
                    (from, low, high) = (p, simd_min(low, p - 24), simd_max(high, p + 24))
                }
            }
            if cord.out == 1 { strokes.append(Stroke(.box, b - SIMD2(2.5, 1.5), b + SIMD2(2.5, -1.5), half: 1.5, tone: 1, glow: 0.5 * much, all: life)) }
            (low, high) = (simd_min(low, a - 24), simd_max(high, a + 24))
        }
        if strokes.count > start { pages.append(Page(key: 0, low: low, high: high, strokes: start..<strokes.count)) }
    }

    // MARK: Cubes

    private struct Cube {
        var id: Int, column: Int, row = 0
        enum State { case falling, lying, loose }
        var state = State.falling
        /// Where it starts, how long it has been on its way or lying, how many quarters it turns, and where it is.
        var from: SIMD2<Float>, time: Float = 0, turns: Float, place = SIMD2<Float>.zero, speed = SIMD2<Float>.zero, angle: Float = 0
        /// How high it is over its place in the stack.
        var hop: Float = 0, rise: Float = 0
    }
    private static let size: Float = 16
    private var cubes: [Cube] = [], lags: [Int: SIMD2<Float>] = [:]

    private func stack(_ pass: Float) {
        let size = Self.size, pitch = size + 1, edge = Self.flat(island)
        struct Column: Hashable { var id: Int, column: Int }
        func most(_ ledge: Ledge) -> Int { min(Int((ledge.head - 8) / size), 5) }
        func inset(_ plate: Plate) -> Float { max(plate.round * 0.7, 6) }
        func x(_ plate: Plate, _ column: Int) -> Float { plate.low.x + inset(plate) + (Float(column) + 0.5) * pitch }
        func ledge(_ id: Int, _ column: Int) -> Ledge? { ledges.first { $0.id == id && x($0.plate, column) - size / 2 >= $0.left && x($0.plate, column) + size / 2 <= $0.right && x($0.plate, column) + size / 2 <= $0.plate.high.x - inset($0.plate) + 1 } }
        func loosen(_ i: Int, _ speed: SIMD2<Float>) {
            guard cubes[i].state != .loose else { return }
            (cubes[i].state, cubes[i].time, cubes[i].speed, cubes[i].turns) = (.loose, 0, speed + SIMD2(.random(in: -70...70), .random(in: -200 ... -60)), .random(in: -7...7))
        }

        if look.live, life > 0.5, kicked, !ledges.isEmpty {
            let wide = ledges.reduce(0) { $0 + $1.width }
            for _ in 0..<(wide > 900 ? 6 : 4) {
                var at = Float.random(in: 0..<wide)
                guard let on = ledges.first(where: { at -= $0.width; return at < 0 }), most(on) > 0 else { continue }
                let column = Int((on.right + at - on.plate.low.x - inset(on.plate)) / pitch)
                guard ledge(on.id, column) != nil else { continue }
                let own = cubes.indices.filter { cubes[$0].id == on.id && cubes[$0].column == column && cubes[$0].state != .loose }
                if own.count >= most(on) { // the stack is full: it bursts
                    if own.allSatisfy({ cubes[$0].state == .lying }) { own.forEach { loosen($0, SIMD2(0, -60)) } }
                    continue
                }
                let goal = x(on.plate, column), from = min(max(goal + .random(in: -120...120), edge.lowerBound), edge.upperBound), start = SIMD2(from, island.high.y - size)
                cubes.append(Cube(id: on.id, column: column, from: start, turns: Float(Int.random(in: -3...3)), place: start))
            }
            if cubes.count > 140, let old = cubes.first(where: { $0.state == .lying }) { cubes.indices.filter { cubes[$0].id == old.id && cubes[$0].column == old.column }.forEach { loosen($0, .zero) } }
        }
        if toy != .cubes || !look.live { cubes.indices.forEach { loosen($0, .zero) } }

        // A stack leans back when its window is pulled away, and falls when that is too fast.
        for id in Set(cubes.map(\.id)) {
            var lag = lags[id] ?? .zero // how far, how fast
            lag.x -= (moves[id]?.x ?? 0) * 0.35
            lag.y += (-lag.x * 260 - lag.y * 13) * pass
            lag.x += lag.y * pass
            lags[id] = lag
            if abs(lag.x) > 24 { for i in cubes.indices where cubes[i].id == id && cubes[i].row > 0 && cubes[i].state == .lying { loosen(i, SIMD2(lag.x * 9, 0)) } }
        }

        var heights: [Column: Int] = [:], tops: [Column: Float] = [:]
        for i in cubes.indices { // the older ones are lower
            cubes[i].time += pass
            guard cubes[i].state != .loose else {
                cubes[i].speed.y += 1000 * pass
                cubes[i].place += cubes[i].speed * pass
                cubes[i].angle += cubes[i].turns * pass
                continue
            }
            guard let on = ledge(cubes[i].id, cubes[i].column) else { loosen(i, .zero); continue }
            let key = Column(id: cubes[i].id, column: cubes[i].column), row = heights[key, default: 0], lean = (lags[cubes[i].id]?.x ?? 0) * Float(row) * 0.22
            heights[key] = row + 1
            let goal = SIMD2(x(on.plate, cubes[i].column) + lean, on.plate.low.y - (Float(row) + 0.5) * size)
            if cubes[i].state == .falling {
                let start = cubes[i].from, all = sqrt(2 * max(goal.y - start.y, 1) / 1300), t = min(cubes[i].time / all, 1)
                cubes[i].place = SIMD2(start.x + (goal.x - start.x) * t, start.y + (goal.y - start.y) * t * t)
                cubes[i].angle = cubes[i].turns * .pi / 2 * t
                if t > 0.7, let top = tops[key] { cubes[i].place.y = min(cubes[i].place.y, top - size) }
                if t == 1 { (cubes[i].state, cubes[i].angle, cubes[i].rise, cubes[i].row) = (.lying, 0, min(all * 130, 90), row) }
            } else {
                cubes[i].row = row
                if kicked, cubes[i].hop < 1 { cubes[i].rise = 55 + 24 * Float(row) }
                cubes[i].rise -= 1000 * pass
                cubes[i].hop += cubes[i].rise * pass
                if cubes[i].hop <= 0 { (cubes[i].hop, cubes[i].rise) = (0, cubes[i].rise < -60 ? -cubes[i].rise * 0.3 : 0) }
                cubes[i].place = goal - SIMD2(0, cubes[i].hop)
                if let top = tops[key] { cubes[i].place.y = min(cubes[i].place.y, top - size) } // they never sink into each other
                tops[key] = cubes[i].place.y
                if simd_length(push) > 80, abs(hand.x - goal.x) < 11, abs(hand.y - goal.y) < 11 { loosen(i, simd_clamp(push * 0.4, SIMD2(-450, -450), SIMD2(450, 0))) }
            }
        }
        cubes.removeAll { $0.state == .loose && ($0.time > 1.1 || $0.place.y > room.high.y + size) }

        let start = strokes.count
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for cube in cubes {
            var tone: Float = 0.62, light: Float = 0.85
            if cube.state == .lying, let on = ledges.first(where: { $0.id == cube.id }) { // the stacks are a spectrum too
                let much = level((x(on.plate, cube.column) - on.plate.low.x) / (on.plate.high.x - on.plate.low.x), levels), lit = min(max(much * Float(most(on)) * 1.15 - Float(cube.row) + 0.35, 0), 1)
                (tone, light) = (0.2 + 0.5 * lit + 0.06 * Float(cube.row), 0.6 + 0.6 * lit)
            }
            let half = size / 2 - 0.25, way = SIMD2(cos(cube.angle), sin(cube.angle)) * half, all = cube.state == .loose ? min((1.1 - cube.time) / 0.35, 1) : life
            strokes.append(Stroke(.cube, cube.place - way, cube.place + way, half: half, tone: tone, light: light, all: max(all, 0)))
            (low, high) = (simd_min(low, cube.place - 14), simd_max(high, cube.place + 14))
        }
        if strokes.count > start { pages.append(Page(key: 0, low: low, high: high, strokes: start..<strokes.count)) }
    }

    // MARK: The figure

    private struct Body {
        var place: SIMD2<Float>, way: SIMD2<Float>, size: Float = 0, squash: Float = 0, turn: Float = 0
        /// Where the nearest free place is while it is over a window; otherwise an open place it is drawn to, or it would get stuck in a gap between two windows.
        var refuge: SIMD2<Float>?, dream: SIMD2<Float>?, sought: Float = 0
    }
    private var body: Body?, trail: [[SIMD2<Float>]] = []

    private func figure(_ pass: Float) {
        var one = body ?? Body(place: SIMD2((island.low.x + island.high.x) / 2, island.high.y + 10), way: simd_normalize(SIMD2(.random(in: -1...1), 1.1)))
        // With no free desk it stays small and low, where it hides the least.
        let over = plates.first { $0.holds(one.place) }
        one.sought -= pass
        if one.sought <= 0 || over == nil && one.refuge != nil {
            one.sought = over == nil ? .random(in: 2...4) : 0.25
            func free(_ wider: Float) -> [SIMD2<Float>] {
                let step: SIMD2<Float> = (room.high - room.low) / SIMD2<Float>(40, 24)
                var places: [SIMD2<Float>] = []
                for i in 0..<40 * 24 {
                    let cell = SIMD2<Float>(Float(i % 40) + 0.5, Float(i / 40) + 0.5), p = room.low + step * cell
                    if p.y > island.high.y + 30, !plates.contains(where: { $0.holds(p, wider: wider) }) { places.append(p) }
                }
                return places
            }
            one.refuge = over == nil ? nil : free(40).min { simd_distance($0, one.place) < simd_distance($1, one.place) }
            one.dream = over == nil ? free(100).randomElement() : nil
        }
        if let dream = one.dream, simd_distance(dream, one.place) > 60 { one.way = simd_normalize(one.way + simd_normalize(dream - one.place) * (pass * 1.1)) }
        let trapped = over != nil && one.refuge == nil
        one.size += ((trapped ? 24 : 52) + (trapped ? 8 : 34) * bass - one.size) * (1 - exp(-pass / 0.05))
        one.squash *= exp(-pass / 0.12)
        one.turn += pass * (0.35 + 1.1 * bass) * (one.way.x < 0 ? -1 : 1)
        let size = max(one.size * life, 1), wall = size * 0.8
        var speed = one.way * (85 + 330 * bass + 120 * treble)
        if let refuge = one.refuge { speed = simd_normalize(refuge - one.place + 0.01) * 520; one.way = simd_normalize(speed) }
        one.place += speed * pass

        func bounce(_ normal: SIMD2<Float>, _ deep: Float) {
            one.place += normal * deep
            let into = simd_dot(one.way, normal)
            guard into < 0 else { return }
            one.way -= 2 * into * normal
            one.way = simd_normalize(one.way + SIMD2(.random(in: -0.25...0.25), .random(in: -0.25...0.25))) // or it would walk in circles
            one.squash = 1
        }
        let floor = trapped ? max(room.low.y, room.high.y - 2 * wall - 14) : room.low.y
        if one.place.x < room.low.x + wall { bounce(SIMD2(1, 0), room.low.x + wall - one.place.x) }
        if one.place.x > room.high.x - wall { bounce(SIMD2(-1, 0), one.place.x - room.high.x + wall) }
        if one.place.y < floor + wall { bounce(SIMD2(0, 1), trapped ? min(floor + wall - one.place.y, 900 * pass) : floor + wall - one.place.y) }
        if one.place.y > room.high.y - wall { bounce(SIMD2(0, -1), one.place.y - room.high.y + wall) }
        for plate in [island] + (over == nil ? plates : []) {
            let near = simd_clamp(one.place, plate.low, plate.high), away = one.place - near, far = simd_length(away)
            if far > 0.01, far < wall { bounce(away / far, min(wall - far, 700 * pass)) } // a window that is moved into it pushes it gently
        }
        // The pointer pushes it as well.
        let away = one.place - hand, far = simd_length(away)
        if far > 0.01, far < wall + 6 { bounce(away / far, min(wall + 6 - far, 900 * pass)) }
        if one.way.x.isNaN || one.way.y.isNaN { one.way = SIMD2(0.6, 0.8) }

        // Left moves the beam sideways and right up and down, a quarter of a bass wave later: without that a mono track would be one straight line.
        let count = 1100, late = 105
        var points: [SIMD2<Float>] = []
        let meters = look.island.meters
        meters.lock.withLock {
            guard meters.written > count + late + 100 else { return }
            points.reserveCapacity(count / 2)
            var smooth = SIMD2<Float>.zero
            for i in 0..<count {
                let at = meters.written - count + i
                smooth += (SIMD2(meters.left[meters.at(at)], meters.right[meters.at(at - late)]) * meters.gain - smooth) * 0.35
                if i % 2 == 1, i > 20 { points.append(smooth) }
            }
        }
        let c = cos(one.turn), s = sin(one.turn), flat = 1 - 0.3 * one.squash, line = points.map { p -> SIMD2<Float> in
            let far = simd_length(p), q = p * (far > 0.001 ? tanh(far * 1.9) / far : 1) * size
            let turned = SIMD2(q.x * c - q.y * s, q.x * s + q.y * c)
            return one.place + turned * flat
        }
        body = one
        let start = strokes.count
        for (n, old) in trail.enumerated() where old.count > 1 {
            for i in 1..<old.count { strokes.append(Stroke(.line, old[i - 1], old[i], half: 0.6, tone: 0.3, light: 0.3 + 0.12 * Float(n), all: life)) }
        }
        for i in line.indices.dropFirst() {
            let far = simd_distance(line[i - 1], line[i]), slow = 1 / (1 + far * 0.5), age = Float(i) / Float(line.count) // the slower the beam, the hotter
            strokes.append(Stroke(.line, line[i - 1], line[i], half: 0.95, tone: 0.45 + 0.55 * slow, light: (0.75 + 0.45 * slow) * (0.5 + 0.5 * age), glow: (0.3 + 0.5 * bass) * slow, all: life))
        }
        trail.append(stride(from: 0, to: line.count, by: 3).map { line[$0] })
        if trail.count > 4 { trail.removeFirst() }
        let corner = ((one.place - 150) * 2).rounded(.down) / 2
        if strokes.count > start { pages.append(Page(key: 0, low: corner, high: corner + 300, strokes: start..<strokes.count, exact: true)) }
    }

    // MARK: Discharges

    /// A lightning from the strip into a window's upper edge, one that crawls `crawl` points along the edge, or one from the left (`side` -1) or right (1) edge of the screen:
    /// then `from` and, unless it hits the `top` of a window, `x` count downwards. One into the pointer has the `side` 2: from the strip, or from the left or right edge if its `x` is -1 or 1. It takes a new shape several times while it lives.
    /// While the strip is folded into the notch it comes from the upper edge of the screen (`sky`): in the strip's place there is nothing.
    private struct Bolt {
        var from: Float, id: Int, x: Float, crawl: Float, force: Float, side: Float = 0, top = false, sky = false, age: Float = 0, shape = -1
        var trunk: [Float] = [], forks: [[SIMD2<Float>]] = []
    }
    private struct Spark { var place: SIMD2<Float>, speed: SIMD2<Float>, side: Float = 0, age: Float = 0 }
    private var bolts: [Bolt] = [], sparks: [Spark] = []
    /// Seconds for which the pointer still crackles after a lightning has hit it; those that hit it meanwhile add nothing to that. While the button is held one comes every `pull` seconds.
    private var charge: Float = 0, pull: Float = 0
    /// The pointer's own outline, and the thin arcs that leave it at the `at`th point, dealt anew a few times a second. `surge` jumps to 1 with a kick.
    private var rim: [SIMD2<Float>] = [], arcs: [(at: Int, long: Float, jag: [Float])] = [], dealt: Float = 0, surge: Float = 0, lead = SIMD2<Float>.zero
    static let charged: Float = 10

    /// The line around a pointer's picture, a point and a half away from it, clockwise, measured from the spot that clicks.
    /// shortcut: a pointer enlarged in the system's settings is traced at the size the system reports; scale it here if the two differ.
    static func outline(_ cursor: NSCursor) -> [SIMD2<Float>] {
        let size = cursor.image.size, edge = 8, w = Int(size.width * 2) + 2 * edge, h = Int(size.height * 2) + 2 * edge
        var box = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2)
        guard max(size.width, size.height) <= 128, let picture = cursor.image.cgImage(forProposedRect: &box, context: nil, hints: nil),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              let dots = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        context.draw(picture, in: CGRect(x: CGFloat(edge), y: CGFloat(edge), width: size.width * 2, height: size.height * 2))
        var wide = [Bool](repeating: false, count: w * h) // thicker, so that a pointer made of parts gets one line
        for y in 3..<(h - 3) { for x in 3..<(w - 3) where dots[y * w + x] > 127 { // its shadow is fainter
            for v in -3...3 { for u in -3...3 where u * u + v * v <= 10 { wide[(y + v) * w + x + u] = true } }
        } }
        guard let first = wide.firstIndex(of: true) else { return [] }
        let steps = [1, w + 1, w, w - 1, -1, -w - 1, -w, 1 - w]
        var path = [first], turn = 0
        repeat {
            let from = turn + (turn % 2 == 0 ? 7 : 6)
            guard let next = (from..<from + 8).first(where: { wide[path.last! + steps[$0 % 8]] }) else { return [] }
            turn = next % 8
            path.append(path.last! + steps[turn])
        } while path.last != first && path.count < 2000
        let all = path.dropLast().map { SIMD2(Float($0 % w - edge) + 0.5, Float($0 / w - edge) + 0.5) / 2 - SIMD2(Float(cursor.hotSpot.x), Float(cursor.hotSpot.y)) }
        return stride(from: 0, to: all.count, by: max(3, all.count / 120)).map { i in (-2...2).reduce(SIMD2<Float>.zero) { $0 + all[(i + $1 + all.count) % all.count] } / 5 }
    }

    /// A jagged line that starts and ends in zero, as shares of its length.
    static func jag(_ rough: Float, _ halvings: Int) -> [Float] {
        var line: [Float] = [0, 0], reach = rough
        for _ in 0..<halvings {
            var finer = [line[0]]
            for i in 1..<line.count {
                let middle = (line[i - 1] + line[i]) / 2 + Float.random(in: -reach...reach)
                finer.append(middle)
                finer.append(line[i])
            }
            line = finer
            reach *= 0.55
        }
        return line
    }

    private func discharges(_ pass: Float) {
        let edge = Self.flat(island), ledges = ledges.sorted { $0.left < $1.left }, wide = ledges.reduce(0) { $0 + $1.width }, fury = look.island.fury, sky = look.island.folded
        /// Where on the upper edge, for one that hits something `x` points from the left.
        func above(_ x: Float) -> Float { min(max((x + .random(in: -170...170) - room.low.x) / (room.high.x - room.low.x), 0.02), 0.98) }
        func ends(_ bolt: Bolt) -> (SIMD2<Float>, SIMD2<Float>)? {
            let strip = bolt.sky ? SIMD2(room.low.x + (room.high.x - room.low.x) * bolt.from, Float(min(look.island.frame, FrameLayers.thin))) : SIMD2(edge.lowerBound + (edge.upperBound - edge.lowerBound) * bolt.from, island.high.y - 1)
            let start = SIMD2((bolt.side == 2 ? bolt.x : bolt.side) < 0 ? room.low.x + 1 : room.high.x - 1, room.low.y + (room.high.y - room.low.y) * bolt.from)
            if bolt.side == 2 { return room.holds(hand) ? (bolt.x == 0 ? strip : start, hand) : nil }
            if bolt.side != 0, !bolt.top {
                guard let plate = rims.first(where: { $0.id == bolt.id }), bolt.x < plate.high.y - plate.low.y - plate.round else { return nil }
                let a = start, b = SIMD2(bolt.side < 0 ? plate.low.x - 1 : plate.high.x + 1, plate.low.y + bolt.x)
                return (b.x - a.x) * bolt.side < -50 && room.holds(b) && !fronts(of: plate).contains(where: { $0.holds(b) }) ? (a, b) : nil
            }
            guard let ledge = ledges.first(where: { $0.id == bolt.id && $0.plate.low.x + bolt.x >= $0.left && $0.plate.low.x + bolt.x <= $0.right }) else { return nil }
            func on(_ x: Float) -> SIMD2<Float> { SIMD2(x, ledge.plate.low.y + Ledge.dip(ledge.plate, x) - 1) }
            let to = ledge.plate.low.x + bolt.x
            if bolt.top { return (start, on(to)) }
            return (bolt.crawl > 0 ? on(max(to - bolt.crawl, ledge.left)) : strip, on(to))
        }
        func strike(crawl: Float, force: Float, _ part: ClosedRange<Float> = 0...1) {
            for _ in 0..<6 {
                var at = Float.random(in: part) * wide
                let share = at / max(wide, 1)
                guard let ledge = ledges.first(where: { at -= $0.width; return at < 0 }), ledge.width > 30 else { continue }
                let x = min(max(ledge.right + at, ledge.left + 12), ledge.right - 12)
                let bolt = Bolt(from: sky ? above(x) : min(max(share + .random(in: -0.12...0.12), 0), 1), id: ledge.id, x: x - ledge.plate.low.x, crawl: crawl, force: force, sky: sky)
                guard let (a, b) = ends(bolt), crawl > 0 || open(a, b, beside: ledge.id) else { continue }
                bolts.append(bolt)
                for _ in 0..<Int(crawl > 0 ? 3 : (10 + 14 * force) * (1 + 1.5 * fury)) { sparks.append(Spark(place: b, speed: SIMD2(.random(in: -190...190), -.random(in: 40...300)) * (0.5 + force / 2))) }
                return
            }
        }
        // Without the hardness mode lightning strikes at any music, as it always did.
        let share = look.island.strikes, always = look.island.heat == nil
        if life > 0.3, look.live, setting("acidSides"), let share {
            // Rare and thin at first; near the limit with almost every kick, and a few times a second between them.
            for side: Float in [-1, 1, -1, 1] where bolts.count < 22 && .random(in: 0...1) < (kicked ? 0.14 + 0.64 * share : pass * 0.9 * share * share) {
                for attempt in 0..<9 {
                    if attempt > 4 { // no window shows its side there: then into an upper edge
                        guard let ledge = ledges.filter({ $0.width > 30 }).randomElement() else { break }
                        let x = Float.random(in: ledge.left + 12...ledge.right - 12) - ledge.plate.low.x, reach = max(ledge.plate.low.y - 40 - room.low.y, 1) / (room.high.y - room.low.y)
                        let bolt = Bolt(from: .random(in: 0.02...max(reach, 0.03)), id: ledge.id, x: x, crawl: 0, force: 0.4 + 0.6 * share, side: side, top: true)
                        guard let (a, b) = ends(bolt), abs(a.x - b.x) > 50, open(a, b, beside: ledge.id) else { continue }
                        bolts.append(bolt)
                        for _ in 0..<18 { sparks.append(Spark(place: b, speed: SIMD2(.random(in: -190...190), -.random(in: 40...300)), side: side)) }
                        break
                    }
                    guard let plate = rims.filter({ $0.id != 0 }).randomElement(), plate.high.y - plate.low.y > 80 else { continue }
                    let x = Float.random(in: plate.round + 8...plate.high.y - plate.low.y - plate.round - 8)
                    let from = (plate.low.y + x + .random(in: -160...160) - room.low.y) / (room.high.y - room.low.y), bolt = Bolt(from: min(max(from, 0.03), 0.97), id: plate.id, x: x, crawl: 0, force: 0.4 + 0.6 * share, side: side)
                    guard let (a, b) = ends(bolt), open(a, b, beside: plate.id) else { continue }
                    bolts.append(bolt)
                    for _ in 0..<18 { sparks.append(Spark(place: b, speed: SIMD2(side * .random(in: 40...300), .random(in: -260...120)), side: side)) }
                    break
                }
            }
        }
        if life > 0.3, look.live, wide > 40, bolts.count < 9 + Int(6 * fury), always || share != nil {
            if kicked {
                let count = share.map { 1 + Int((5 * $0).rounded()) } ?? (bass > 0.45 ? 3 : 2), full = 0.5 + 0.5 * (share ?? 1), main = Int.random(in: 0..<count)
                for i in 0..<count { strike(crawl: 0, force: i == main ? full : .random(in: 0.35...0.7) * full, Float(i) / Float(count)...Float(i + 1) / Float(count)) } // each has its own part of the edges
            }
            if Float.random(in: 0...1) < (snapped > 0 ? 1 : pass * 7 * treble) * (share.map { 0.2 + 0.8 * $0 } ?? 1) { strike(crawl: .random(in: 40...130), force: 0.3) }
        }

        charge = max(charge - pass, 0)
        // Rarely: about once in half a minute of a beat.
        if charge == 0, kicked, life > 0.3, look.live, always || share != nil, setting("acidCursor"), room.holds(hand), hand.y > island.high.y + 60, Float.random(in: 0...1) < 0.012 + 0.018 * (share ?? 0.5) {
            charge = Self.charged
            bolts.append(Bolt(from: sky ? above(hand.x) : .random(in: 0...1), id: 0, x: 0, crawl: 0, force: 1, side: 2, sky: sky))
            for _ in 0..<26 { sparks.append(Spark(place: hand, speed: SIMD2(.random(in: -240...240), .random(in: -300...120)), side: 2)) }
        }
        pull -= pass
        let held = NSEvent.pressedMouseButtons & 1 == 1 && setting("acidPress")
        if !held { pull = 0 } // the next press answers at once
        if charge > 0, life > 0.3, look.live, setting("acidCursor"), room.holds(hand) {
            // Now and then a kick strikes it without a press, only for the looks: the charge runs out as before.
            if held && (kicked || pull <= 0) || !held && kicked && setting("acidLure") && Float.random(in: 0...1) < 0.4 {
                pull = .random(in: 0.2...0.34)
                for _ in 0..<(!held ? 1 : kicked ? 3 : .random(in: 1...2)) {
                    let x: Float = hand.y > island.high.y + 60 ? [0, 0, -1, 1].randomElement()! : [-1, 1].randomElement()!
                    let from = x == 0 ? sky ? above(hand.x) : Float.random(in: 0...1) : (hand.y - room.low.y) / (room.high.y - room.low.y) + .random(in: -0.3...0.3)
                    bolts.append(Bolt(from: min(max(from, 0.03), 0.97), id: 0, x: x, crawl: 0, force: kicked ? .random(in: 0.7...1) : .random(in: 0.4...0.7), side: 2, sky: sky))
                }
                surge = max(surge, 0.7)
                for _ in 0..<9 { sparks.append(Spark(place: hand, speed: SIMD2(.random(in: -220...220), .random(in: -280...100)), side: 2)) }
            }
        }
        for side: Float in [0, -1, 1, 2] { draw(side, pass, ends) } // a picture each: one for all would be the whole screen
    }

    private func draw(_ part: Float, _ pass: Float, _ ends: (Bolt) -> (SIMD2<Float>, SIMD2<Float>)?) {
        let start = strokes.count, lasts: Float = 0.24, fury = look.island.fury
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ half: Float, _ tone: Float, _ light: Float, glow: Float = 0, _ all: Float) {
            strokes.append(Stroke(.line, a, b, half: half, tone: tone, light: light, glow: glow, all: all * life))
            (low, high) = (simd_min(low, simd_min(a, b) - 24), simd_max(high, simd_max(a, b) + 24))
        }
        for i in bolts.indices.reversed() where bolts[i].side == part {
            bolts[i].age += pass
            guard bolts[i].age < lasts, let (a, b) = ends(bolts[i]) else { bolts.remove(at: i); continue }
            let way = b - a, far = max(simd_length(way), 1), side = SIMD2(-way.y, way.x) / far, crawls = bolts[i].crawl > 0, force = bolts[i].force
            func point(_ trunk: [Float], _ k: Int) -> SIMD2<Float> {
                let t = Float(k) / Float(trunk.count - 1)
                // Along an edge it only arches up: below is someone's text.
                let off = crawls ? -min(abs(trunk[k]) * far + min(far * 0.16, 24) * sin(.pi * t), 34) : trunk[k] * far
                return a + way * t + side * off
            }
            let shape = Int(bolts[i].age / 0.045)
            if shape != bolts[i].shape {
                let trunk = Self.jag(crawls ? 0.2 : part == 0 || part == 2 ? 0.11 : 0.18, crawls ? 4 : 5)
                (bolts[i].shape, bolts[i].trunk, bolts[i].forks) = (shape, trunk, [])
                for _ in 0..<(crawls ? 0 : 2 + Int(4 * force)) {
                    let from = Int.random(in: 4...25), turn = Float.random(in: 0.35...1.1) * (Bool.random() ? 1 : -1), root = point(trunk, from)
                    let ahead = (way * cos(turn) + side * far * sin(turn)) / far * Float.random(in: 24...95) * (0.4 + 0.6 * force), across = SIMD2(-ahead.y, ahead.x), bend = Self.jag(0.16, 3)
                    var fork: [SIMD2<Float>] = []
                    for (k, off) in bend.enumerated() {
                        let p = root + ahead * (Float(k) / Float(bend.count - 1)) + across * off
                        if part != 2 && plates.contains(where: { $0.holds(p) }) || !room.holds(p) { break }
                        fork.append(p)
                    }
                    bolts[i].forks.append(fork)
                }
            }
            let bolt = bolts[i], all = min((lasts - bolt.age) / 0.15, 1), light: Float = shape % 2 == 0 ? 1.25 : 0.75, thick = (0.35 + 0.65 * force) * (1 + 0.5 * fury)
            for fork in bolt.forks { for (p, q) in zip(fork, fork.dropFirst()) { line(p, q, 0.6, 0.5, light, all) } }
            for k in 1..<bolt.trunk.count {
                let p = point(bolt.trunk, k - 1), q = point(bolt.trunk, k)
                if abs(part) == 1, plates.contains(where: { $0.holds(q) }) { continue } // a long one may swing over another window
                line(p, q, 2.8 * thick, 0.45, light * 0.8, glow: 0.5 * force, all)
                line(p, q, 0.9 * thick + 0.2, 1, light * 1.3, all)
            }
            let upper = part == 0 || bolt.top, flat = upper ? SIMD2(13 * all * thick, 0) : SIMD2(0, 13 * all * thick), off = upper ? SIMD2<Float>(0, -0.5) : SIMD2(part * 0.5, 0)
            if !crawls, part != 2 { strokes.append(Stroke(.box, b + off - flat, b + off + flat, half: 1.5, tone: 1, light: 1.2, all: all * life)) }
        }
        for i in sparks.indices.reversed() where sparks[i].side == part {
            sparks[i].age += pass
            sparks[i].speed.y += 1000 * pass
            sparks[i].place += sparks[i].speed * pass
            let spark = sparks[i], p = spark.place
            if spark.age > 0.45 || !room.holds(p) || part != 2 && spark.speed.y > 0 && plates.contains(where: { $0.holds(p, wider: -2) }) { sparks.remove(at: i); continue }
            strokes.append(Stroke(.box, p, p + SIMD2(0.01, 0), half: 1.25, tone: 1 - spark.age * 1.3, light: 1.1, all: life))
            (low, high) = (simd_min(low, p - 24), simd_max(high, p + 24))
        }
        if part == 2, charge > 0, room.holds(hand) {
            let all = min(charge / 1.5, 1)
            surge = kicked ? 1 : surge * exp(-pass / 0.13)
            dealt -= pass
            if dealt <= 0 || kicked || rim.isEmpty {
                dealt = 0.07
                rim = Self.outline(.currentSystem ?? .arrow)
                if rim.isEmpty { rim = Self.outline(.arrow) }
                let hit = surge > 0.35
                arcs = rim.isEmpty ? [] : (0..<(hit ? 4 : 1 + Int(2 * treble + 0.5))).map { _ in (.random(in: rim.indices), hit ? .random(in: 13...27) : .random(in: 6...10) + 10 * treble, Self.jag(0.17, 3)) }
                if kicked { for _ in 0..<4 { sparks.append(Spark(place: hand + (rim.randomElement() ?? .zero), speed: SIMD2(.random(in: -170...170), .random(in: -230...40)), side: 2)) } }
            }
            // The system moves the arrow at once, and this picture comes a frame later: aim ahead.
            lead += (simd_clamp(push * 0.017, SIMD2(repeating: -40), SIMD2(repeating: 40)) - lead) * 0.5
            let count = rim.count, place = hand + lead
            func spot(_ i: Int) -> SIMD2<Float> { place + rim[(i + count) % count] }
            // Its glow in a few long pieces: many short ones would add up to a blot.
            let piece = max(count / 10, 1)
            for i in stride(from: 0, to: count, by: piece) { line(spot(i), spot(min(i + piece, count)), 2.1 + 0.9 * max(bass, surge), 0.5, 0.95, glow: 0.65 + 0.5 * max(bass, surge), all) }
            for i in 0..<count {
                // Two waves of current run around it.
                let t = Float(i) / Float(count), run = pow(0.5 + 0.5 * cos((2 * t - clock * 0.9) * 2 * .pi), 3), bright = max(run, surge * 0.9)
                line(spot(i), spot(i + 1), 0.75 + 0.75 * run + 0.5 * bass, 0.4 + 0.25 * abs(2 * t - 1) + 0.25 * bright, 0.85 + 0.35 * bright, all * (0.65 + 0.35 * bright))
            }
            for arc in arcs where arc.at < count {
                let along = simd_normalize(spot(arc.at + 1) - spot(arc.at - 1) + SIMD2(1e-4, 0)), way = SIMD2(along.y, -along.x), last = arc.jag.count - 1
                func point(_ k: Int) -> SIMD2<Float> { spot(arc.at) + (way * Float(k) / Float(last) + along * arc.jag[k]) * arc.long }
                for k in 1...last where room.holds(point(k)) { // thinner and fainter towards its end
                    let left = 1 - Float(k - 1) / Float(last)
                    line(point(k - 1), point(k), 0.9 + 1.1 * left, 0.5, 0.9, glow: k % 3 == 1 ? 0.5 * left : 0, all * 0.8 * left)
                    line(point(k - 1), point(k), 0.35 + 0.5 * left, 0.55 + 0.3 * left, 1.15, all * (0.4 + 0.6 * left))
                }
            }
        }
        if strokes.count > start { pages.append(Page(key: Int(part) + 1, low: low, high: high, strokes: start..<strokes.count)) }
    }

    // MARK: Spikes

    private var thorns: [Int: [Float]] = [:]
    /// Jumps to 1 with a kick and is gone at once.
    private var jolt: Float = 0
    /// No two spikes side by side are equally long. A kick deals them anew.
    private static func share(_ i: Int, _ deal: Int) -> Float {
        let x = sin(Float((i &* 131 &+ deal &* 977) % 6151)) * 4375.85
        let y = x - x.rounded(.down)
        return 0.25 + 0.75 * y * y
    }

    /// The raw sound stands on end all around the windows.
    private func spikes(_ pass: Float) {
        jolt = kicked ? 1 : jolt * exp(-pass / 0.1)
        let rims = rims, keep = exp(-pass / 0.07)
        thorns = thorns.filter { one in rims.contains { $0.id == one.key } }
        for plate in rims {
            let length = Self.length(plate), count = max(min(Int(length / 5), 1400), 1), grow = grown(plate.id), start = strokes.count, fronts = fronts(of: plate), reach = 22 + 8 * bass + 14 * jolt
            var high = thorns[plate.id] ?? []
            if high.count != count { high = [Float](repeating: 0, count: count) }
            for i in 0..<count { high[i] *= keep }
            let meters = look.island.meters
            meters.lock.withLock { _ = meters.trace(min(Int(length * 2.2), 11000), wide: count) { high[$0] = max(high[$0], abs($1), abs($2)) } }
            thorns[plate.id] = high
            for i in 0..<count {
                let (place, normal) = Self.around(plate, length * (Float(i) + 0.5) / Float(count)), much = high[i] * Self.share(i, kicks), from = place + normal * 1.5
                let tip = simd_clamp(place + normal * ((2 + much * reach) * grow), room.low, room.high)
                guard room.holds(from, wider: 1), !fronts.contains(where: { $0.holds(from) || $0.holds(tip) }) else { continue }
                strokes.append(Stroke(.box, from, tip, half: 1, tone: min(0.2 + 0.9 * much, 1), light: 1.1, all: grow))
            }
            frame(plate, start..<strokes.count)
        }
    }

    // MARK: The sight

    private var prey = -2, sight: Plate?, slam: Float = 9, spot = SIMD2<Float>(0.5, 0.42), noted = 0.0, notes = ["", "", ""]

    /// Brackets slam around a window on each kick, and every eighth one takes the next window. Without windows they hunt over the empty desktop.
    private func aim(_ pass: Float) {
        slam = kicked ? 0 : slam + pass
        let rims = rims.filter { $0.id != 0 }, turn = kicked && kicks % 8 == 0
        if turn { spot = SIMD2(.random(in: 0.2...0.8), .random(in: 0.3...0.7)) }
        if turn || !rims.contains(where: { $0.id == prey }) { prey = ((turn ? rims.filter { $0.id != prey }.randomElement() : nil) ?? rims.first)?.id ?? -2 }
        if last - noted > 0.1 { // faster could not be read
            noted = last
            let meters = look.island.meters, (loudest, loudness) = meters.lock.withLock { (meters.loudest, meters.loudness) }
            if loudest.decibels > -60, loudest.hertz > 0 { notes = [String(format: String(localized: "%.1f Гц"), loudest.hertz), String(format: String(localized: "%.1f дБ"), loudest.decibels), String(format: "%.1f LUFS", loudness)] }
        }
        let flash = exp(-slam / 0.12)

        // A ruler with the spectrum on it: across the desktop at the height of the target.
        func ruler(_ y: Float, _ free: (SIMD2<Float>) -> Bool) {
            let start = strokes.count, count = Int((room.high.x - room.low.x) / 10)
            for i in 0..<count {
                let x = room.low.x + (Float(i) + 0.5) * 10, much = level(Float(i) / Float(count), levels), long = (i % 5 == 0 ? 5 : 2.5) + 15 * much
                guard free(SIMD2(x - 5, y)), free(SIMD2(x + 5, y)) else { continue }
                strokes.append(Stroke(.box, SIMD2(x - 5, y), SIMD2(x + 5, y), half: 0.5, tone: 0.75, light: 1, all: life))
                strokes.append(Stroke(.box, SIMD2(x, y - long), SIMD2(x, y + long), half: 0.6, tone: 0.4 + 0.6 * much, all: life))
            }
            pages.append(Page(key: 8, low: SIMD2(room.low.x, y - 24), high: SIMD2(room.high.x, y + 24), strokes: start..<strokes.count, exact: true))
        }
        var empty: Plate {
            let middle = room.low + (room.high - room.low) * spot
            return Plate(id: -2, low: middle - SIMD2(170, 100), high: middle + SIMD2(170, 100))
        }
        for _ in 0..<12 where prey == -2 { // away from the windows that have no free edges
            let place = empty
            if !plates.contains(where: { $0.low.x < place.high.x && $0.high.x > place.low.x && $0.low.y < place.high.y && $0.high.y > place.low.y }) { break }
            spot = SIMD2(.random(in: 0.15...0.85), .random(in: 0.25...0.75))
        }
        let goal = rims.first { $0.id == prey } ?? empty
        var now = sight ?? Plate(low: goal.low - 160, high: goal.high + 160)
        if let move = moves[prey] { (now.low, now.high) = (now.low + move, now.high + move) }
        let ease = 1 - exp(-pass / 0.045)
        (now.low, now.high) = (now.low + (goal.low - now.low) * ease, now.high + (goal.high - now.high) * ease)
        sight = now
        let center = (now.low + now.high) / 2, solid = plates + [island]
        func free(_ p: SIMD2<Float>) -> Bool { !solid.contains { $0.holds(p, wider: 10) } }
        if center.y > room.low.y + 24, center.y < room.high.y - 24 { ruler(center.y, free) }
        let start = strokes.count
        for y in stride(from: room.low.y, to: room.high.y - 10, by: 10) where free(SIMD2(center.x, y)) && free(SIMD2(center.x, y + 10)) {
            strokes.append(Stroke(.box, SIMD2(center.x, y), SIMD2(center.x, y + 10), half: 0.5, tone: 0.75, light: 1, all: life))
        }
        pages.append(Page(key: 9, low: SIMD2(center.x - 8, room.low.y), high: SIMD2(center.x + 8, room.high.y), strokes: start..<strokes.count, exact: true))

        /// Four corners of a frame, without the parts that are behind other windows or off the screen.
        func brackets(_ plate: Plate, _ gap: Float, _ arm: Float, _ half: Float, _ tone: Float, _ all: Float, _ fronts: [Plate]) {
            let arm = min(arm, (plate.high.x - plate.low.x) / 3, (plate.high.y - plate.low.y) / 3)
            for i in 0..<4 {
                let right = i % 2 == 1, down = i > 1
                let q = SIMD2(right ? plate.high.x + gap : plate.low.x - gap, down ? plate.high.y + gap : plate.low.y - gap)
                for way in [SIMD2<Float>(right ? -1 : 1, 0), SIMD2<Float>(0, down ? -1 : 1)] {
                    for k in 0..<6 {
                        let a = q + way * (arm * Float(k) / 6), b = q + way * (arm * Float(k + 1) / 6)
                        if room.holds(a, wider: -half), room.holds(b, wider: -half), !fronts.contains(where: { $0.holds(a) || $0.holds(b) }) { strokes.append(Stroke(.box, a, b, half: half, tone: tone, all: all * life)) }
                    }
                }
            }
        }
        func corners(_ plate: Plate, _ key: Int, _ from: Int) {
            for i in 0..<4 {
                let q = SIMD2(i % 2 == 1 ? plate.high.x : plate.low.x, i > 1 ? plate.high.y : plate.low.y)
                pages.append(Page(key: key + i, low: q - 78, high: q + 78, strokes: from..<strokes.count, exact: true))
            }
        }
        for plate in rims where plate.id != prey {
            let from = strokes.count
            brackets(plate, 7, 16, 1, 0.55, grown(plate.id), fronts(of: plate))
            corners(plate, plate.id * 16, from)
        }
        let from = strokes.count, gap = 7 + 34 * exp(-slam / 0.045), ahead = prey == -2 ? solid : fronts(of: goal)
        for ghost in 1...2 where flash > 0.05 { brackets(now, gap + Float(ghost) * 10, 36, 1, 0.35, flash * (ghost == 1 ? 0.9 : 0.5), ahead) }
        brackets(now, gap, 36, 2.5, 0.65 + 0.35 * flash, 1, ahead)
        corners(now, 16, from)

        // The numbers stand over the frame, but never on another window.
        let first = " " + notes[0] + " ", second = notes[1] + "  " + notes[2], wide = Float(first.count + second.count + 1) * Self.step, y = now.low.y - 27
        let left = max(now.low.x, room.low.x) + 44, right = min(now.high.x, room.high.x) - 44 - wide
        func bare(_ x: Float) -> Bool { !solid.contains { $0.low.x < x + wide + 6 && $0.high.x > x - 6 && $0.low.y < y + 19 && $0.high.y > y - 4 } }
        if y > room.low.y + 4, let x = [left, right, (left + right) / 2].first(where: { $0 <= right && $0 >= left && bare($0) }) {
            labels.append(Label(text: first, place: SIMD2(x, y), tone: 0.65 + 0.35 * flash, filled: true, all: life))
            labels.append(Label(text: second, place: SIMD2(x + Float(first.count + 1) * Self.step, y), tone: 0.85, all: life))
        }
    }

    // MARK: The seismograph

    /// What the pen has drawn: the ends of its strokes, the newest last; the number of the newest one, and where the paper is by now.
    private var paper: [Float] = [], written = 0, rolled = 0.0
    private static let each = 3, advance: Float = 1.9, tall: Float = 74

    /// A strip of paper under the windows. The pen goes from the highest to the lowest sample of each moment and back.
    private func seismograph(_ pass: Float) {
        let meters = look.island.meters, low = SIMD2(room.low.x, room.high.y - Self.tall), high = room.high, middle = (low.y + high.y) / 2, pen = high.x - 128, start = strokes.count
        let (loudest, step) = meters.lock.withLock {
            let step = meters.step / Self.each
            if step < written || step - written > SoundMeters.columns / Self.each - 4 { (written, rolled) = (step, Double(step)) }
            for n in written..<step {
                let columns = (0..<Self.each).map { meters.wave[(n * Self.each + $0) % SoundMeters.columns] }
                let end = min(max((n % 2 == 0 ? columns.map(\.top).max()! : columns.map(\.bottom).min()!) * meters.gain, -1), 1)
                paper.append(end * abs(end).squareRoot()) // the quiet parts lie lower, so the beats stand out
            }
            written = step
            return (meters.loudest, step)
        }
        // The sound comes in portions, the paper rolls evenly.
        rolled += Double(pass) * SoundMeters.pace / Double(Self.each)
        rolled += (Double(step) - rolled) * Double(1 - exp(-pass / 0.25))
        let room = Int((pen - low.x) / Self.advance) + 8
        if paper.count > room { paper.removeFirst(paper.count - room) }

        strokes.append(Stroke(.box, SIMD2(low.x, middle), SIMD2(high.x, middle), half: Self.tall / 2, tone: 0, light: 0, all: life))
        let shift = Float((rolled * Double(Self.advance)).truncatingRemainder(dividingBy: 95))
        for i in 0...Int((high.x - low.x) / 19) + 5 { // the grid is printed on the paper and rolls with it
            let x = low.x + Float(i) * 19 - shift
            if x > low.x { strokes.append(Stroke(.box, SIMD2(x, low.y + 0.5), SIMD2(x, high.y - 0.5), half: 0.5, tone: 0.7, light: i % 5 == 0 ? 0.34 : 0.14, all: life)) }
        }
        for i in 1..<4 { strokes.append(Stroke(.box, SIMD2(low.x, low.y + Float(i) * Self.tall / 4), SIMD2(high.x, low.y + Float(i) * Self.tall / 4), half: 0.5, tone: 0.7, light: 0.16, all: life)) }
        func point(_ i: Int) -> SIMD2<Float> { SIMD2(min(pen - Float(rolled - Double(written - paper.count + 1 + i)) * Self.advance, pen), middle - paper[i] * (Self.tall / 2 - 4)) }
        for i in paper.indices.dropFirst() {
            let a = point(i - 1), b = point(i)
            if a.x > low.x { strokes.append(Stroke(.line, a, b, half: 0.7, tone: min(0.3 + 0.7 * max(abs(paper[i]), abs(paper[i - 1])), 1), light: 1.05, all: life)) }
        }
        let tip = paper.isEmpty ? SIMD2(pen, middle) : SIMD2(pen, point(paper.count - 1).y)
        strokes.append(Stroke(.line, SIMD2(high.x, middle), tip, half: 1.5, tone: 1, light: 0.9, all: life))
        strokes.append(Stroke(.box, tip - SIMD2(3, 0), tip + SIMD2(3, 0), half: 3, tone: 0.85, light: 1.2, all: life))
        pages.append(Page(key: 0, low: low, high: high, strokes: start..<strokes.count, exact: true))
        if last - noted > 0.1 {
            noted = last
            if loudest.decibels > -60, loudest.hertz > 0 { notes[0] = MetersView.note(loudest.hertz) + String(format: String(localized: " %.1f Гц"), loudest.hertz) }
        }
        labels.append(Label(text: notes[0], place: SIMD2(high.x - 112, low.y + 5), tone: 0.85, all: life))
    }

    // MARK: Words

    private struct Label { var text: String, place: SIMD2<Float>, tone: Float, filled = false, all: Float }
    private var labels: [Label] = [], words: [CATextLayer] = []
    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), step = Float(("0" as NSString).size(withAttributes: [.font: font]).width)

    private func write() {
        while words.count < labels.count {
            let word = CATextLayer()
            (word.font, word.fontSize, word.zPosition) = (Self.font, 11, 1)
            layer?.addSublayer(word)
            words.append(word)
        }
        for (i, word) in words.enumerated() {
            word.isHidden = i >= labels.count
            guard i < labels.count else { continue }
            let label = labels[i], c = colors[Int(min(max(label.tone, 0), 1) * Float(colors.count - 1))], color = CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
            if word.string as? String != label.text { word.string = label.text }
            (word.foregroundColor, word.backgroundColor, word.opacity, word.contentsScale) = (label.filled ? .black : color, label.filled ? color : nil, label.all, window?.backingScaleFactor ?? 2)
            word.frame = CGRect(x: CGFloat(label.place.x), y: bounds.height - CGFloat(label.place.y) - 15, width: CGFloat(Float(label.text.count) * Self.step + 1), height: 15)
        }
    }

    // MARK: Drawing

    private static let show: MTLRenderPipelineState? = {
        guard let gpu = MetersView.gpu, let library = try? gpu.makeLibrary(source: Glass.shader + shader, options: nil) else { return nil }
        let all = MTLRenderPipelineDescriptor(), color = all.colorAttachments[0]!
        (all.vertexFunction, all.fragmentFunction, color.pixelFormat) = (library.makeFunction(name: "stroke"), library.makeFunction(name: "ink"), .bgra8Unorm)
        // The brighter one wins, so lines that cross or meet have no knots.
        (color.isBlendingEnabled, color.rgbBlendOperation, color.alphaBlendOperation) = (true, .max, .max)
        return try? gpu.makeRenderPipelineState(descriptor: all)
    }()
    static var ready: Bool { show != nil }
    /// The ones no frame needs any more. On a busy Mac a frame can take long, and its strokes must stay as they are until it is drawn.
    private var spare: [MTLBuffer] = []

    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        write()
        let keys = Set(pages.map(\.key))
        for (key, pane) in panes where !keys.contains(key) {
            pane.glass.isHidden = true
            if panes.count > 24 { pane.glass.removeFromSuperlayer(); panes[key] = nil }
        }
        let size = strokes.count * MemoryLayout<Stroke>.stride
        guard !pages.isEmpty, let show = Self.show, let commands = MetersView.queue?.makeCommandBuffer() else { return }
        spare.removeAll { $0.length < size }
        guard let buffer = spare.popLast() ?? MetersView.gpu?.makeBuffer(length: max(size * 3 / 2, 65536), options: .storageModeShared) else { return }
        commands.addCompletedHandler { [weak self] _ in DispatchQueue.main.async { self?.spare.append(buffer) } }
        strokes.withUnsafeBytes { if size > 0 { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: size) } }
        let scale = window?.backingScaleFactor ?? 2
        var drawables: [CAMetalDrawable] = []
        for page in pages {
            let pane = panes[page.key] ?? Pane()
            panes[page.key] = pane
            guard page.high.x > page.low.x, page.high.y > page.low.y, let drawable = pane.fit(page.low, page.high, exact: page.exact, scale) else { continue }
            Glass.paint(commands, drawable.texture, .clear, MTLClearColor()) { encoder in
                var frame = SIMD4(lowHalf: pane.low, highHalf: pane.size), dots = Float(scale)
                encoder.setRenderPipelineState(show)
                encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                encoder.setVertexBytes(&frame, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                encoder.setFragmentBytes(colors, length: MemoryLayout<SIMD3<Float>>.stride * colors.count, index: 0)
                encoder.setFragmentBytes(&dots, length: MemoryLayout<Float>.stride, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: page.strokes.count, baseInstance: page.strokes.lowerBound)
            }
            pane.lay(on: self)
            drawables.append(drawable)
        }
        commands.commit()
        guard !drawables.isEmpty else { return }
        commands.waitUntilScheduled()
        for drawable in drawables { drawable.present() }
    }

    private static let shader = """
    struct Stroke { float2 a, b; float tone, light, half_, glow, kind, seed, all, spare; };
    struct Ink { float4 at [[position]]; float2 p; float length [[flat]]; float tone [[flat]], light [[flat]], half_ [[flat]], glow [[flat]], kind [[flat]], seed [[flat]], all [[flat]]; };

    vertex Ink stroke(uint corner [[vertex_id]], uint i [[instance_id]], const device Stroke *strokes [[buffer(0)]], constant float4 &page [[buffer(1)]]) {
        Stroke s = strokes[i];
        float2 way = s.b - s.a;
        float length = metal::length(way), reach = s.half_ + (s.glow > 0 ? 15 : 1);
        float2 along = length > 0.0001 ? way / length : float2(1, 0), side = float2(-along.y, along.x);
        float2 p = float2(corner & 1 ? length + reach : -reach, corner & 2 ? reach : -reach);
        float2 at = (s.a + along * p.x + side * p.y - page.xy) / page.zw;
        return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), p, length, s.tone, s.light, s.half_, s.glow, s.kind, s.seed, s.all };
    }

    static float3 shade(float x, constant float3 *colors) {
        x = clamp(x, 0.0, 0.9999) * \(shades);
        return mix(colors[int(x)], colors[int(x) + 1], fract(x));
    }
    static float dice(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5); }

    fragment float4 ink(Ink s [[stage_in]], constant float3 *colors [[buffer(0)]], constant float &dots [[buffer(1)]]) {
        int kind = int(s.kind);
        float2 box = abs(s.p - float2(s.length / 2, 0)) - float2(s.length / 2 + (kind == 1 ? s.half_ : 0), s.half_);
        float d = kind == 0 ? length(s.p - float2(clamp(s.p.x, 0.0, s.length), 0)) - s.half_ : length(max(box, 0.0)) + min(max(box.x, box.y), 0.0);
        float cover = clamp(0.5 - d * dots, 0.0, 1.0), light = s.light, tone = s.tone;
        float3 color;
        if (kind == 2) { // a column of the pile: every grain has its own shade
            float row = floor(s.p.x / \(cell)), chance = dice(float2(s.seed, row));
            float2 in = float2(fract(s.p.x / \(cell)), s.p.y / \(cell) + 0.5);
            cover *= step(in.x, 0.8) * step(in.y, 0.8);
            color = shade(tone + (chance - 0.4) * 0.65, colors) * light * (0.7 + 0.5 * chance);
        } else if (kind == 3) { // lamps, one over the other
            float row = floor(s.p.x / 4);
            cover *= step(s.p.x - row * 4, 3.0);
            color = shade(tone + row * 4 * s.seed, colors) * light;
        } else if (kind == 4) { // a black cube with a light in it
            float in = clamp((-d - 1.5) * dots, 0.0, 1.0), edge = smoothstep(5.0, 1.5, -d);
            color = shade(tone + 0.14 * edge, colors) * light * in;
        } else {
            color = shade(tone, colors) * light;
        }
        color = min(color, 1.0);
        float out = max(d, 0.0), glow = s.glow > 0 ? s.glow * (exp(-out / 2.2) * 0.45 + exp(-out / 6.0) * 0.2) * smoothstep(15.0, 7.0, out) : 0;
        return max(float4(color, 1) * cover, float4(color, 0.7) * glow) * s.all;
    }
    """
}
