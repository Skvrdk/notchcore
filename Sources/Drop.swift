import MetalKit
import SwiftUI

/// A window, or the free part of the screen, in points from the screen's top left corner.
struct Plate {
    /// The window's number; 0 is the screen itself, which is held from the inside, and -1 the island with its strip.
    var id = 0
    var low = SIMD2<Float>.zero, high = SIMD2<Float>.zero
    /// How round the corners are.
    var round: Float = 12

    func holds(_ p: SIMD2<Float>, wider: Float = 0) -> Bool {
        p.x > low.x - wider && p.y > low.y - wider && p.x < high.x + wider && p.y < high.y + wider
    }

    /// The windows on a display, front to back. Their places need no permission, unlike their names.
    static func windows(on display: CGRect) -> [Plate] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var plates = list.compactMap { Plate($0, display) }
        let fresh = plates.filter { rounds[$0.id]?.size != $0.high - $0.low }.map(\.id), found = radii(fresh)
        rounds = Dictionary(plates.map { plate in
            let round = fresh.contains(plate.id) ? max(found[plate.id] ?? 16, 8) : rounds[plate.id]!.round // some apps cut the corners themselves and report none
            return (plate.id, (plate.high - plate.low, round))
        }) { first, _ in first }
        for i in plates.indices { plates[i].round = rounds[plates[i].id]!.round }
        return plates
    }
    /// Asking for the corners takes longer than everything else about the windows, and they change only with the size.
    private static var rounds: [Int: (size: SIMD2<Float>, round: Float)] = [:]

    /// macOS has no public way to ask for the corners of a window, and they differ from app to app. Without the answer they are 16.
    private static let radii: ([Int]) -> [Int: Float] = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), let connection = dlsym(library, "SLSMainConnectionID"), let query = dlsym(library, "SLSWindowQueryWindows"),
              let copy = dlsym(library, "SLSWindowQueryResultCopyWindows"), let advance = dlsym(library, "SLSWindowIteratorAdvance"), let number = dlsym(library, "SLSWindowIteratorGetWindowID"), let corners = dlsym(library, "SLSWindowIteratorGetCornerRadii") else { return { _ in [:] } }
        let id = unsafeBitCast(connection, to: (@convention(c) () -> Int32).self)()
        let ask = unsafeBitCast(query, to: (@convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self), list = unsafeBitCast(copy, to: (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self)
        let next = unsafeBitCast(advance, to: (@convention(c) (CFTypeRef) -> Bool).self), window = unsafeBitCast(number, to: (@convention(c) (CFTypeRef) -> UInt32).self)
        let round = unsafeBitCast(corners, to: (@convention(c) (CFTypeRef) -> Unmanaged<CFArray>?).self)
        return { ids in
            guard !ids.isEmpty, let result = ask(id, ids.map { NSNumber(value: Int32($0)) } as CFArray, Int32(ids.count))?.takeRetainedValue(), let windows = list(result)?.takeRetainedValue() else { return [:] }
            var found: [Int: Float] = [:]
            while next(windows) { found[Int(window(windows))] = (round(windows)?.takeUnretainedValue() as? [NSNumber])?.map(\.floatValue).max() }
            return found
        }
    }()

    static func window(_ id: Int, on display: CGRect) -> Plate? {
        let ids = [UnsafeRawPointer(bitPattern: id)].withUnsafeBufferPointer { CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), 1, nil) }
        guard let list = CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]], let one = list.first, one[kCGWindowIsOnscreen as String] as? Bool == true else { return nil }
        var plate = Plate(one, display)
        plate?.round = rounds[id]?.round ?? 16
        return plate
    }

    init(id: Int = 0, low: SIMD2<Float>, high: SIMD2<Float>, round: Float = 12) { (self.id, self.low, self.high, self.round) = (id, low, high, round) }

    private init?(_ window: [String: Any], _ display: CGRect) {
        guard window[kCGWindowLayer as String] as? Int == 0, (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.1, let id = window[kCGWindowNumber as String] as? Int,
              let bounds = window[kCGWindowBounds as String], let rect = CGRect(dictionaryRepresentation: bounds as! CFDictionary), rect.width > 140, rect.height > 60, rect.intersects(display) else { return nil }
        self.init(id: id, low: SIMD2(Float(rect.minX - display.minX), Float(rect.minY - display.minY)), high: SIMD2(Float(rect.maxX - display.minX), Float(rect.maxY - display.minY)))
    }
}

/// The jelly itself: how it hangs, falls, sticks and wobbles. Points and seconds, y goes down.
struct Jelly {
    static let size: Float = 30
    /// How far the middle is from what it sticks to, in sizes.
    private static let sole: Float = 0.62

    struct Hold: Equatable {
        var id: Int, normal: SIMD2<Float>, along: Float
        func point(on plate: Plate) -> SIMD2<Float> {
            let far = plate.high - plate.low, low = (normal.x + normal.y < 0) == (id != 0)
            let space = Jelly.size * (id == 0 ? 0.9 : 0.35) // it may hang over the corner of a window, and lean on a wall
            func fit(_ length: Float) -> Float { min(max(along, min(space, length / 2)), max(length - space, length / 2)) }
            return normal.x == 0 ? SIMD2(plate.low.x + fit(far.x), low ? plate.low.y : plate.high.y) : SIMD2(low ? plate.low.x : plate.high.x, plate.low.y + fit(far.y))
        }
    }
    /// The edge under it with the corners at both ends, so that its rim can flow around them.
    private struct Rim {
        var along: Float, length: Float, round: Float, wall: Bool
        init(_ hold: Hold, _ plate: Plate) {
            let far = plate.high - plate.low, point = hold.point(on: plate) - plate.low, flat = hold.normal.x == 0
            // Sideways is to the right of its up.
            let forward = flat ? hold.normal.y < 0 : hold.normal.x > 0
            length = flat ? far.x : far.y
            along = forward ? (flat ? point.x : point.y) : length - (flat ? point.x : point.y)
            (round, wall) = (min(plate.round, length / 2), hold.id == 0)
        }
        /// Where a point `side` along the edge and `high` above it comes to when the edge is followed around the corner.
        func follow(_ side: Float, _ high: Float) -> SIMD2<Float> {
            let t = along + side, left = t < length / 2, inner = left ? t : length - t, over = round - inner
            if wall { return inner > 0 ? SIMD2(side, high) : SIMD2(left ? -along : length - along, high - inner * 0.8) } // flat against the wall and a little up it
            guard over > 0 else { return SIMD2(side, high) }
            let turn = min(over / round, .pi / 2), rest = max(over - round * .pi / 2, 0)
            // From the end of the edge inwards, and up.
            let x = round - (round + high) * sin(turn), y = (round + high) * cos(turn) - round - rest
            return SIMD2((left ? x : length - x) - along, y)
        }
    }
    private var rim: Rim?

    enum State: Equatable { case hidden, growing, flying, stuck(Hold), leaving, popping }

    /// Its own size, 1 being the biggest; how long it swells before it falls, and how fast it then goes sideways.
    var own: Float = 1, drift: Float = 0

    private(set) var state = State.hidden
    private(set) var place = SIMD2<Float>.zero, speed = SIMD2<Float>.zero, angle: Float = 0, grip: Float = 0
    /// How much it is stretched along its axis and bent sideways, each on a spring of its own.
    private(set) var stretch: Float = 0, lean: Float = 0
    /// It grows while it hangs and shrinks on the way back.
    private(set) var full: Float = 1
    /// Small drops that splash off: place, radius.
    var splashes: [SIMD3<Float>] { bits.map { SIMD3($0.place.x, $0.place.y, $0.size * max(1 - $0.age / 0.6, 0)) } }
    /// 1 while it hangs from the notch or returns into it.
    private(set) var tie: Float = 0
    /// Rises with each beat and fades.
    private(set) var glee: Float = 0
    var held = false
    /// A drop is born on a kick, hangs through the next one and falls on the one after it.
    private var kicks = 0, hanging = false

    private var stretching: Float = 0, leaning: Float = 0, spin: Float = 0, age: Float = 0, side: Float = 1
    private var anchor = SIMD2<Float>.zero, pull = SIMD2<Float>.zero, slack = SIMD2<Float>.zero, carried = SIMD2<Float>.zero, start = SIMD2<Float>.zero, clock: Float = 0
    private var bits: [(place: SIMD2<Float>, speed: SIMD2<Float>, size: Float, age: Float)] = []

    var up: SIMD2<Float> { SIMD2(sin(angle), -cos(angle)) }
    var right: SIMD2<Float> { SIMD2(cos(angle), sin(angle)) }
    var hold: Hold? { if case .stuck(let hold) = state { hold } else { nil } }

    mutating func appear(at x: Float) {
        guard state == .hidden else { return }
        (state, place, full, side, kicks) = (.growing, SIMD2(x, -Self.size), 0.6 * own, drift < 0 ? -1 : 1, 0)
    }

    mutating func leave() {
        guard state != .hidden, state != .leaving, state != .popping, !held else { return }
        (state, start, age, spin, hanging) = (.leaving, place, 0, 0, state == .growing)
    }

    /// Makes room for new ones.
    mutating func pop() {
        splash(6, 260)
        (state, age, spin, speed) = (.popping, 0, 0, .zero)
    }

    /// Neighbours on one edge push each other aside.
    mutating func shove(_ way: Float, on plate: Plate) {
        guard case .stuck(var hold) = state else { return }
        hold.along += way
        let point = hold.point(on: plate)
        hold.along = hold.normal.x == 0 ? point.x - plate.low.x : point.y - plate.low.y
        (state, anchor, rim) = (.stuck(hold), point, Rim(hold, plate))
    }

    mutating func beat(_ force: Float, kick: Bool) {
        side = -side
        glee = max(glee, force)
        stretching -= force * 6.5
        leaning += side * force * 3.5
        if force > 0.6, hold != nil, own == 1 || Int.random(in: 0..<3) == 0 { splash(2, force * 260) }
        if state == .growing, kick {
            kicks += 1
            if kicks == 2 { release() }
        }
    }

    mutating func grab() { (held, pull) = (true, .zero) }

    private mutating func release() { (state, age, stretching, speed, spin) = (.flying, 0, -2, SIMD2(drift, 0), drift / 90) }

    private mutating func splash(_ count: Int, _ force: Float) {
        for i in 0..<count where bits.count < 6 {
            let way = Float(i) - Float(count - 1) / 2 + Float.random(in: -0.3...0.3)
            bits.append((place + right * way * 14 + up * 4, right * way * force * 0.45 + up * force * Float.random(in: 0.8...1.2), Float.random(in: 3...5.5) * (0.4 + 0.6 * own), 0))
        }
    }

    /// The window it sits on has moved, or is gone.
    mutating func carry(on plate: Plate?, _ pass: Float) {
        guard let hold else { return }
        guard let plate else { (state, age, speed) = (.flying, 0, carried); return }
        let now = hold.point(on: plate), moved = (now - anchor) / max(pass, 0.001)
        // Whatever sits on a jerked window lags behind it.
        let jerk = (moved - carried).clamped(lowerBound: SIMD2(repeating: -1500), upperBound: SIMD2(repeating: 1500)) / Self.size
        leaning -= simd_dot(jerk, right) * 0.3
        stretching -= simd_dot(jerk, up) * 0.3
        (anchor, carried, rim) = (now, moved, Rim(hold, plate))
    }

    /// `hand` is the pointer that holds it, `bass`, `middle` and `treble` go up to 1.
    mutating func step(_ pass: Float, room: Plate, plates: [Plate], exit: SIMD2<Float>, hand: SIMD2<Float>?, bass: Float) {
        clock += pass
        age += pass
        glee *= exp(-pass / 0.16)
        for i in bits.indices {
            bits[i].speed.y += 900 * pass
            bits[i].place += bits[i].speed * pass
            bits[i].age += pass
        }
        bits.removeAll { $0.age > 0.6 }

        var aims = SIMD2<Float>(-0.2 * bass, 0) // the bass presses it flat
        let before = place
        switch state {
        case .hidden: return
        case .growing:
            // It bulges out at once, then slower and slower, and hangs there until a beat shakes it off.
            let part = 1 - pow(1 - min(age / 0.5, 1), 2.4)
            place = SIMD2(exit.x, exit.y - Self.size * 0.95 + Self.size * (0.95 + 1.15 * own) * part + 3 * bass)
            full = own * (0.6 + 0.4 * part)
            aims.x = 0.16 * part
            if age > 2.4 { release() } // the beats have stopped
        case .leaving:
            if hanging { start.x = exit.x } // the strip closes faster than this, and beside it is the menu bar
            let part = min(age / 0.45, 1), ease = part * part * (3 - 2 * part), goal = SIMD2(exit.x, exit.y - Self.size * 2.6) // all of it, however long it is drawn out
            place = start + (goal - start) * ease * part
            full = own * (1 - 0.4 * ease)
            speed = (place - before) / max(pass, 0.001)
            if part == 1 { state = .hidden; bits = [] }
        case .popping:
            full = own * max(1 - age / 0.12, 0)
            if age > 0.65 { state = .hidden }
        case .flying:
            if let hand {
                speed = ((hand - place) * 22).clamped(lowerBound: SIMD2(repeating: -4000), upperBound: SIMD2(repeating: 4000))
                place += speed * pass
                (spin, held) = (0, true)
                break
            }
            if held { (held, spin) = (false, min(max(speed.x / 150, -13), 13)) } // thrown
            speed.y += 2300 * pass
            speed = speed.clamped(lowerBound: SIMD2(repeating: -3400), upperBound: SIMD2(repeating: 3400))
            place += speed * pass
            full = min(full + pass * 3, own)
            if let hold = Self.contact(from: before, to: place, room: room, plates: plates, reach: Self.size * own * 0.75) { land(hold, hold.id == 0 ? room : plates.first { $0.id == hold.id }!) }
        case .stuck(let hold):
            if hold.id == 0 { (anchor, rim) = (hold.point(on: room), Rim(hold, room)) }
            slack *= exp(-pass / 0.045)
            carried *= exp(-pass / 0.1)
            speed = .zero
            place = anchor + hold.normal * Self.size * own * Self.sole + slack
            if let hand {
                if !held { grab() }
                if pull == .zero { pull = hand }
                let way = (hand - pull) / Self.size
                aims += SIMD2(simd_dot(way, up) * 0.42, simd_dot(way, right) * 0.5)
                if simd_length(way) > 2.6 { (state, age) = (.flying, 0); splash(3, 200) } // torn off
            } else if held {
                held = false
                if abs(stretch) < 0.25 { stretching -= 6 } // a poke
            }
        }

        // Two springs with hardly any friction: that is what makes it jelly.
        func swing(_ value: inout Float, _ rate: inout Float, _ aim: Float, _ hertz: Float, _ friction: Float) {
            let w = hertz * 2 * .pi * pow(own, -0.6) // the small ones tremble faster
            rate += ((aim - value) * w * w - 2 * friction * w * rate) * pass
            value += rate * pass
        }
        swing(&stretch, &stretching, aims.x, 3.3, 0.13)
        swing(&lean, &leaning, aims.y, 2.2, 0.11)
        if stretch < -0.5 || stretch > 1.15 { (stretch, stretching) = (min(max(stretch, -0.5), 1.15), 0) }
        if abs(lean) > 1.3 { (lean, leaning) = (lean > 0 ? 1.3 : -1.3, 0) }

        grip += ((hold != nil ? 1 : 0) - grip) * (1 - exp(-pass / 0.05))
        let near = state == .growing || state == .leaving || state == .flying && age < 0.5 && !held
        tie += ((near ? 1 : 0) - tie) * (1 - exp(-pass / 0.08))
        if state == .growing { tie = 1 }
        if let hold {
            angle += remainder(atan2(hold.normal.x, -hold.normal.y) - angle, 2 * .pi) * (1 - exp(-pass / 0.04))
        } else if held || state == .leaving {
            angle -= remainder(angle, 2 * .pi) * (1 - exp(-pass / 0.12))
        } else {
            angle += spin * pass
        }
    }

    private mutating func land(_ hold: Hold, _ plate: Plate) {
        let hit = -simd_dot(speed, hold.normal), along = SIMD2(-hold.normal.y, hold.normal.x)
        anchor = hold.point(on: plate)
        slack = place - anchor - hold.normal * Self.size * own * Self.sole
        (state, age, carried, rim) = (.stuck(hold), 0, .zero, Rim(hold, plate))
        stretching = -min(max(hit, 0) / 95, 13)
        leaning += min(max(simd_dot(speed, along) / 130, -11), 11)
        if hit > 500 { splash(5, min(hit * 0.28, 420)) }
    }

    /// Where the way from one point to another first touches an edge that can be seen.
    static func contact(from a: SIMD2<Float>, to b: SIMD2<Float>, room: Plate, plates: [Plate], reach: Float = size * 0.75) -> Hold? {
        let way = b - a
        var first: Float = 2, found: Hold?
        for (i, plate) in plates.enumerated() {
            var time: Float = 0, normal = SIMD2<Float>.zero
            if plate.holds(a, wider: reach) {
                if plate.holds(a) { continue } // it is in front of this window
                let gaps: [(Float, SIMD2<Float>)] = [(plate.low.x - a.x, [-1, 0]), (a.x - plate.high.x, [1, 0]), (plate.low.y - a.y, [0, -1]), (a.y - plate.high.y, [0, 1])]
                normal = gaps.max { $0.0 < $1.0 }!.1
                guard simd_dot(way, normal) < 0 else { continue }
            } else {
                let safe = SIMD2(abs(way.x) < 1e-4 ? 1e-4 : way.x, abs(way.y) < 1e-4 ? 1e-4 : way.y)
                let one = (plate.low - reach - a) / safe, two = (plate.high + reach - a) / safe, enter = simd_min(one, two), leave = simd_max(one, two)
                time = enter.max()
                guard time >= 0, time <= 1, time <= leave.min() else { continue }
                normal = enter.x > enter.y ? SIMD2(way.x > 0 ? -1 : 1, 0) : SIMD2(0, way.y > 0 ? -1 : 1)
            }
            guard time < first else { continue }
            let touch = a + way * time - plate.low, hold = Hold(id: plate.id, normal: normal, along: normal.x == 0 ? touch.x : touch.y)
            guard fits(hold, plate, room: room, before: plates[..<i]) else { continue }
            (first, found) = (time, hold)
        }
        if found == nil {
            let p = b - room.low
            if b.y > room.high.y - reach { found = Hold(id: 0, normal: [0, -1], along: p.x) }
            else if b.x < room.low.x + reach, way.x < 0 || b.x < room.low.x { found = Hold(id: 0, normal: [1, 0], along: p.y) }
            else if b.x > room.high.x - reach, way.x > 0 || b.x > room.high.x { found = Hold(id: 0, normal: [-1, 0], along: p.y) }
            else if b.y < room.low.y + reach, way.y < 0 { found = Hold(id: 0, normal: [0, 1], along: p.x) }
        }
        return found
    }

    /// There is room for it on that edge, and no other window in front.
    static func fits(_ hold: Hold, _ plate: Plate, room: Plate, before: ArraySlice<Plate>) -> Bool {
        let point = hold.point(on: plate)
        return room.holds(point + hold.normal * size * 1.6) && !before.contains { $0.holds(point + hold.normal * 3) }
    }

    /// A point of the round body, 1 being its radius, after everything that pulls at it.
    func bend(_ p: SIMD2<Float>) -> SIMD2<Float> {
        // On a surface it is a dome a little wider at the bottom, and even there its edge is round.
        let part = min(max((0.15 - p.y) / 0.95, 0), 1), foot = part * part * (3 - 2 * part), over = p.y + Self.sole, soft = max(0.36 - abs(over), 0)
        var x = p.x * (1 + 0.42 * foot * grip), y = p.y + (max(over, 0) + soft * soft / 1.44 - over) * grip
        let base = -Self.sole * grip, scale = max(1 + stretch, 0.4)
        y = base + (y - base) * scale
        // Below, the rim keeps its hold; above, it gets thinner as it gets longer.
        x *= 1 + (1 / sqrt(scale) - 1) * (1 - 0.6 * foot * grip)
        let high = max(y - base, 0) / 1.6
        x += lean * pow(high, 1.5) * (0.3 + 0.7 * grip)
        y -= lean * lean * high * 0.18 * grip
        var flat = SIMD2(x, y) * Self.size * full
        if let rim, grip > 0.01 {
            let floor = base * Self.size * full, high = max(flat.y - floor, 0), part = min(high / (Self.size * 0.9), 1)
            let bent = rim.follow(flat.x, high)
            let yields: Float = rim.wall ? 1 : 1 - part * part * (3 - 2 * part) // over a corner the top stays upright
            flat += (SIMD2<Float>(bent.x, bent.y + floor) - flat) * (yields * grip)
        }
        var way = right * flat.x + up * flat.y
        // In flight it is drawn out along its way.
        let fast = simd_length(speed)
        if grip < 0.99, fast > 1 {
            let along = speed / fast, more = min(fast / 4200, 0.6) * (1 - grip)
            way += along * simd_dot(way, along) * more - (way - along * simd_dot(way, along)) * more * 0.4
        }
        return place + way
    }
}

/// Drops rain out of the notch while music plays, stick to windows and tremble with the bass. They can be thrown.
struct DropView: NSViewRepresentable {
    let scene: Overlay.Scene

    final class Pond: Overlay {
        /// How many there are at a time: past that the oldest one bursts.
        static let points = 64, most = 14
        private struct Look {
            var size: Float, tie: Float, bass: Float, glee: Float
            /// The notch: its middle and bottom, and half of its width; then the axes of the body.
            var notch: SIMD4<Float>, axes: SIMD4<Float>
            /// Where its distances are kept: the corner and the step for a point.
            var slot: SIMD4<Float>
            var body: SIMD4<Float>, eyes: SIMD4<Float>, mouth: SIMD4<Float>, eye: SIMD4<Float>, shine: SIMD4<Float>
            var colors: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
            var bits: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        }
        /// How far every place is from the outlines, one drop to a slot. A dot for two points is enough: distances change smoothly, and that rounds off what corners are left.
        private static let slot = 140, row = 5
        private static let tools: (measure: MTLRenderPipelineState, show: MTLRenderPipelineState, distances: MTLTexture)? = {
            guard let gpu = MetersView.gpu, let library = try? gpu.makeLibrary(source: Glass.shader + shader, options: nil), let measure = Glass.pipeline(library, "whole", "measure", .r16Float),
                  let show = Glass.pipeline(library, "whole", "jelly", .bgra8Unorm, (.one, .oneMinusSourceAlpha)), let distances = Glass.texture(gpu, .r16Float, slot * row, slot * row, [.renderTarget, .shaderRead]) else { return nil }
            return (measure, show, distances)
        }()
        static var ready: Bool { tools != nil }

        /// One drop. It is drawn inside a square around it, just big enough.
        private final class Bead {
            static let side: CGFloat = 280
            /// Where it comes out from under the strip.
            var exit: Float
            /// What to draw next, and the corner of the square.
            var look: Look?, outline: [SIMD2<Float>] = [], corner = SIMD2<Float>.zero
            var jelly = Jelly(), blink = Float.random(in: 1...5), clock = Float.random(in: 0...9)
            init(own: Float, exit: Float) { (self.exit, jelly.own) = (exit, own) }
        }

        /// Drops on one edge share a picture: fourteen small ones took twice as long to hand over as they took to draw.
        private enum Place: Hashable { case edge(Int, SIMD2<Float>), exit, air(ObjectIdentifier) }
        private var panes: [Place: Pane] = [:], spare: [Pane] = []

        private var beads: [Bead] = [], touched: Bead?, since: Float = 9
        private var plates: [Plate] = [], room = Plate(low: .zero, high: .zero), crowded = false, looked = 0.0, moved = 0.0, asked = 0.0

        /// Five juicy tones of the cover; grey stays grey.
        override class func colors(_ tones: [SIMD3<Float>], _ lead: Float) -> [SIMD3<Float>] {
            (0..<5).map { i in
                var c = Dye.near(tones, lead, Float(i) / 4) / 255
                c -= 0.7 * c.min()
                return c / max(c.max(), 0.01)
            }
        }

        override func hit(_ force: Float, kick: Bool) { for bead in beads { bead.jelly.beat(force, kick: kick) } }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            touched = bead(at: pointer)
            guard let touched, let i = beads.firstIndex(where: { $0 === touched }) else { return }
            beads.append(beads.remove(at: i)) // a toy in use is the last one to burst
        }

        private func bead(at p: SIMD2<Float>) -> Bead? {
            beads.last { [.hidden, .leaving, .popping].contains($0.jelly.state) == false && simd_distance(p, $0.jelly.bend([0, 0.15])) < Jelly.size * max($0.jelly.own, 0.7) * 1.15 }
        }

        /// A new drop at a free place under the notch or the strip on every kick, or on every other one when there are many.
        private func rain(_ pass: Float, from edge: ClosedRange<Float>) {
            since += pass
            let living = beads.filter { $0.jelly.state != .popping && $0.jelly.state != .leaving }
            let now = kicked && (living.count < Self.most || kicks % 2 == 0) || since > 3 // music without kicks gets a rare drop
            kicked = false
            let swelling = beads.filter { $0.jelly.state == .growing }.map(\.exit)
            guard now, let x = ((0..<6).map({ _ in Float.random(in: edge) }) + [edge.lowerBound, edge.upperBound]).first(where: { x in swelling.allSatisfy { abs($0 - x) > 62 } }) else { return }
            since = 0
            let bead = Bead(own: beads.isEmpty ? 1 : .random(in: 0.5...1), exit: x)
            bead.jelly.drift = .random(in: 40...460) * (Bool.random() ? 1 : -1)
            bead.jelly.appear(at: x)
            beads.append(bead)
            if living.count >= Self.most { living.first { !$0.jelly.held && $0.jelly.hold != nil }?.jelly.pop() }
        }

        override func frame(_ pass: Float, _ screen: NSScreen, _ display: CGRect) {
            guard let window else { return }
            let mouse = pointer, pressed = NSEvent.pressedMouseButtons & 1 == 1
            if !pressed { touched = nil }

            // The places of the windows under the drops are asked for in every frame while something moves, and otherwise come with the list below.
            if pressed || last - moved < 0.4 {
                for id in Set(beads.compactMap { $0.jelly.hold?.id }) where id > 0 {
                    let now = Plate.window(id, on: display), i = plates.firstIndex { $0.id == id }
                    if now?.low != i.map({ plates[$0].low }) || now?.high != i.map({ plates[$0].high }) { moved = last }
                    if let now, let i { plates[i] = now }
                    for bead in beads where bead.jelly.hold?.id == id { bead.jelly.carry(on: now, max(Float(last - asked), pass)) }
                }
                asked = last
            }
            let island = strip()
            if last - looked > (beads.contains { $0.jelly.state == .flying } ? 0.12 : 0.25) {
                looked = last
                room = free(screen)
                let before = plates
                plates = Plate.windows(on: display)
                crowded = Ledge.crowded(Ledge.all(plates, room: room, island: island), plates, room: room)
                for bead in beads where bead !== touched {
                    guard let hold = bead.jelly.hold, hold.id > 0 else { continue }
                    let i = plates.firstIndex { $0.id == hold.id }
                    if i == nil || !Jelly.fits(hold, plates[i!], room: room, before: plates[..<i!]) { bead.jelly.carry(on: nil, pass); continue } // covered or closed: it falls
                    if let was = before.first(where: { $0.id == hold.id }), was.low != plates[i!].low || was.high != plates[i!].high {
                        moved = last
                        bead.jelly.carry(on: plates[i!], max(Float(last - asked), pass))
                    }
                }
                asked = last
            }

            listen(pass)
            let edge = Self.flat(island)
            if look.live, !crowded { rain(pass, from: edge) } else { for bead in beads { bead.jelly.leave() } }
            let solid = [island] + plates
            for bead in beads {
                if bead.jelly.hold?.id == -1 { bead.jelly.carry(on: island, pass) }
                bead.exit = min(max(bead.exit, edge.lowerBound), edge.upperBound)
                for _ in 0..<4 { bead.jelly.step(pass / 4, room: room, plates: solid, exit: SIMD2(bead.exit, island.high.y), hand: bead === touched ? mouse : nil, bass: bass) }
            }
            for (i, one) in beads.enumerated() {
                for other in beads[..<i] {
                    guard let a = one.jelly.hold, let b = other.jelly.hold, a.id == b.id, a.normal == b.normal, let plate = a.id == 0 ? room : solid.first(where: { $0.id == a.id }) else { continue }
                    let gap = a.along - b.along, need = (one.jelly.own + other.jelly.own) * Jelly.size * 1.2 - abs(gap)
                    guard need > 0 else { continue }
                    let push = min(need * 6 * pass, 3) * (gap < 0 ? -1 : 1)
                    if one !== touched { one.jelly.shove(push, on: plate) }
                    if other !== touched { other.jelly.shove(-push, on: plate) }
                }
            }

            // Only the drops themselves take the pointer, and never in the middle of someone else's drag.
            let over = touched != nil || !pressed && bead(at: mouse) != nil
            if window.ignoresMouseEvents == over { window.ignoresMouseEvents = !over }

            draw(mouse, pass, island)
            if beads.isEmpty, !look.live { since = 9; rest() }
        }

        private func draw(_ mouse: SIMD2<Float>, _ pass: Float, _ island: Plate) {
            guard let tools = Self.tools, let commands = MetersView.queue?.makeCommandBuffer() else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            beads.removeAll { $0.jelly.state == .hidden }
            let seen = beads.suffix(Self.row * Self.row) // shortcut: 25 slots, there are 14 drops and a few bursting; more slots if `most` grows past 20
            for bead in seen { sketch(bead, mouse, pass, island) }
            Glass.paint(commands, tools.distances, .clear, MTLClearColor(red: 100, green: 0, blue: 0, alpha: 0)) { encoder in
                encoder.setRenderPipelineState(tools.measure)
                for (i, bead) in seen.enumerated() {
                    let dot = 1 / Float(Self.slot * Self.row)
                    bead.look?.slot = SIMD4(Float(i % Self.row * Self.slot) * dot, Float(i / Self.row * Self.slot) * dot, dot / 2, dot / 2)
                    guard var look = bead.look, let part = Self.part(look.body.lowHalf - 36, look.body.highHalf + 36, SIMD2(repeating: Float(Bead.side)), 0.5) else { continue }
                    let x = i % Self.row * Self.slot, y = i / Self.row * Self.slot
                    encoder.setViewport(MTLViewport(originX: Double(x), originY: Double(y), width: Bead.side / 2, height: Bead.side / 2, znear: 0, zfar: 1))
                    encoder.setScissorRect(MTLScissorRect(x: x + part.x, y: y + part.y, width: part.width, height: part.height))
                    encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
                    encoder.setFragmentBytes(bead.outline, length: MemoryLayout<SIMD2<Float>>.stride * Self.points, index: 1)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                }
            }
            let groups = Dictionary(grouping: seen) { bead -> Place in
                switch bead.jelly.state {
                case .stuck(let hold): .edge(hold.id, hold.normal)
                case .growing, .leaving: .exit
                default: .air(ObjectIdentifier(bead))
                }
            }
            for (place, pane) in panes where groups[place] == nil {
                pane.glass.isHidden = true
                spare.append(pane)
                panes[place] = nil
            }
            let drawables = groups.compactMap { paint($0, $1, tools.show, tools.distances, commands) }
            guard !drawables.isEmpty else { return }
            commands.commit()
            commands.waitUntilScheduled()
            for drawable in drawables { drawable.present() }
        }

        /// A rectangle in points as whole dots inside the picture of a drop.
        private static func part(_ low: SIMD2<Float>, _ high: SIMD2<Float>, _ size: SIMD2<Float>, _ scale: Float) -> MTLScissorRect? {
            let from = simd_clamp((low * scale).rounded(.down), .zero, size * scale), to = simd_clamp((high * scale).rounded(.up), .zero, size * scale)
            return to.x > from.x && to.y > from.y ? MTLScissorRect(x: Int(from.x), y: Int(from.y), width: Int(to.x - from.x), height: Int(to.y - from.y)) : nil
        }

        /// Everything about the next picture of a drop.
        private func sketch(_ bead: Bead, _ mouse: SIMD2<Float>, _ pass: Float, _ island: Plate) {
            let side = Bead.side, jelly = bead.jelly, scale = window?.backingScaleFactor ?? 2
            bead.clock += pass
            let clock = bead.clock
            // Whole dots, or the picture would be blurred on the way.
            let s = Float(scale), corner = ((jelly.place - Float(side) / 2) * s).rounded(.toNearestOrAwayFromZero) / s

            let ripple = SIMD2(middle * 0.04 + bass * 0.03, treble * 0.007), gone: Float = jelly.full < 0.03 ? 1e4 : 0 // after it burst only the splashes are left
            let outline = (0..<Self.points).map { i -> SIMD2<Float> in
                let a = Float(i) / Float(Self.points) * 2 * .pi, free = 1 - jelly.grip * min(max((0.2 - sin(a)) / 0.5, 0), 1) // what holds on does not tremble
                let r = 1 + free * (ripple.x * sin(2 * a + clock * 7) + ripple.x * 0.6 * sin(3 * a - clock * 9) + ripple.y * sin(5 * a + clock * 17)) // long waves only: short ones give it corners
                return jelly.bend(SIMD2(cos(a), sin(a)) * r) - corner + gone
            }

            bead.blink -= pass
            if bead.blink < -0.13 { bead.blink = .random(in: 1.8...5) }
            let shut = bead.blink < 0 ? 1 - sin(-bead.blink / 0.13 * .pi) * 0.92 : 1, scared = jelly.held || jelly.state == .flying
            let toward = mouse - jelly.place, far = simd_length(toward), glance = far > 1 ? toward / far * min(far / 300, 1) * 0.13 : .zero
            let shift = SIMD2(simd_dot(glance, jelly.right), simd_dot(glance, jelly.up)), size = Jelly.size * jelly.full
            let left = jelly.bend(SIMD2(-0.34, 0.24) + shift) - corner, other = jelly.bend(SIMD2(0.34, 0.24) + shift) - corner, mouth = jelly.bend(SIMD2(0, -0.16) + shift * 0.7) - corner
            let shine = jelly.bend([-0.42, 0.45]) - corner, bits = jelly.splashes.map { SIMD4($0.x - corner.x, $0.y - corner.y, $0.z, 1) } + [SIMD4<Float>](repeating: .zero, count: 6)
            let wide = min(40, min(bead.exit - island.low.x, island.high.x - bead.exit) - island.round) // it stays under the flat part of the island
            func color(_ i: Int) -> SIMD4<Float> { SIMD4(colors[i], 1) }
            let look = Look(size: Float(side), tie: jelly.tie, bass: bass, glee: jelly.glee, notch: SIMD4(bead.exit - corner.x, island.high.y - corner.y, wide, clock), axes: SIMD4(jelly.right.x, jelly.right.y, jelly.up.x, jelly.up.y),
                            slot: .zero,
                            body: SIMD4(lowHalf: outline.reduce(outline[0], simd_min), highHalf: outline.reduce(outline[0], simd_max)), eyes: SIMD4(left.x, left.y, other.x, other.y),
                            mouth: SIMD4(mouth.x, mouth.y, size * (scared ? 0.11 : 0.15 + 0.05 * bass), size * (scared ? 0.13 : 0.035 + 0.15 * bass)),
                            eye: SIMD4(size * 0.095, size * (scared ? 0.21 : 0.17 - 0.07 * jelly.glee) * shut, jelly.own * 82, 0), shine: SIMD4(shine.x, shine.y, max(size, 0.01), 0),
                            colors: (color(0), color(1), color(2), color(3), color(4)), bits: (bits[0], bits[1], bits[2], bits[3], bits[4], bits[5]))
            (bead.look, bead.outline, bead.corner) = (look, outline, corner)
        }

        private func paint(_ place: Place, _ group: [Bead], _ pipeline: MTLRenderPipelineState, _ distances: MTLTexture, _ commands: MTLCommandBuffer) -> CAMetalDrawable? {
            let scale = window?.backingScaleFactor ?? 2, side = SIMD2(repeating: Float(Bead.side))
            // The glow ends 34 points from the body and the splashes; the rest of the square is empty.
            let parts = group.map { bead -> (low: SIMD2<Float>, high: SIMD2<Float>) in
                var low = bead.look!.body.lowHalf, high = bead.look!.body.highHalf
                for bit in bead.jelly.splashes where bit.z > 0.1 { (low, high) = (simd_min(low, SIMD2(bit.x, bit.y) - bead.corner - bit.z), simd_max(high, SIMD2(bit.x, bit.y) - bead.corner + bit.z)) }
                return (bead.corner + simd_clamp(low - 34, .zero, side), bead.corner + simd_clamp(high + 34, .zero, side))
            }
            let pane = panes[place] ?? spare.popLast() ?? Pane()
            panes[place] = pane
            var exact = false, low = parts.map(\.low).reduce(parts[0].low, simd_min), high = parts.map(\.high).reduce(parts[0].high, simd_max)
            if case .air = place { (exact, low, high) = (true, group[0].corner, group[0].corner + side) }
            guard let drawable = pane.fit(low, high, exact: exact, scale) else { return nil }
            Glass.paint(commands, drawable.texture, .clear, MTLClearColor()) { encoder in
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentTexture(distances, index: 0)
                for (bead, part) in zip(group, parts) {
                    guard var look = bead.look, let part = Self.part(part.low - pane.low, part.high - pane.low, pane.size, Float(scale)) else { continue }
                    let at = (bead.corner - pane.low) * Float(scale)
                    encoder.setViewport(MTLViewport(originX: Double(at.x), originY: Double(at.y), width: Bead.side * scale, height: Bead.side * scale, znear: 0, zfar: 1))
                    encoder.setScissorRect(part)
                    encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                }
            }
            pane.lay(on: self)
            pane.glass.zPosition = group.count == 1 ? 1 : 0
            return drawable
        }

        private static let shader = """
        struct Look { float size, tie, bass, glee; float4 notch, axes, slot, body, eyes, mouth, eye, shine, colors[5], bits[6]; };

        // The distance to the outline, below zero inside.
        static float shape(float2 p, constant float2 *v) {
            float d = dot(p - v[0], p - v[0]), s = 1;
            for (int i = 0, j = \(points - 1); i < \(points); j = i, i++) {
                float2 e = v[j] - v[i], w = p - v[i], b = w - e * clamp(dot(w, e) / max(dot(e, e), 1e-6), 0.0, 1.0);
                d = min(d, dot(b, b));
                bool3 c = bool3(p.y >= v[i].y, p.y < v[j].y, e.x * w.y > e.y * w.x);
                if (all(c) || all(!c)) s = -s;
            }
            return s * sqrt(d);
        }
        // Two drops that touch become one.
        static float melt(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
        static float box(float2 p, float2 middle, float2 half_, float4 axes) {
            p -= middle;
            p = float2(dot(p, axes.xy), dot(p, axes.zw));
            float round = min(half_.x, half_.y) * 0.98;
            float2 q = abs(p) - half_ + round;
            return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - round;
        }

        fragment float measure(Page page [[stage_in]], constant Look &look [[buffer(0)]], constant float2 *outline [[buffer(1)]]) { return shape(page.place * look.size, outline); }

        fragment float4 jelly(Page page [[stage_in]], constant Look &look [[buffer(0)]], texture2d<float> distances [[texture(0)]]) {
            constexpr sampler smooth(filter::linear);
            float2 p = page.place * look.size, middle = look.size / 2;
            const float reach = 34;
            float near = length(max(max(look.body.xy - p, p - look.body.zw), 0.0));
            for (int i = 0; i < 6; i++) if (look.bits[i].z > 0.1) near = min(near, length(p - look.bits[i].xy) - look.bits[i].z);
            if (near > reach) return 0;
            float d = distances.sample(smooth, look.slot.xy + p * look.slot.zw).r;
            for (int i = 0; i < 6; i++) if (look.bits[i].z > 0.1) d = melt(d, length(p - look.bits[i].xy) - look.bits[i].z, 9);
            float body = d, notch = 0;
            if (look.tie > 0.01) {
                float2 q = abs(p - look.notch.xy + float2(0, 60)) - float2(look.notch.z, 60);
                float edge = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
                d = melt(d, edge, 34 * look.tie);
                notch = smoothstep(10.0, -14.0, edge - max(body, 0.0) * 0.6); // the notch itself has no light around it
            }
            float across = 0.5 + dot(p - middle, look.axes.xy) / look.eye.z + 0.10 * sin(look.notch.w * 0.9 + p.y * 0.03), x = clamp(across, 0.0, 0.999) * 4;
            float3 color = mix(look.colors[int(x)], look.colors[int(x) + 1], fract(x)).rgb;
            float power = (0.62 + 0.55 * look.bass + 0.5 * look.glee) * (1 - notch);

            float inside = clamp(0.5 - d * 2, 0.0, 1.0), deep = max(-d, 0.0), out = max(d, 0.0);
            float3 light = color * (exp(-deep * deep / 2.2) * 1.05 + exp(-deep / 4.5) * 0.55) * power;
            light += color * (color + 0.4) * exp(-deep * deep / 0.7) * 0.35 * power; // the very edge
            // A window reflected in the wet back.
            float2 s = p - look.shine.xy;
            s = float2(dot(s, look.axes.xy), dot(s, look.axes.zw)) / look.shine.z;
            s = float2(s.x * 0.8 + s.y * 0.6, s.y * 0.8 - s.x * 0.6);
            light += 0.5 * smoothstep(1.0, 0.35, length(s / float2(0.09, 0.20)));
            float face = min(min(box(p, look.eyes.xy, look.eye.xy, look.axes), box(p, look.eyes.zw, look.eye.xy, look.axes)), box(p, look.mouth.xy, look.mouth.zw, look.axes));
            light = mix(light, float3(1), clamp(0.5 - face * 2, 0.0, 1.0) * step(d, 0.0));

            float glow = (exp(-out / 5.0) * 0.42 + exp(-out / 10.0) * 0.18) * power * (1 - smoothstep(reach * 0.5, reach, out));
            float2 rim = min(p, look.size - p);
            glow *= smoothstep(0.0, 24.0, min(rim.x, rim.y));
            float4 around = float4(color * glow, glow * 0.85);
            return float4(min(mix(around.rgb, light, inside), 1.0), min(mix(around.a, 1.0, inside), 1.0));
        }
        """
    }

    func makeNSView(context: Context) -> Pond {
        Pond(scene)
    }
    func updateNSView(_ view: Pond, context: Context) { view.look = scene }
}

struct Drop: View {
    let island: Island
    var under = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = island.revision
        let on = Toy.chosen(UserDefaults.standard.string(forKey: "toy"), turns: setting("toyTurns"), track: island.tracks) + (island.breach?.toys ?? [])
        ZStack { // those that are off stay here asleep, so that each can leave in its own way
            ForEach(Toy.allCases.filter { $0.under == under }, id: \.self) { toy in
                let scene = Overlay.Scene(island, still: reduceMotion || !on.contains(toy))
                if toy == .drops { DropView(scene: scene) } else { ToyView(scene: scene, toy: toy) }
            }
        }.ignoresSafeArea()
    }
}

/// The oscilloscope's line around the windows.
struct WindowWave: View {
    let island: Island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = island.revision
        ToyView(scene: Overlay.Scene(island, still: reduceMotion), toy: .wave).ignoresSafeArea()
    }
}
