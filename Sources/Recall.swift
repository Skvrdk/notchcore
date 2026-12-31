import CryptoKit
import Foundation
import simd

/// What an earlier listening left behind: how loud the bass, the middle and the treble were and how hard the track was, twenty times a second. No sound can be made of that, and a file's name does not tell the track.
/// With the whole course at hand the drops are plain to see, so the second time they are known beforehand.
struct Recall {
    static let pace: Float = 20
    struct Heard: Codable {
        /// Four bytes for each twentieth of a second, all 0 where it was not heard.
        var curve = [UInt8]()
        /// The drops that were found while it played.
        var drops: [Float] = []

        var count: Int { curve.count / 4 }
        func has(_ i: Int) -> Bool { i >= 0 && i < count && curve[i * 4] > 0 }
        mutating func put(_ i: Int, _ four: some Sequence<UInt8>) {
            guard i >= 0, i < 20 * 60 * 20 else { return } // twenty minutes are enough
            if i >= count { curve += [UInt8](repeating: 0, count: (i + 1) * 4 - curve.count) }
            for (k, x) in four.enumerated() { curve[i * 4 + k] = x }
        }
    }

    /// An earlier listening, its drops, and up to where it was heard without a gap from each place. Takes a moment to work out.
    struct Known {
        let heard: Heard, drops: [Float], reach: [Int]
        init(_ heard: Heard) {
            var reach = [Int](repeating: 0, count: heard.count)
            for i in reach.indices.reversed() { reach[i] = !heard.has(i) ? i : i + 1 < reach.count && heard.has(i + 1) ? reach[i + 1] : (2...4).first { heard.has(i + $0) }.map { reach[i + $0] } ?? i + 1 }
            (self.heard, self.drops, self.reach) = (heard, Recall.drops(heard), reach)
        }
    }

    private(set) var key: String?
    /// The earlier listening, and this one.
    var known: Known?
    private var fresh = Heard()
    /// The place in the track by the player's own clock, and how much later that place is in the earlier listening.
    private var clock = -1.0, lag: Float = 0, plays = false
    private(set) var matched = false
    private var slot = -1, top = SIMD4<Float>.zero, run = 0, good = 0, bad = 0, misses = 0

    init(_ key: String? = nil) { self.key = key }

    /// Whether the same track began anew.
    func again(_ position: Double) -> Bool { clock > 30 && position < 2 }

    /// The player's word is only a rough one, but it tells when somebody jumps through the track.
    mutating func locate(_ position: Double, plays: Bool) {
        if plays, !self.plays || abs(position - clock) > 0.4 { (clock, run, slot) = (position, 0, -1); matched = matched && abs(position - clock) < 2 }
        self.plays = plays
    }

    static func byte(_ x: Float) -> UInt8 { UInt8(1 + 254 * min(max((20 * log10(max(x, 1e-6)) + 72) / 78, 0), 1)) }
    static func level(_ b: UInt8) -> Float { b < 2 ? 0 : pow(10, (Float(b - 1) / 254 * 78 - 72) / 20) }

    /// Stepped like the course. Seconds to the next drop, a large number if none comes any more, or nil while nothing is known; at the drop itself it stays below zero for a moment.
    mutating func step(_ bass: Float, _ middle: Float, _ treble: Float, _ hard: Float) -> Float? {
        guard key != nil, plays, clock >= 0 else { return nil }
        clock += 1 / 60
        let now = Int(clock * Double(Self.pace))
        if now != slot {
            if slot >= 0, now == slot + 1 {
                fresh.put(slot, [Self.byte(top.x), Self.byte(top.y), Self.byte(top.z), UInt8(1 + 254 * min(max(top.w, 0), 1))])
                run += 1
                if run >= 60, run % 10 == 0, known != nil { match() }
            }
            (slot, top) = (now, .zero)
        }
        top = simd_max(top, SIMD4(bass, middle, treble, hard))
        guard matched, let known else { return nil }
        let at = Float(clock) + lag, place = Int(at * Self.pace)
        guard (place - 1...place + 1).contains(where: known.heard.has) else { return nil }
        let end = Float(known.reach[max(place - 1, 0)..<min(place + 2, known.reach.count)].max() ?? 0) / Self.pace
        if let next = known.drops.first(where: { $0 > at - 0.15 }), next < end { return next - at }
        return end > at + 5 ? 999 : nil // a drop is only seen when some seconds after it are there
    }

    /// A drop that the course found on its own.
    mutating func note() { if key != nil, plays { fresh.drops.append(Float(clock)) } }

    /// Lays the last eight seconds over the earlier listening. More than half a second the player is never wrong, and within that a beat fits only once.
    private mutating func match() {
        guard let old = known?.heard else { return }
        let wide = min(run, 160), from = slot - wide + 1, here = lag * Self.pace
        func like(_ shift: Int) -> Float? {
            var sum: Float = 0, bands: Float = 0
            for band in 0..<3 {
                var n: Float = 0, x: Float = 0, y: Float = 0, xx: Float = 0, yy: Float = 0, xy: Float = 0
                for i in from...slot where fresh.has(i) && old.has(i + shift) {
                    let a = Float(fresh.curve[i * 4 + band]), b = Float(old.curve[(i + shift) * 4 + band])
                    (n, x, y, xx, yy, xy) = (n + 1, x + a, y + b, xx + a * a, yy + b * b, xy + a * b)
                }
                guard n > Float(wide) * 0.7 else { return nil }
                let vx = xx / n - x * x / n / n, vy = yy / n - y * y / n / n
                guard vx > 25 || vy > 25 else { continue } // a tone that just stands there fits everywhere
                (sum, bands) = (sum + (xy / n - x * y / n / n) / max(vx * vy, 1).squareRoot(), bands + 1)
            }
            return bands > 0 ? sum / bands : nil
        }
        let marks = (-12...12).compactMap { s in like(s).map { (s, $0) } }
        guard let best = marks.max(by: { $0.1 - abs(Float($0.0) - here) * 0.008 < $1.1 - abs(Float($1.0) - here) * 0.008 }) else { return }
        guard best.1 > 0.6 else {
            (bad, misses) = (bad + 1, misses + 1)
            if misses >= 6 { matched = false }
            return
        }
        // Between two slots: the top of the curve through the best one and its neighbours.
        var fine: Float = 0
        if let a = marks.first(where: { $0.0 == best.0 - 1 })?.1, let c = marks.first(where: { $0.0 == best.0 + 1 })?.1, a + c < 2 * best.1 { fine = min(max((a - c) / (a + c - 2 * best.1) / 2, -0.5), 0.5) }
        let new = (Float(best.0) + fine) / Self.pace
        lag = matched && abs(new - lag) < 0.08 ? lag + (new - lag) * 0.3 : new
        (good, misses, matched) = (good + 1, 0, true)
    }

    /// Both listenings together; nil if there is nothing worth keeping. Another version of the track takes the place of the first.
    func sum(_ kept: Bool) -> Heard? {
        guard let old = known?.heard, kept else { return Self.worth(fresh) ? fresh : nil }
        guard good > bad else { return bad > 20 && Self.worth(fresh) ? fresh : nil }
        var all = old, new = 0
        let shift = Int((lag * Self.pace).rounded())
        for i in 0..<fresh.count where fresh.has(i) && !old.has(i + shift) { all.put(i + shift, fresh.curve[i * 4..<i * 4 + 4]); new += 1 }
        all.drops += fresh.drops.map { $0 + lag }
        return new > 40 ? all : nil
    }
    /// Half a minute of a track that gets hard: in all others nothing waits for a drop.
    private static func worth(_ heard: Heard) -> Bool {
        let all = (0..<heard.count).filter(heard.has)
        return all.count > 600 && all.contains { heard.curve[$0 * 4 + 3] > 153 }
    }

    /// Where the bass or everything bright comes back after a rest, at once, for good, and louder than what was there before; and of the drops found on the way those that hold what they promised.
    static func drops(_ heard: Heard) -> [Float] {
        let n = heard.count
        var all = (0..<4).map { band in (0..<n).map { i in heard.has(i) ? band == 3 ? Float(heard.curve[i * 4 + 3] - 1) / 254 : level(heard.curve[i * 4 + band]) : -1 } }
        for band in 0..<4 { for i in 1..<max(n, 1) where all[band][i] < 0 && all[band][i - 1] >= 0 && (1...3).contains(where: { i + $0 < n && heard.has(i + $0) }) { all[band][i] = all[band][i - 1] } }
        /// The peak of the beat around each place.
        let wide = all.map { x in x.indices.map { i in x[max(i - 6, 0)...min(i + 6, n - 1)].max()! } }
        func usual(_ x: [Float]) -> Float { let s = x.filter { $0 >= 0 }.sorted(); return s.isEmpty ? 1 : max(s[s.count * 9 / 10], 1e-4) }
        let most = wide.map(usual)
        func mean(_ x: [Float], _ r: Range<Int>) -> Float { let v = r.clamped(to: 0..<n).map { x[$0] }.filter { $0 >= 0 }; return v.isEmpty ? 0 : v.reduce(0, +) / Float(v.count) }
        func share(_ x: [Float], _ r: Range<Int>, above: Float) -> Float { let v = r.clamped(to: 0..<n).map { x[$0] }.filter { $0 >= 0 }; return v.count < r.count * 3 / 4 ? 0 : Float(v.filter { $0 > above }.count) / Float(v.count) }
        let power = (0..<n).map { i in all[0][i] < 0 ? -1 : all[0][i] / most[0] + all[1][i] / most[1] + all[2][i] / most[2] }, full = usual((0..<n).map { i in power[i] < 0 ? -1 : mean(power, i - 20..<i + 20) })
        /// How much fuller the bass and the middle get here; the treble is loudest in the noise before a drop.
        func gain(_ i: Int) -> Float { (0...1).reduce(0) { $0 + (mean(all[$1], i..<i + 30) - mean(all[$1], i - 20..<i)) / most[$1] } }
        func starts(_ i: Int) -> Bool { i > 0 && i < n && all[0][i] > 0.5 * most[0] && all[0][i] > 1.25 * all[0][i - 1] }
        var found: [(at: Int, much: Float)] = []
        // They were found a little late: the bass had to prove itself.
        let noted = heard.drops.compactMap { one -> Int? in
            let i = Int(one * pace)
            return (i - 14..<i + 2).clamped(to: 1..<max(n, 1)).max { gain($0) < gain($1) }
        }
        func judge(_ first: Int, _ band: Int, least: Float, noted known: Bool = false) {
            func top(_ i: Int) -> Float { all[band][i..<min(i + 6, n)].max()! }
            guard known || top(first) > 0.6 * all[band][first..<min(first + 40, n)].max()! && all[band][max(first - 20, 0)..<max(first - 1, 1)].max()! < 0.6 * top(first) else { return } // a bass that fades in is no drop
            // Single kicks may come before the drop: it is where everything else sets in.
            let i = known || noted.contains { abs($0 - first) < 7 } ? first : noted.first { $0 > first && $0 < first + 90 && gain($0) > 0.05 } ?? (first..<min(first + 80, n)).filter { $0 == first || starts($0) && mean(power, first..<$0) < 0.7 * mean(power, $0..<$0 + 80) }.max { gain($0) < gain($1) - 0.05 } ?? first
            let after = mean(power, i..<i + 80), much = after / max(mean(power, i - 80..<i), 0.02 * full)
            guard share(wide[0], i + 6..<i + 80, above: 0.5 * most[0]) > 0.85, after > 0.65 * full, much > least,
                  all[3][i..<min(i + 120, n)].max()! > 0.6 else { return }
            found.append((i, much))
        }
        for (band, short, part) in [(0, 20, Float(0.5)), (2, 60, 0.35)] {
            var last = -1
            for i in 0..<n {
                if all[band][i] < 0 { last = i; continue }
                guard all[band][i] > part * most[band] else { continue }
                if i - last > short { judge(i, band, least: band == 2 ? 1.6 : i - last > 60 ? 0 : 1.2) } // a long rest needs no other proof
                last = i
            }
        }
        for at in noted where !found.contains(where: { abs($0.at - at) < 80 }) { judge(at, 0, least: 0, noted: true) }
        found.sort { $0.at < $1.at }
        var kept: [(at: Int, much: Float)] = []
        for one in found { if let before = kept.last, one.at - before.at < 80 { if one.much > before.much { kept[kept.count - 1] = one } } else { kept.append(one) } }
        return kept.map { (Float($0.at) + 0.4) / pace }
    }

    // MARK: Files

    private static let files = DispatchQueue(label: "local.notchcore.recall", qos: .utility)
    /// The folder keeps the first name of the app, or the tracks it remembers would be lost.
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "Notchcore/Heard", directoryHint: .isDirectory) }
    private static func file(_ key: String) -> URL { folder.appending(path: SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".heard") }
    private static func list() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "heard" } }

    /// Keeps what was heard of the last track, then looks for the next one.
    static func turn(_ last: Recall, _ next: String?, _ then: @escaping (Known) -> Void) {
        files.async {
            if let key = last.key {
                let place = file(key)
                if let heard = last.sum(FileManager.default.fileExists(atPath: place.path)), let data = try? PropertyListEncoder.small.encode(Kept(heard)) {
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? data.write(to: place, options: .atomic)
                    func age(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
                    let all = list() // shortcut: at most a thousand tracks (about 20 MB), the oldest go first
                    if all.count > 1000 { for old in all.sorted(by: { age($0) < age($1) }).prefix(all.count - 1000) { try? FileManager.default.removeItem(at: old) } }
                }
            }
            if let next, let data = try? Data(contentsOf: file(next)), let kept = try? PropertyListDecoder().decode(Kept.self, from: data), let heard = kept.heard { then(Known(heard)) }
        }
    }
    static var count: Int { files.sync { list().count } }
    static func forget() { files.sync { for one in list() { try? FileManager.default.removeItem(at: one) } } }

    /// Bytes as one piece: a list of numbers would take eight times the space.
    struct Kept: Codable {
        var curve: Data, drops: [Float]
        init(_ heard: Heard) { (curve, drops) = (Data(heard.curve), heard.drops) }
        var heard: Heard? { curve.count % 4 == 0 && curve.count <= 96_000 && drops.allSatisfy { $0 >= 0 && $0 <= Float(curve.count / 4 + 20) / pace } ? Heard(curve: [UInt8](curve), drops: drops) : nil }
    }
}

private extension PropertyListEncoder { static var small: PropertyListEncoder { let e = PropertyListEncoder(); e.outputFormat = .binary; return e } }
