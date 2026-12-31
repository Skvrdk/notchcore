import Foundation
import simd

/// Figures of one stroke that move while they are there; worked out anew in every frame.
enum Shapes {
    private static func turn(_ v: inout SIMD4<Float>, _ i: Int, _ j: Int, _ angle: Float) {
        let (a, b) = (v[i], v[j])
        (v[i], v[j]) = (a * cos(angle) - b * sin(angle), a * sin(angle) + b * cos(angle))
    }

    /// The points lie at equal distances along the way, or the line would have holes.
    static func even(_ line: [SIMD2<Float>]) -> [SIMD2<Float>] {
        var far: [Float] = [0]
        for i in 1..<line.count { far.append(far[i - 1] + simd_distance(line[i - 1], line[i])) }
        let all = far[line.count - 1]
        var k = 0
        return (0..<Sketch.places).map {
            let at = Float($0) / Float(Sketch.places - 1) * all
            while k + 2 < line.count, at > far[k + 1] { k += 1 }
            let step = far[k + 1] - far[k]
            return simd_mix(line[k], line[k + 1], SIMD2(repeating: step > 0 ? min(max((at - far[k]) / step, 0), 1) : 0))
        }
    }

    /// All 32 edges of a tesseract in one closed stroke, none of them twice: for a calm track.
    private static let cube = [0, 8, 10, 2, 6, 14, 10, 11, 3, 7, 15, 11, 9, 1, 5, 13, 9, 8, 12, 14, 15, 13, 12, 4, 6, 7, 5, 4, 0, 2, 3, 1, 0]
    static func hypercube(_ size: SIMD2<Float>, turn time: Float, loud: Float, hop: Float) -> [SIMD3<Float>] {
        let big = size.y * (0.27 + 0.035 * loud) * 0.71
        let corners = (0..<16).map { i -> SIMD2<Float> in
            var v = SIMD4<Float>(i & 1 != 0 ? 1 : -1, i & 2 != 0 ? 1 : -1, i & 4 != 0 ? 1 : -1, i & 8 != 0 ? 1 : -1)
            turn(&v, 0, 3, time * 0.9)
            turn(&v, 0, 2, time * 0.55)
            turn(&v, 1, 2, 0.42)
            let near = 1 / (2.5 - 0.35 * hop - v.w * 0.62)
            return SIMD2(v.x, v.y) * (1.75 * near / (1 - 0.16 * v.z * near) * big)
        }
        return even(cube.map { corners[$0] }).map { SIMD3($0.x, $0.y + size.y * 0.04, 0.08) } // a little higher than the middle: the words are below
    }

    static let all: [(String, String)] = [("crystal", String(localized: "Кристалл")), ("strings", String(localized: "Струны")), ("skull", String(localized: "Череп")), ("bolt", String(localized: "Молния")), ("eye", String(localized: "Глаз")), ("spider", String(localized: "Паук")), ("heart", String(localized: "Разбитое сердце")), ("prism", String(localized: "Преломление")), ("cross", String(localized: "Перевёрнутый крест")), ("burst", String(localized: "Разлёт")), ("inside", String(localized: "Выворот"))]
    /// The 24 edges of a 16-cell in one stroke.
    private static let gem = [0, 7, 5, 6, 4, 7, 3, 6, 2, 5, 3, 4, 2, 7, 1, 6, 0, 5, 1, 4, 0, 3, 1, 2, 0]
    /// `since` is the time since the drop. The ends of the line are at the edges of the screen.
    static func figure(_ name: String, _ size: SIMD2<Float>, since: Float, hop: Float) -> [SIMD3<Float>] {
        if name == "prism" { return prism(size, since, hop) }
        if name == "cross" { return cross(size, since, hop) }
        if name == "burst" { return burst(size, since, hop) }
        if name == "inside" { return inside(size, since, hop) }
        if let solid = solid(name, since, hop) { return turned(solid, size, since, hop, most: name == "skull" ? 0.42 : 0.52, tilt: name == "spider" ? 0.12 : 0.08) }
        let part = size.y / 1107
        var line: [SIMD2<Float>] = []
        if name == "strings" {
            let wide = 560 + 50 * hop, high = 400 + 45 * hop, count = 9, drift = 0.45 * (1 + sin(since * 3 - .pi / 2))
            for i in 0...count {
                let up = (Float(i) + drift) / (Float(count) + 0.9), x = wide * (1 - up), y = high * up
                line += [[-x, 0], [0, y], [x, 0], [0, -y]]
            }
            line[line.count - 1] = [wide, 0]
        } else {
            let a = since * 1.1 + 1.8 * (1 - exp(-4 * since)), b = since * 0.8 + 0.5
            let corners = (0..<8).map { i -> SIMD2<Float> in
                var v = SIMD4<Float>()
                v[i / 2] = i % 2 == 1 ? 1 : -1
                turn(&v, 0, 3, a)
                turn(&v, 1, 2, b)
                turn(&v, 0, 2, b * 0.7)
                turn(&v, 1, 3, 0.6 + a * 0.5)
                return SIMD2(v.x, v.y) * ((330 + 60 * hop) * 1.75 / (1.75 - v.w * 0.7) / (1 - 0.2 * v.z))
            }
            line = [[-480, 0]] + gem.map { corners[$0] } + [[480, 0]]
        }
        let side = abs(line[0].x) * part + 1
        return even([[-size.x / 2, 0]] + line.map { $0 * part } + [[size.x / 2, 0]]).map {
            SIMD3($0, abs($0.y) < 0.001 && abs($0.x) > side ? 0.04 + 0.5 * simd_smoothstep(0, 1, (abs($0.x) - side) / (size.x / 4)) : 0.04)
        }
    }

    // MARK: figures with depth. x to the right, y up, z towards the viewer; 1 is 0.27 of the screen's height.

    private typealias Way = [SIMD3<Float>]
    private static func mirrored(_ way: Way) -> Way { way.reversed().map { SIMD3(-$0.x, $0.y, $0.z) } }
    private static func both(_ half: Way) -> Way { half + mirrored(half) }
    private static func mix(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ t: Float) -> Float {
        let one = 2 * b + (c - a) * t, two = (2 * a - 5 * b + 4 * c - d) * t * t, three = (3 * b - a - 3 * c + d) * t * t * t
        return (one + two + three) / 2
    }
    /// A soft line through all the points.
    private static func curve(_ way: Way) -> Way {
        var found = [way[0]]
        for i in 0..<way.count - 1 {
            let a = way[max(i - 1, 0)], b = way[i], c = way[i + 1], d = way[min(i + 2, way.count - 1)]
            for k in 1...8 {
                let t = Float(k) / 8
                found.append(SIMD3(mix(a.x, b.x, c.x, d.x, t), mix(a.y, b.y, c.y, d.y, t), mix(a.z, b.z, c.z, d.z, t)))
            }
        }
        return found
    }
    /// A flat outline made thick: its front, then its back with an edge to the front at each of `ties`, and along the front on to `end`.
    private static func thick(_ outline: Way, _ deep: Float, ties: Set<Int>, end: Int) -> Way {
        let front = outline.map { SIMD3($0.x, $0.y, deep) }
        var way = front
        for (i, p) in outline.enumerated() {
            let back = SIMD3(p.x, p.y, -deep)
            way += ties.contains(i) ? [back, front[i], back] : [back]
        }
        return way + front[0...end]
    }

    private static func solid(_ name: String, _ since: Float, _ hop: Float) -> Way? {
        switch name {
        case "skull": skull
        case "bolt": bolt
        case "eye": eye(since, hop)
        case "spider": spider(since, hop)
        case "heart": heart(since, hop)
        default: nil
        }
    }

    private static let skull: Way = {
        func bulge(_ x: Float, _ y: Float, _ more: Float) -> SIMD3<Float> {
            let a = x / 0.92, b = (y - 0.1) / 1.35
            return SIMD3(x, y, 0.72 * max(0, 1 - a * a - b * b).squareRoot() + more)
        }
        let left = SIMD3<Float>(-0.9, 0, 0)
        let top = both(curve([left, [-0.95, 0.3, 0], [-0.84, 0.66, 0], [-0.6, 0.92, 0], [-0.3, 1.06, 0], [0, 1.1, 0]]))
        let jaw = both(curve([left, [-0.82, -0.2, 0], [-0.6, -0.32, 0]]) + [[-0.55, -0.46, 0], [-0.5, -0.78, 0], [-0.36, -1, 0], [0, -1.04, 0]])
        let nape = top.map { SIMD3($0.x * 0.8, $0.y * 0.86, -0.62) }
        let rim: [SIMD2<Float>] = [[-0.68, 0.2], [-0.42, 0.26], [-0.13, 0.06], [-0.2, -0.14], [-0.42, -0.22], [-0.64, -0.08]]
        let eye = rim.map { bulge($0.x, $0.y, -0.02) }
        let bite: [SIMD2<Float>] = [[-0.42, -0.22], [-0.4, -0.62], [-0.3, -0.64], [-0.3, -0.86], [-0.3, -0.64], [-0.15, -0.66], [-0.15, -0.9], [-0.15, -0.66], [0, -0.67], [0, -0.91], [0, -0.67]]
        var face: Way = [left, eye[0], eye[1], eye[2], eye[3], [-0.4, 0.02, 0.2]]
        face += [eye[3], eye[4], eye[5], eye[0], eye[5], eye[4]]
        face += bite.map { bulge($0.x, $0.y, 0.1) }
        face += [[0, -0.36, 0.84], [-0.13, -0.4, 0.74], [-0.05, -0.08, 0.74], [0, -0.04, 0.76]]
        return top + nape.reversed() + both(face) + jaw.reversed() + jaw
    }()

    private static let bolt: Way = {
        let outline: Way = [[-0.5, -0.1, 0], [-0.08, -0.1, 0], [-0.3, -1, 0], [0.5, 0.2, 0], [0.08, 0.2, 0], [0.42, 1, 0], [0.2, 1, 0], [-0.5, -0.1, 0]]
        return thick(outline.map { $0 * 1.35 }, 0.26, ties: [1, 2, 3, 4, 5, 6], end: 3)
    }()

    /// The gaze wanders, the bass opens the pupil.
    private static func eye(_ since: Float, _ hop: Float) -> Way {
        let gaze = -0.3 * sin(since * 4 - 0.4)
        func disc(_ wide: Float, _ high: Float, _ count: Int) -> Way {
            (0...count).map {
                let a = Float.pi + Float($0) / Float(count) * 2 * .pi, x = wide * cos(a), y = high * sin(a), z = (1 - x * x - y * y).squareRoot() * 0.86
                return SIMD3(x * cos(gaze) - z * sin(gaze), y, x * sin(gaze) + z * cos(gaze))
            }
        }
        let lid = (0...40).map { i -> SIMD3<Float> in
            let x = Float(i) / 20 - 1
            return SIMD3(x * 1.35, 0.74 * pow(max(1 - x * x, 0), 0.8), 0.55 * (1 - x * x * 0.98).squareRoot())
        }
        var way: Way = []
        for (i, p) in lid.enumerated() {
            way.append(p)
            if [8, 14, 20, 26, 32].contains(i) { way += [SIMD3(p.x * 1.18, p.y * 1.42, p.z + 0.3), p] }
        }
        let iris = disc(0.5 + 0.05 * hop, 0.5 + 0.05 * hop, 40)
        way += lid.reversed().map { SIMD3($0.x, $0.y * -0.85, $0.z) }
        return way + iris + disc(0.12 + 0.06 * hop, 0.4, 20) + iris[0...20] + [[1.35, 0, 0.08]]
    }

    /// Hangs on a thread from under the notch; its legs stir and jump with the bass.
    private static func spider(_ since: Float, _ hop: Float) -> Way {
        func stir(_ k: Float) -> Float { 0.09 * sin(since * 11 + k * 2) + 0.12 * hop }
        func leg(_ root: SIMD3<Float>, _ knee: SIMD3<Float>, _ foot: SIMD3<Float>) -> Way { [root, knee, foot, foot, knee, root] }
        func rib(_ x: Float, _ z: Float) -> Way {
            let half: [SIMD2<Float>] = [[0.24, -0.22], [0.42, -0.5], [0.36, -0.84]], neck = SIMD3<Float>(0.05, -0.15, 0)
            return curve([neck] + half.map { SIMD3($0.x * x, $0.y, $0.x * z) } + [[0, -1.12, 0]] + half.reversed().map { SIMD3(-$0.x * x, $0.y, -$0.x * z) } + [neck])
        }
        let side = SIMD3<Float>(-0.17, 0, 0)
        var legs: Way = [[-1.75, 0, 0], [-1.2, 0.56 + stir(0), 0.5], [-0.18, 0.06, 0.05]]
        legs += leg([-0.17, 0.1, 0.05], [-0.72, 0.86 + stir(1), 0.6], [-0.98, 1.26 + stir(1), 0.1])
        legs += leg([-0.17, -0.03, 0], [-1.02, 0.12 + stir(2), 0.55], [-1.42, -0.7, 0])
        legs += leg([-0.14, -0.08, 0], [-0.66, -0.26 + stir(3), 0.6], [-0.92, -1.25, 0.1])
        legs.append(side)
        var way = legs + curve([side, [-0.2, 0.16, 0.05], [-0.1, 0.28, 0.05], [0, 0.3, 0]])
        way += [[0, 1.52, 0], [0, 0.3, 0]]
        way += curve([[0, 0.3, 0], [0.1, 0.28, 0.05], [0.2, 0.16, 0.05], [0.17, 0, 0]])
        way += rib(1, 0) + rib(0.7, 0.7) + rib(0, 1) + rib(0.7, -0.7)
        way.append([0.17, 0, 0])
        return way + mirrored(legs)
    }

    /// Two thick halves on one tip; the bass drives them apart.
    private static let half: (way: Way, back: Way) = {
        let left = SIMD3<Float>(-1.14, 0, 0), tip = SIMD3<Float>(0, -1.2, 0)
        let top = curve([left, [-1.2, 0.42, 0], [-0.98, 0.84, 0], [-0.6, 0.94, 0], [-0.28, 0.76, 0], [-0.14, 0.5, 0]])
        let crack: Way = [[-0.34, 0.24, 0], [-0.06, -0.02, 0], [-0.28, -0.34, 0], [-0.02, -0.6, 0], [-0.12, -0.86, 0], tip]
        let low = curve([tip, [-0.42, -0.86, 0], [-0.9, -0.4, 0], left]), n = top.count - 1
        let way = thick(top + crack + low, 0.24, ties: Set([0, 16] + (n...n + 6)), end: 0)
        return (way, way[(top.count + crack.count)..<(top.count + crack.count + low.count)].reversed())
    }()
    private static func heart(_ since: Float, _ hop: Float) -> Way {
        let a = 0.1 + 0.1 * hop + 0.05 * sin(since * 4), b: Float = -0.25
        let left = (half.way + half.back).map { p -> SIMD3<Float> in
            let y = p.y + 1.2, x = p.x * cos(a) - y * sin(a)
            return SIMD3(x * cos(b) - p.z * sin(b), p.x * sin(a) + y * cos(a) - 1.2, x * sin(b) + p.z * cos(b))
        }
        return left + mirrored(left)
    }

    /// Turns a figure from side to side, `most` at the farthest, and lets the line come in from the left and leave to the right.
    private static func turned(_ way: Way, _ size: SIMD2<Float>, _ since: Float, _ hop: Float, most: Float, tilt: Float) -> [SIMD3<Float>] {
        let part = size.y / 1107, big = 299 * part * 0.94 * (1 + 0.07 * hop), a = -most * sin(since * 3.3 - 1.35), b = tilt + 0.06 * sin(since * 2.3), side = (abs(way[0].x) * 299 + 30) * part
        let line = way.map { p -> SIMD2<Float> in
            let x = p.x * cos(a) - p.z * sin(a), deep = p.x * sin(a) + p.z * cos(a)
            let y = p.y * cos(b) - deep * sin(b), z = p.y * sin(b) + deep * cos(b)
            return SIMD2(x, y) * (big / (1 - 0.17 * z))
        }
        return even([[-size.x / 2, 0], [-side, 0]] + line + [[side, 0], [size.x / 2, 0]]).map {
            SIMD3($0, abs($0.y) < 0.001 && abs($0.x) > side ? 0.04 + 0.5 * simd_smoothstep(0, 1, (abs($0.x) - side) / (size.x / 4)) : 0.03)
        }
    }

    /// The line falls into a glass prism and leaves it as seven rays, every one of them alive; between the rays it turns back beyond the edge of the screen.
    private static func prism(_ size: SIMD2<Float>, _ since: Float, _ hop: Float) -> [SIMD3<Float>] {
        let part = size.y / 1107, big = 299 * part * 0.98 * (1 + 0.05 * hop), a = -0.42 * sin(since * 2.6 - 0.9), b: Float = 0.1, edge = size.x / 2
        func seen(_ p: SIMD3<Float>) -> SIMD2<Float> {
            let x = p.x * cos(a) - p.z * sin(a), deep = p.x * sin(a) + p.z * cos(a)
            return SIMD2(x, p.y * cos(b) - deep * sin(b)) * (big / (1 - 0.17 * (p.y * sin(b) + deep * cos(b))))
        }
        let front = ([[0, 1.08, 0.34], [-1.12, -0.82, 0.34], [1.12, -0.82, 0.34]] as Way).map(seen), back = ([[0, 1.08, -0.34], [-1.12, -0.82, -0.34], [1.12, -0.82, -0.34]] as Way).map(seen)
        let falls = seen([-0.64, 0, 0]), rays = 7, open = simd_smoothstep(0, 0.35, since) * (0.8 + 0.35 * hop)
        var line = [SIMD2(-edge, 0), falls] + front + [front[0], back[0], back[1], front[1], back[1], back[2], front[2], back[2], back[0], front[0], falls]
        for i in 0..<rays {
            let way = 1 - 2 * Float(i) / Float(rays - 1), high = 0.12 + 0.34 * way * open
            let leaves = seen([1.12 * (1.08 - high) / 1.9, high, 0]), far = SIMD2(edge + 30 * part, (-0.12 + 1.18 * way * open) * 299 * part)
            line += i % 2 == 0 ? [falls, leaves, far] : [far, leaves, falls]
        }
        return even(line).map {
            if $0.x < falls.x, abs($0.y) < 15 * part { return SIMD3($0, 0.04 + 0.5 * simd_smoothstep(0, 1, (falls.x - $0.x) / (size.x / 4))) }
            return SIMD3($0, $0.x > 300 * part ? 0.04 + 0.2 * simd_smoothstep(0, 1, ($0.x - 300 * part) / (350 * part)) : 0.03)
        }
    }

    /// A thick cross upside down: swings in from the side, then turns a little; the bass makes it thicker.
    private static func cross(_ size: SIMD2<Float>, _ since: Float, _ hop: Float) -> [SIMD3<Float>] {
        let part = size.y / 1107, big = 299 * part * 0.92 * (1 + 0.05 * hop), w = 0.2 + 0.03 * hop, deep = 0.2 + 0.05 * hop, side = 290 * part
        let a = 2.2 * exp(-7 * since) - 0.6 * sin(since * 3.1 - 1.2), b: Float = 0.1
        let outline: [SIMD2<Float>] = [[-0.86, 0], [-0.86, w], [-w, w], [-w, 1.42], [w, 1.42], [w, w], [0.86, w], [0.86, 0], [0.86, -w], [w, -w], [w, -0.8], [-w, -0.8], [-w, -w], [-0.86, -w], [-0.86, 0]]
        func seen(_ p: SIMD2<Float>, _ z: Float) -> SIMD2<Float> {
            let x = p.x * cos(a) - z * sin(a), far = p.x * sin(a) + z * cos(a)
            return SIMD2(x, p.y * cos(b) - far * sin(b)) * (big / (1 - 0.17 * (p.y * sin(b) + far * cos(b))))
        }
        let front = outline.map { seen($0, deep) }, back = outline.map { seen($0, -deep) }
        var line = [SIMD2(-size.x / 2, 0), SIMD2(-side, 0)] + front
        for i in back.indices { line += i % 7 == 0 ? [back[i]] : [back[i], front[i], back[i]] }
        line += front[0...7] + [SIMD2(side, 0), SIMD2(size.x / 2, 0)]
        return even(line).map {
            SIMD3($0, abs($0.y) < 0.001 && abs($0.x) > side ? 0.04 + 0.5 * simd_smoothstep(0, 1, (abs($0.x) - side) / (size.x / 4)) : 0.03)
        }
    }

    // MARK: figures for a calm track. Closed, one stroke each; `time` is how far they have turned.

    static let calms: [(String, String)] = [("cube", String(localized: "Гиперкуб")), ("simplex", String(localized: "Пятиячейник")), ("breath", String(localized: "Дыхание")), ("fractal", String(localized: "Фрактал"))]
    static func calm(_ name: String, _ size: SIMD2<Float>, turn time: Float, loud: Float, hop: Float) -> [SIMD3<Float>] {
        let way: [SIMD3<Float>], big: Float
        switch name {
        case "simplex": (way, big) = (simplex(time, hop), 1.08)
        case "breath": (way, big) = (breath(time, hop), 0.675)
        case "fractal": (way, big) = (fractal(time), 0.684 + 0.036 * hop)
        default: return hypercube(size, turn: time, loud: loud, hop: hop)
        }
        let wide = size.y * 0.27 * (1 + 0.13 * loud) * big
        return even(way.map { SIMD2($0.x, $0.y) * (wide / (1 - 0.17 * $0.z)) }).map { SIMD3($0.x, $0.y + size.y * 0.04, 0.08) } // as high as the hypercube
    }

    private static func turned(_ p: SIMD3<Float>, _ aside: Float, _ over: Float) -> SIMD3<Float> {
        var v = SIMD4(p, 0)
        turn(&v, 0, 2, aside)
        turn(&v, 1, 2, over)
        return SIMD3(v.x, v.y, v.z)
    }

    /// The middles of the ten edges of a four-dimensional pyramid, and the 30 edges between them.
    private static let middles: [SIMD4<Float>] = {
        let ends: [SIMD4<Float>] = [[1, 1, 1, -0.4472], [1, -1, -1, -0.4472], [-1, 1, -1, -0.4472], [-1, -1, 1, -0.4472], [0, 0, 0, 1.7889]]
        return (0..<5).flatMap { i in (i + 1..<5).map { (ends[i] + ends[$0]) / 2 } }
    }()
    private static let simplexWay = [0, 6, 9, 8, 7, 9, 5, 7, 4, 8, 3, 9, 2, 7, 1, 8, 6, 5, 4, 6, 3, 2, 5, 0, 4, 1, 3, 0, 2, 1, 0]
    private static func simplex(_ time: Float, _ hop: Float) -> [SIMD3<Float>] {
        let corners = middles.map { p -> SIMD3<Float> in
            var v = p
            turn(&v, 0, 3, time * 0.8)
            turn(&v, 1, 2, time * 0.45)
            turn(&v, 0, 2, 0.5)
            return SIMD3(v.x, v.y, v.z) * (2 / (2.5 - 0.35 * hop - v.w * 0.75))
        }
        return simplexWay.map { corners[$0] }
    }

    /// Eight triangles on common corners fold from a cuboctahedron into an octahedron and back; a small one inside does the opposite.
    private static let breathWay = [0, 5, 12, 2, 13, 8, 6, 11, 18, 16, 11, 4, 6, 1, 8, 18, 13, 12, 16, 5, 4, 0, 2, 1, 0]
    private static func breath(_ time: Float, _ hop: Float) -> [SIMD3<Float>] {
        func one(_ open: Float, _ edge: Float, _ aside: Float) -> [SIMD3<Float>] {
            let far = edge / (2 + 2 * open * open - 2 * open).squareRoot(), near = open * far
            return breathWay.map { i in
                let k = i / 3, a: Float = k & 1 != 0 ? 1 : -1, b: Float = k & 2 != 0 ? 1 : -1, c: Float = k & 4 != 0 ? 1 : -1
                let corner: SIMD3<Float> = i % 3 == 0 ? [0, b * near, c * far] : i % 3 == 1 ? [a * far, 0, c * near] : [a * near, b * far, 0]
                return turned(corner, aside, 0.42)
            }
        }
        let open = min(max(0.5 - 0.5 * cos(time * 1.3) + 0.18 * hop, 0), 1), outer = one(open, 1.72, time * 0.6)
        return outer + one(1 - open, 0.8, -time * 0.6) + [outer[0]]
    }

    /// A pyramid of 16 pyramids; edges are gone over twice only where the stroke cannot do without.
    private static let peaks: [SIMD3<Float>] = {
        var found: [SIMD3<Float>] = []
        func cut(_ middle: SIMD3<Float>, _ half: Float, _ left: Int) {
            for way in [[1, 1, 1], [1, -1, -1], [-1, 1, -1], [-1, -1, 1]] as [SIMD3<Float>] {
                let peak = middle + way * half
                if left > 0 { cut((peak + middle) / 2, half / 2, left - 1) } else if !found.contains(where: { simd_distance($0, peak) < 0.01 }) { found.append(peak) }
            }
        }
        cut(.zero, 1, 2)
        return found
    }()
    private static let fractalWay = [0, 3, 9, 29, 33, 32, 33, 31, 32, 26, 32, 30, 26, 25, 26, 23, 25, 24, 25, 22, 24, 20, 25, 21, 23, 22, 16, 23, 19, 22, 20, 21, 26, 28, 32, 29, 31, 30, 18, 31, 27, 30, 28, 29, 27, 28, 9, 8, 6, 9, 27, 18, 17, 15, 18, 12, 17, 16, 14, 17, 11, 14, 15, 13, 14, 10, 13, 10, 15, 12, 11, 10, 12, 4, 10, 4, 11, 16, 19, 21, 7, 20, 19, 7, 8, 5, 7, 2, 8, 3, 6, 5, 4, 6, 1, 4, 1, 5, 2, 3, 1, 2, 0, 1, 0]
    private static func fractal(_ time: Float) -> [SIMD3<Float>] {
        let corners = peaks.map { turned($0, time * 0.6, 0.62 + 0.25 * sin(time * 0.5)) }
        return fractalWay.map { corners[$0] }
    }

    // MARK: two more strokes at a drop

    /// The way as it is seen, coming in from the left and leaving to the right; `side` is where the figure begins, in points of a screen 1107 high.
    private static func seen(_ way: Way, _ size: SIMD2<Float>, big: Float, side: Float) -> [SIMD3<Float>] {
        let wide = 299 * big * size.y / 1107, side = side * size.y / 1107
        let line = way.map { SIMD2($0.x, $0.y) * (wide / (1 - 0.17 * $0.z)) }
        return even([[-size.x / 2, 0], [-side, 0]] + line + [[side, 0], [size.x / 2, 0]]).map {
            SIMD3($0, abs($0.y) < 0.001 && abs($0.x) > side ? 0.04 + 0.5 * simd_smoothstep(0, 1, (abs($0.x) - side) / (size.x / 4)) : 0.03)
        }
    }

    /// The eight faces of an octahedron fly together at the drop, and every beat of the bass drives them apart again.
    private static func burst(_ size: SIMD2<Float>, _ since: Float, _ hop: Float) -> [SIMD3<Float>] {
        let apart = (0.1 + 0.42 * hop + 0.4 * exp(-6 * since)) / 1.732, faces = [0, 1, 3, 2, 6, 7, 5, 4] // neighbours share an edge
        var way: Way = [], k = 0
        for (i, face) in faces.enumerated() {
            let sides = SIMD3<Float>(face & 1 != 0 ? 1 : -1, face & 2 != 0 ? 1 : -1, face & 4 != 0 ? 1 : -1)
            var corners = [k, (k + 1) % 3, (k + 2) % 3, k]
            if faces[(i + 1) % 8] ^ face == 1 << k { // the next face lacks this corner
                k = (k + 1) % 3
                corners.append(k)
            }
            for corner in corners {
                var p = sides * apart
                p[corner] += sides[corner] * 1.12
                way.append(turned(p, -1.3 * since - 0.35, 0.3))
            }
        }
        return seen(way, size, big: 0.92, side: 430)
    }

    /// A pyramid of one square spiral, in to its top and out again, turns inside out; the bass draws it longer.
    private static let spiral: [SIMD2<Float>] = {
        let half = (0...420).map { i -> SIMD2<Float> in
            let t = Float(i) / 420, a = Float.pi * (1 + 7 * t), way = SIMD2(cos(a), sin(a))
            return way * (1.2 * (1 - 0.94 * t) / max(abs(way.x), abs(way.y)))
        }
        return half + half.reversed().map { -$0 }
    }()
    private static func inside(_ size: SIMD2<Float>, _ since: Float, _ hop: Float) -> [SIMD3<Float>] {
        let deep = (1.25 + 0.35 * hop) * sin(since * 3.3 - 0.9), aside = 0.45 + 0.3 * sin(since * 3.1 - 1.2) - 1.1 * exp(-7 * since)
        let way = spiral.map { turned(SIMD3($0.x, deep * (0.8 - max(abs($0.x), abs($0.y))), $0.y), -aside, 0.5) }
        return seen(way, size, big: 0.95, side: 470)
    }
}
