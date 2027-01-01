import CoreText
import Foundation
import Metal
import simd

/// The words of a song in hyperspeed: each line flies in another way; in the calm before a drop the line gathers around the seal, and the drop smashes it.
final class Chant {
    /// Some of a line's words that are shown together: when they are sung, and for how long.
    struct Piece: Equatable { var text: String, at: Double, lasts: Double }
    enum Way: String, CaseIterable { case towards, walls, gate, bolt, phrase }
    /// The ways of the flight, as the settings name them.
    static let flights: [(String, String)] = [(Way.towards, String(localized: "Летят навстречу")), (.walls, String(localized: "По стенам тоннеля")), (.gate, String(localized: "Ворота: половины по бокам")), (.bolt, String(localized: "Молния выжигает слово"))].map { ($0.0.rawValue, $0.1) }
    /// `size`: the capitals' height; `turn`: which corner or wall; `broken`: seconds since a drop smashed it. Lengths are heights of the screen, `wide` is heights of a capital.
    private struct Word { var text: String, way: Way, spot = SIMD2<Float>.zero, size: Float, wide: Float, age: Float = 0, life: Float, turn: Int, broken: Float? = nil }

    /// How long a word takes to sing beside others: its syllables count most.
    private static func weight(_ word: String) -> Double {
        var syllables = 0, was = false
        for letter in (word.applyingTransform(.toLatin, reverse: false) ?? word).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) { // any script
            let sounds = "aeiouy".contains(letter)
            if sounds && !was { syllables += 1 }
            was = sounds
        }
        return 2 * Double(max(syllables, 1)) + 0.4 * Double(word.count)
    }
    /// Seconds to a unit of weight: songs differ fourfold, but most lines of one follow each other without a pause.
    static func pace(_ lyrics: [LyricLine]) -> Double {
        let all = zip(lyrics, lyrics.dropFirst()).compactMap { line, next -> Double? in
            let much = line.text.split(whereSeparator: \.isWhitespace).reduce(0) { $0 + weight(String($1)) }, gap = next.time - line.time
            return much > 8 && gap > 0.4 && gap < 12 ? gap / much : nil
        }.sorted()
        return all.count < 4 ? 0.1 : min(max(all[all.count * 2 / 5] * 0.8, 0.04), 0.3) // measured on twenty songs whose words have times
    }

    /// `sung`: when each word is, if that is known. If only the line's beginning is, its words share the time by their length, at the pace of the whole song. None is shorter than a quarter of a second.
    static func pieces(_ line: String, from: Double, to: Double, pace: Double = 0.1, sung: [LyricLine.Word] = []) -> [Piece] {
        if !sung.isEmpty {
            let words = sung.map { LyricLine.Word(time: $0.time, text: $0.text.uppercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))) }.filter { !$0.text.isEmpty }
            return joined(words.enumerated().map { i, word in Piece(text: word.text, at: word.time, lasts: min(max((i + 1 < words.count ? words[i + 1].time : to) - word.time, 0), 1.5)) })
        }
        let words = line.uppercased().split(whereSeparator: \.isWhitespace).flatMap { word -> [String] in
            let word = word.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard word.count > 8, word.unicodeScalars.contains(where: { $0.value > 0x2E80 }) else { return [word] }
            let all = Array(word) // Chinese and Japanese have no spaces
            return stride(from: 0, to: all.count, by: 6).map { String(all[$0..<min($0 + 6, all.count)]) }
        }.filter { !$0.isEmpty }
        let weights = words.map(weight), much = weights.reduce(0, +), span = min(max(to - from, 0.4) * 0.95, much * pace)
        var at = from
        return joined(zip(words, weights).map { word, weight in
            defer { at += span * weight / much }
            return Piece(text: word, at: at, lasts: span * weight / much)
        })
    }
    /// Nobody can read a word that is there for a blink: it is shown with the next one, unless that gets too long.
    private static func joined(_ words: [Piece]) -> [Piece] {
        var out: [Piece] = []
        for word in words {
            if let last = out.last, last.lasts < 0.28, last.text.count + word.text.count < 20 { out[out.count - 1] = Piece(text: last.text + " " + word.text, at: last.at, lasts: last.lasts + word.lasts) } else { out.append(word) }
        }
        if out.count > 1, let last = out.last, last.lasts < 0.28, out[out.count - 2].text.count + last.text.count < 20 { // the last one has nothing left to wait for
            out.removeLast()
            out[out.count - 1].text += " " + last.text
            out[out.count - 1].lasts += last.lasts
        }
        return out
    }

    /// A gate has half of the word on each side of the seal, parted between two words if there is a place near the middle; a single letter stands on both.
    static func halves(_ text: String, _ way: Way) -> [String] {
        guard way == .gate else { return [text] }
        let all = Array(text), half = (all.count + 1) / 2, gap = all.indices.filter { all[$0] == " " }.min { abs($0 - half) < abs($1 - half) }
        guard all.count > 1 else { return [text, text] }
        return gap.map { [String(all[..<$0]), String(all[($0 + 1)...])] } ?? [String(all[..<half]), String(all[half...])]
    }

    /// The places of a line around the seal, in the order it is read: down the left side, down the right one, then along the bottom.
    static func places(_ wides: [Float]) -> [(spot: SIMD2<Float>, size: Float)] {
        let count = wides.count, side = count < 2 ? 0 : min(max(count / 3, 1), 3), low = Array(wides[(2 * side)...]), gap: Float = 0.45
        var out: [(SIMD2<Float>, Float)] = []
        for (from, x) in [(0, Float(-0.565)), (side, 0.565)] where side > 0 {
            let size = min(0.118, 0.36 / (wides[from..<from + side].max() ?? 1))
            for row in 0..<side { out.append((SIMD2(x, (Float(side - 1) / 2 - Float(row)) * 0.15), size)) }
        }
        let long = low.reduce(0, +) + gap * Float(max(low.count - 1, 0)), size = min(0.14, 1.36 / max(long, 0.1))
        var x = -long / 2
        for wide in low { out.append((SIMD2((x + wide / 2) * size, -0.44), size)); x += wide + gap }
        return out
    }

    private var words: [Word] = [], lyrics: [LyricLine] = [], pace = 0.1, line: (index: Int, pieces: [Piece])?
    /// How far the song has been sung, how many words flew, and what is gathered around the seal: a line up to one of its pieces.
    private var sung = -9.0, count = 0, gathered: (line: Int, to: Int)?
    /// How much of the screen belongs to the gathered line: the wallpaper's own words make room for it.
    private(set) var holds: Float = 0
    /// What is on the screen: tests look at it.
    var shown: [(text: String, way: Way, broken: Bool)] { words.map { ($0.text, $0.way, $0.broken != nil) } }

    func clear() { (words, line, sung, gathered, holds, letters) = ([], nil, -9, nil, 0, [:]) }

    private var ways: [Way] = []
    private func way(of index: Int) -> Way { ways.isEmpty ? .towards : ways[index % ways.count] }
    private var cut: [Int: [Piece]] = [:]
    private func pieces(of index: Int) -> [Piece] {
        if let known = cut[index] { return known }
        // The last line has no end: as if the next one came after five seconds.
        let all = Self.pieces(lyrics[index].text, from: lyrics[index].time, to: index + 1 < lyrics.count ? lyrics[index + 1].time : lyrics[index].time + 5, pace: pace, sung: lyrics[index].words)
        cut[index] = all
        return all
    }

    /// `ways`: those of the flight that are on; `flies`: words may fly now; `calm`: the space waits for a drop, and lines may gather; `left`: the seconds until it; `drop`: it is here; `kick`: a beat, which a word that is nearly due does not wait for.
    func step(_ pass: Float, at now: Double, _ all: [LyricLine], ways: [Way], flies: Bool, calm: Bool, left: Double, drop: Bool, kick: Bool) {
        self.ways = ways
        if all != lyrics { clear(); (lyrics, pace, cut) = (all, Self.pace(all), [:]) }
        for i in words.indices { words[i].age += pass; words[i].broken? += pass }
        words.removeAll { $0.broken.map { $0 > 1 } ?? ($0.age > $0.life + 0.3) }
        holds += ((words.contains { $0.way == .phrase && $0.age > 0 } ? 1 : 0) - holds) * (1 - exp(-pass / 0.1))
        if drop {
            words.removeAll { $0.way == .phrase && $0.age <= 0 }
            for i in words.indices where words[i].way == .phrase && words[i].broken == nil { words[i].broken = 0 }
        }
        func leave() { for i in words.indices where words[i].way == .phrase && words[i].broken == nil { words[i].life = min(words[i].life, max(words[i].age, 0)) } }
        guard let index = lyrics.lastIndex(where: { $0.time <= now }) else { return }
        if line?.index != index { line = (index, pieces(of: index)) }
        if calm {
            // A calm often begins after the last word, so a line stays good for a while.
            if !words.contains(where: { $0.broken != nil }), let last = lyrics[...index].indices.last(where: { !pieces(of: $0).isEmpty }), now - lyrics[last].time < 20 {
                let all = pieces(of: last), old = gathered?.line == last ? gathered!.to : 0
                guard old < all.count, gathered?.line != last || all[old].at <= now else { return }
                // Of a long line only what is sung by the drop, and six pieces at most, so that it is whole when it is smashed; if no drop comes, the rest gathers next.
                let to = max((all.lastIndex { $0.at < now + left } ?? 0) + 1, old + 1), pieces = Array(all[max(old, to - 6)..<to]), wides = pieces.map { Self.wide($0.text) }
                leave()
                gathered = (last, to)
                for (i, place) in Self.places(wides).enumerated() {
                    words.append(Word(text: pieces[i].text, way: .phrase, spot: place.spot, size: place.size, wide: wides[i], age: -Float(max(pieces[i].at - now, Double(i) * 0.09)), life: 99, turn: i))
                }
            }
        } else if gathered != nil { leave(); gathered = nil }
        if abs(now - sung) > 1 || now < sung - 0.3 { sung = now - 0.3 } // another place in the song
        guard flies, !ways.isEmpty, let line else { sung = max(sung, now); return }
        let until = now + (kick ? 0.08 : 0)
        for piece in line.pieces where piece.at > sung && piece.at <= until {
            let way = way(of: index), texts = Self.halves(piece.text, way), wides = texts.map(Self.wide), wide = wides.max()!
            let size = switch way { case .gate: min(0.2, 0.19 / wide); default: min(0.135, 0.42 / wide) }
            if way == .gate { for j in words.indices where words[j].way == .gate { words[j].life = min(words[j].life, words[j].age) } } // they share one place
            for (i, text) in texts.enumerated() { // the left half of a gate has an odd turn, like everything on the left
                words.append(Word(text: text, way: way, size: size, wide: wides[i], life: Float(min(max(piece.lasts, 0.62), 1.8)), turn: way == .gate ? count * 2 + 1 - i : count))
            }
            count += 1
            sung = piece.at
        }
        sung = max(sung, now)
    }

    // MARK: Drawing

    /// Points of a capital in a picture, and the dark and light around it, in capitals.
    private static let high: CGFloat = 130, rim: CGFloat = 0.45
    private static let font = CTFontCreateWithName("HelveticaNeue-CondensedBlack" as CFString, high * 100 / CTFontGetCapHeight(CTFontCreateWithName("HelveticaNeue-CondensedBlack" as CFString, 100, nil)), nil)
    private static func set(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTKernAttributeName as String): high * 0.03, .init(kCTForegroundColorFromContextAttributeName as String): true]))
    }
    static func wide(_ text: String) -> Float { Float(max(CTLineGetTypographicBounds(set(text), nil, nil, nil) / high, 0.2)) }

    /// The letters themselves in red, the glow around them in green, their outline in blue.
    private static func picture(_ gpu: MTLDevice, _ text: String) -> MTLTexture? {
        let line = set(text), edge = high * rim, width = min(Int(CTLineGetTypographicBounds(line, nil, nil, nil) + 2 * edge), 8000), height = Int(high + 2 * edge), space = CGColorSpaceCreateDeviceRGB()
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = c.data,
              let texture = Glass.texture(gpu, .rgba8Unorm, width, height, [.shaderRead], .shared) else { return nil }
        c.setLineJoin(.round)
        for (mode, wide, color) in [(CGTextDrawingMode.fill, CGFloat(0), [1, 1, 0, 1]), (.stroke, 5, [0, 0, 1, 1])] as [(CGTextDrawingMode, CGFloat, [CGFloat])] {
            c.setBlendMode(mode == .fill ? .normal : .plusLighter)
            c.setShadow(offset: .zero, blur: mode == .fill ? edge * 0.9 : 0, color: mode == .fill ? CGColor(colorSpace: space, components: [0, 1, 0, 1]) : nil)
            guard let paint = CGColor(colorSpace: space, components: color) else { return nil }
            c.setFillColor(paint)
            c.setStrokeColor(paint)
            c.textPosition = CGPoint(x: edge, y: edge)
            c.setTextDrawingMode(mode)
            c.setLineWidth(wide)
            CTLineDraw(line, c)
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        return texture
    }
    /// The pictures of this line and the next one; nil while one is being drawn, beside the main thread.
    private var letters: [String: MTLTexture?] = [:]
    private func prepare(_ gpu: MTLDevice) {
        guard let line else { return }
        let near = [line.index, line.index + 1].filter { $0 < lyrics.count }.flatMap { i in pieces(of: i).flatMap { Self.halves($0.text, way(of: i)) } }, needed = Set(words.map(\.text) + near)
        letters = letters.filter { needed.contains($0.key) }
        for text in needed where letters[text] == nil {
            letters[text] = .some(nil)
            DispatchQueue.global(qos: .userInitiated).async {
                let picture = Self.picture(gpu, text)
                DispatchQueue.main.async { [weak self] in if let self, self.letters[text] != nil { self.letters[text] = picture } }
            }
        }
    }
    private var ready = (-1, 0)

    /// `half`: half of the screen's width; `light`: how much of the flight there is, for the words in it, and of the lens, for the line; `tense`: how near the drop feels.
    func draw(_ encoder: MTLRenderCommandEncoder, _ show: MTLRenderPipelineState, half: Float, light: SIMD2<Float>, tense: Float, beat: Float, surge: Float, time: Float, tints: [SIMD4<Float>]) {
        if ready != (line?.index ?? -1, words.count) || letters.isEmpty { ready = (line?.index ?? -1, words.count); prepare(encoder.device) }
        encoder.setRenderPipelineState(show)
        for word in words where word.age > 0 {
            guard let picture = letters[word.text] ?? nil else { continue }
            let cells = word.way == .phrase ? SIMD2<Float>(Float(min(max(word.text.count * 2, 4), 40)), 4) : SIMD2(16, 6)
            let tint = tints[(word.way == .gate ? word.turn / 2 : word.turn) * 2 % tints.count] // both halves have one color
            var say = [SIMD4(word.spot.x, word.spot.y, word.size, word.wide), SIMD4(word.age, word.life, Float(Way.allCases.firstIndex(of: word.way)!), Float(word.turn)), SIMD4(cells.x, cells.y, word.broken ?? -1, tense), SIMD4(half, beat, surge, time),
                       SIMD4(lowHalf: tint.lowHalf, highHalf: SIMD2(tint.z, word.way == .phrase ? light.y : light.x))]
            encoder.setVertexBytes(&say, length: 16 * say.count, index: 0)
            encoder.setFragmentBytes(&say, length: 16 * say.count, index: 0)
            encoder.setFragmentTexture(picture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Int(cells.x * cells.y) * 6, instanceCount: word.way == .towards ? 7 : word.way == .bolt ? 4 : 1)
        }
    }

    /// Goes behind the shader of the `Lens`. Places are heights of the screen from the seal's middle, y goes up.
    static let shader = """
    struct Saying { float4 position [[position]]; float2 place; float2 at [[center_no_perspective]]; float show, whole, face; };
    vertex Saying saying(uint id [[vertex_id]], uint ghost [[instance_id]], constant float4 *say [[buffer(0)]]) {
        float2 spot = say[0].xy, cells = say[2].xy;
        float size = say[0].z, wide = say[0].w, life = say[1].y, broken = say[2].z, tense = say[2].w, half_ = say[3].x, beat = say[3].y, surge = say[3].z, time = say[3].w, age = say[1].x;
        int way = int(say[1].z), turned = int(say[1].w);
        uint k = id % 6, cell = id / 6, three = id / 3;
        float2 corner = float2(k == 1 || k == 3 || k == 4, k == 2 || k == 4 || k == 5), at = float2(cell % uint(cells.x), cell / uint(cells.x));
        float2 place = (at + corner) / cells, middle = (at + (three % 2 ? 2.0 : 1.0) / 3) / cells, whole = float2(wide, 1) + 2 * \(Float(rim)), q = (place - 0.5) * whole, p;
        float z = 1, show = 1, one = 1, face = 0.95;
        if (way == 0) { // out of the middle into another corner each time, with a trail behind it
            float2 side = float2(turned % 2 ? -1 : 1, turned % 4 < 2 ? -1 : 1);
            float late = age - ghost * 0.02, gone = max(late - life, 0.0), far = 0.55 + 0.45 * (1 - exp(-max(late, 0.0) / 0.06)) + 0.05 * late + gone * gone * 22;
            bool upper = side.y > 0; // lower and smaller there: the counter is above
            float2 x = q * size * (upper ? 0.9 : 1.0) * pow(min(far, 1.7), 1.5) * (1 + 0.05 * beat + 0.12 * surge);
            float lean = 1 + 0.55 * x.x * side.x + 0.3 * x.y * side.y;
            p = side * (upper ? float2(0.53, 0.24) : float2(0.5, 0.40)) * far + x * lean + float2(0, x.x * side.x * side.y * 0.10);
            show = smoothstep(0.0, 0.05, late) * (1 - smoothstep(life + 0.02, life + 0.24, late));
            if (ghost > 0) { show *= late > life || age < 0.16 ? 0.25 * (1 - ghost / 7.0) : 0; one = 0; face = 0.2; }
        } else if (way == 1) { // the right wall, the floor, the left wall, the floor
            float gone = max(age - life, 0.0), deep = 0.625 + 0.4 * (1 - smoothstep(-0.1, 0.16, age)) - 0.03 * age - 5 * gone * gone - 0.03 * surge;
            show = smoothstep(0.0, 0.07, age) * (1 - smoothstep(life + 0.06, life + 0.28, age));
            face = 0.75;
            if (turned % 2) { z = deep + q.y * 0.15; p = float2(q.x * min(0.78 / wide, 0.26), -0.305); }
            else { float side = turned % 4 ? -1 : 1; z = deep + 0.012 - side * q.x / wide * 0.235; p = float2(side * 0.40, q.y * min(0.62 / wide, 0.21)); }
        } else if (way == 2) { // two halves beside the seal: a gate that swings open
            float side = turned % 2 ? -1 : 1, late = age, gone = max(late - life, 0.0), far = 1 - 0.55 * exp(-late / 0.06) + 0.03 * late + gone * gone * 16;
            float swing = 0.12 + 2.2 * exp(-late / 0.09) + gone * 7;
            float2 x = q * size * (1 + 0.07 * beat + 0.15 * surge);
            float out = x.x * side + 0.5 * wide * size; // from the hinge at the rim outwards
            swing = min(swing, 1.35);
            z = max(1 - out * sin(swing) * 1.7, 0.25);
            p = float2(side * (0.50 + out * cos(swing) * 1.02), x.y) * far;
            show = smoothstep(0.0, 0.05, late) * (1 - smoothstep(life + 0.03, life + 0.24, late));
        } else if (way == 3) { // lightning from the screen's edge burns it in
            float2 side = float2(turned % 2 ? -1 : 1, turned % 4 < 2 ? -1 : 1), mid = side * (side.y > 0 ? float2(0.54, 0.24) : float2(0.54, 0.40));
            size *= 0.86;
            show = 1 - smoothstep(life, life + 0.22, age);
            if (ghost == 0) { p = mid + q * size * (1 + 0.04 * beat); face = 0.6 + 0.4 * max(exp(-max(age - 0.1, 0.0) / 0.25), 0.8 * beat); }
            else {
                float node = at.x + corner.x, t = node / cells.x, n = ghost - 1.0, begin = n * 0.075, tick = floor(time * 24), seed = n * 31 + turned * 7;
                bool again = beat > 0.35 && n < 2 && age > 0.4;
                float2 from = n == 1 ? float2(side.x * half_ * (0.55 + 0.4 * hash(seed + 5)), side.y > 0 ? 0.45 : -0.55) : float2(side.x * half_, side.y * (n < 1 ? -0.12 : 0.02) * (0.6 + hash(seed + 3 + (again ? tick : 0)))), to = mid + float2(-side.x * (n - 1) * 0.33 * wide * size, (hash(seed) - 0.5) * size * 0.8);
                float2 way_ = to - from, across = normalize(float2(-way_.y, way_.x));
                float bend = (hash(node + seed + tick * 13) - 0.5) * 0.11 * sin(M_PI_F * t);
                p = from + way_ * t + across * (bend + (place.y - 0.5) * 0.075);
                show *= again ? 0.9 : smoothstep(begin, begin + 0.02, age) * (1 - smoothstep(begin + 0.2, begin + 0.34, age));
                one = -1;
            }
        } else { // comes together from its shards, trembles more and more, and is smashed
            float luck = hash(three + turned * 97), other = hash(three * 3 + turned * 31 + 7), pull = 1 - 0.13 * tense * tense, tick = floor(time * 30);
            float2 shiver = (float2(hash(tick + turned * 13), hash(tick + turned * 29 + 5)) - 0.5) * 0.007 * tense;
            float2 from = (spot + (middle - 0.5) * whole * size) * pull, d = (q - (middle - 0.5) * whole) * size * pull, out = normalize(from + 1e-4);
            float e = exp(-age / 0.13), fly = 0.4 * e * (0.3 + luck), spun = (other - 0.5) * 3 * e, grown = 1 + 0.5 * e, longer = 1 + 2 * e;
            show = (1 - exp(-age / 0.09)) * (1 - smoothstep(life, life + 0.25, age));
            one = smoothstep(0.25, 0.0, e);
            if (broken >= 0) {
                fly = broken * (0.35 + 0.7 * luck) + broken * broken * (1.6 + 2.6 * luck); spun = (other - 0.5) * 9 * broken; grown = 1 + fly * 0.5; longer = 1 + broken * 10;
                show = 1 - smoothstep(0.35, 0.95, broken); one = 0; face = mix(0.95, 0.35 + 0.5 * luck, smoothstep(0.0, 0.15, broken));
            }
            d = turn(spun) * d * grown;
            p = from + shiver + out * (fly + dot(d, out) * (longer - 1)) + d;
        }
        float fit = min(half_ / 0.772, 1.0); // a narrow screen shrinks it all
        z = max(z, 0.02);
        return { float4(p.x * fit / half_, p.y * fit * 2 + 0.1 * z, 0, z), float2(place.x, 1 - place.y), p / z, show * say[4].w, one, face };
    }
    fragment float4 sings(Saying in [[stage_in]], constant float4 *say [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_zero);
        int kind = int(say[1].z);
        if (in.whole < 0) { float d = abs(in.place.y - 0.5) * 2, core = exp(-d * d * 90), glow = exp(-d * d * 7) * (1 - d); return float4(mix(say[4].rgb, float3(1), core) * (core + 0.55 * glow), core) * in.show * smoothstep(0.40, 0.45, length(in.at)); }
        float3 seen = picture.sample(s, in.place).rgb, tint = say[4].rgb;
        float show = in.show * (kind != 4 ? smoothstep(0.40, 0.45, length(in.at)) : 1.0); // the seal and its ring stay free
        if (kind == 3) { float side = int(say[1].w) % 2 ? -1 : 1, x = side > 0 ? 1 - in.place.x : in.place.x, front = say[1].x / 0.24; show *= smoothstep(x - 0.02, x + 0.06, front); }
        float hot = kind == 3 ? 1.0 : 0.0;
        float face = seen.r * in.face, halo = seen.g * in.whole, rim = seen.b * (1 - 0.5 * seen.r);
        return float4(mix(tint, float3(1), 0.82) * face + tint * (rim * mix(0.8 * in.face, 1.6, hot) + halo * 0.22) * (1 - face), max(face, halo * 0.72)) * show;
    }
    """
}
