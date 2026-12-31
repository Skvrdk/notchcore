import simd

/// A Christmas tree in one stroke of the oscilloscope's line, from the ground up: the trunk, ever shorter swings from side to side, and the star.
enum Tree {
    private static let swings = 9

    /// Points `step` apart: how far each is from the middle of the ground, in points, and how much of the sound it takes. `hop` is a kick, from 0 to 1.
    static func line(_ size: SIMD2<Float>, step: Float, hop: Float) -> [SIMD3<Float>] {
        let tall = size.y * 0.465, wide = size.y * 0.26, foot = size.y * 0.09, star = SIMD2(Float(0), foot + tall + 30)
        var all: [SIMD3<Float>] = []
        /// Hangs through by `sag` in the middle.
        func go(_ a: SIMD2<Float>, _ b: SIMD2<Float>, sag: Float = 0, _ give: Float) {
            let count = max(Int(((simd_distance(a, b) + sag) / step).rounded(.up)), 1)
            for i in 0..<count {
                let t = Float(i) / Float(count), slack = 4 * t * (1 - t)
                all.append(SIMD3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t - sag * slack, give * (0.35 + 0.65 * slack)))
            }
        }
        func tip(_ k: Int) -> SIMD2<Float> { let up = Float(k) / Float(swings); return SIMD2((k % 2 == 0 ? -1 : 1) * wide * (1 - up), foot + tall * up) }
        go([0, 0], [0, foot * 0.7], 0.02)
        go([0, foot * 0.7], tip(0), 0.06)
        for k in 0..<swings { go(tip(k), tip(k + 1), sag: abs(tip(k).x) * 0.16, 0.1 * (1 - 0.7 * Float(k) / Float(swings))) }
        for i in all.indices { all[i].x *= 1 + 0.04 * hop }
        func corner(_ k: Int) -> SIMD2<Float> { let angle = Float.pi + Float(k) * .pi / 5; return star + SIMD2(sin(angle), cos(angle)) * 30 * (k % 2 == 0 ? 0.45 : 1) }
        go(tip(swings), corner(0), 0.01)
        let from = all.count
        for k in 0..<10 { go(corner(k), corner(k + 1), 0.012) }
        all.append(SIMD3(corner(10), 0.012))
        for i in from..<all.count { let off = SIMD2(all[i].x, all[i].y) - star; (all[i].x, all[i].y) = (star.x + off.x * (1 + 0.4 * hop), star.y + off.y * (1 + 0.4 * hop)) }
        return all
    }
}
