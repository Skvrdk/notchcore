import AppKit
import simd

/// The colors of the cover for everything that is drawn: each effect asks here, so all of them change at the same moment and at the same pace.
final class Dye {
    /// Finds the place of a sound between the deepest and the highest one of the last seconds: every song uses all the colors.
    struct Span {
        var low: Float = 0.6, high: Float = 0.8
        /// From 0 to 1 for each tone.
        mutating func places(_ tones: [Float], _ pass: Float) -> [Float] {
            guard let least = tones.min(), let most = tones.max() else { return [] }
            let ease = min(pass / 5, 1)
            (low, high) = (min(least, low + (least - low) * ease), max(most, high + (most - high) * ease))
            return tones.map { min(max(($0 - low) / max(high - low, 0.06), 0), 1) }
        }
    }

    /// The part of the palette that the wallpaper's line uses: without the darkest colors and white.
    static let first = 100, wide = 115
    private var tones: [SIMD3<Float>] = [], base: [SIMD3<Float>] = [], aim: [SIMD3<Float>] = [], cover: NSImage?, heat: Heat?
    private var last = 0.0, hurry = 0.0, span = Span()
    /// Where in that part the line is on the whole right now, from bass to treble.
    private(set) var lead: Float = 0.5

    /// 256 colors from black to white. Several effects ask in one frame, and only the first moves it on.
    func now(_ cover: NSImage?, _ meters: SoundMeters?, at now: Double = CACurrentMediaTime(), _ heat: () -> Heat?) -> [SIMD3<Float>] {
        guard now - last > 0.006 || base.isEmpty else { return tones }
        let pass = min(Float(now - last), 1), heat = heat()
        last = now
        if base.isEmpty || cover !== self.cover {
            (self.cover, base) = (cover, FrameLayers.tones(of: cover))
            (aim, hurry) = ([], now + 0.5) // the next track's colors are there before the wallpaper opens again
        }
        if aim.isEmpty || heat != self.heat { (self.heat, aim) = (heat, FrameLayers.burn(base, heat)) }
        if tones.isEmpty { tones = aim }
        let ease = SIMD3<Float>(repeating: 1 - exp(-pass * (now < hurry ? 14 : 5)))
        for i in 0..<256 { tones[i] = simd_distance(tones[i], aim[i]) < 1 ? aim[i] : simd_mix(tones[i], aim[i], ease) }
        if let meters {
            let heard = meters.lock.withLock { meters.rate > 0 && meters.written > 4096 ? (0..<8).map { meters.tone(at: meters.written - 500 * ($0 + 1)) } : [] }, places = span.places(heard, pass)
            if !places.isEmpty { lead += (places.reduce(0, +) / Float(places.count) - lead) * (1 - exp(-pass * 9)) }
        }
        return tones
    }

    /// From a dark (0) to a bright color (1) close to those of the wallpaper's line right now.
    static func near(_ tones: [SIMD3<Float>], _ lead: Float, _ bright: Float) -> SIMD3<Float> {
        let at = Float(first) + Float(wide) * lead + (bright - 0.55) * 80, c = tones[Int(min(max(at, 84), 240))], top = c.max(), least = (0.35 + 0.65 * bright) * 255
        return top > 1 && top < least ? c * (least / top) : c
    }
}
