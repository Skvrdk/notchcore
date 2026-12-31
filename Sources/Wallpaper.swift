import MetalKit
import SwiftUI

/// The desktop as the screen of an old oscilloscope: the sound across it, and the words of the song in pixels below.
struct Wallpaper: View {
    let island: Island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = island.revision
        Tube(island: island, track: island.track, lyrics: island.lyrics, kind: UserDefaults.standard.string(forKey: "wallpaperLook") ?? "wave", color: UserDefaults.standard.string(forKey: "scopeColor") ?? "green", cover: island.artwork, live: island.sounding && !reduceMotion).ignoresSafeArea()
    }
}

struct Tube: NSViewRepresentable {
    let island: Island
    let track: Track?
    let lyrics: [LyricLine]
    /// "wave" on a grid, the same line as a "tree", or "figure" of the `Beam`.
    var kind: String
    /// "green", "white", "music" or "cover"; the last two take the shade from the sound.
    let color: String
    let cover: NSImage?
    var live: Bool

    /// The line that is sung at a moment and the one after it. Before the first line, and for songs without words, the song's name.
    static func words(_ track: Track?, _ lyrics: [LyricLine], at now: Date) -> [String] {
        guard let track else { return ["", ""] }
        let position = track.position(at: now) + 0.15 // the eye is faster than the beam
        guard let next = lyrics.firstIndex(where: { $0.time > position }) ?? (lyrics.isEmpty ? nil : lyrics.count), next > 0 else {
            return [[track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " - "), lyrics.first?.text ?? ""]
        }
        return [lyrics[next - 1].text.isEmpty ? "..." : lyrics[next - 1].text, next < lyrics.count ? lyrics[next].text : ""]
    }

    final class Screen: NSView {
        /// Points in one dot of the beam, and how many frames ago the fading traces behind it were drawn.
        private static let dot: CGFloat = 2, ages = [11, 7, 4, 2]
        /// The fading traces from the oldest on, then the beam and its core; each has 256 shades, from bass to treble.
        private static func paints(_ colors: [SIMD3<Float>], _ white: Float) -> [[UInt32]] {
            [0.13, 0.22, 0.37, 0.57, 1].map { part in colors.map { SoundMeters.pack($0 * part) } } + [colors.map { SoundMeters.pack($0 + (255 - $0) * white) }]
                + [Float(2.1), -2.1].map { turn in colors.map { SoundMeters.pack(FrameLayers.turned($0, turn)) } } // the doubles
        }
        private static func plain(_ look: Tube) -> SIMD3<Float> { look.color == "white" ? [255, 232, 170] : [52, 226, 104] }
        private static func part(of tones: [SIMD3<Float>]) -> [SIMD3<Float>] { (0..<256).map { tones[Dye.first + $0 * Dye.wide / 255] } }
        private static func colors(_ look: Tube, _ heat: Heat?) -> [SIMD3<Float>] {
            if look.color == "music" { return FrameLayers.burn(SoundMeters.ramp([[255, 25, 80], [255, 85, 15], [255, 205, 25], [50, 240, 90], [25, 205, 255], [125, 100, 255]]), heat) }
            return look.color == "cover" ? part(of: FrameLayers.burn(FrameLayers.tones(of: look.cover), heat)) : .init(repeating: plain(look), count: 256)
        }
        private var colors: [SIMD3<Float>], aim: [SIMD3<Float>], paints: [[UInt32]] = [], heat: Heat?

        private let grid = CAShapeLayer(), axes = CAShapeLayer(), screen = CAMetalLayer()
        /// The line that is sung and the next one.
        private let lines = [CALayer(), CALayer()]
        private var shown = ["", ""], stale = true
        private struct Trace { var line: [SIMD2<Float>] = [], shades: [UInt8] = [], way: [SIMD3<Float>] = [] }
        private var traces = [Trace](repeating: Trace(), count: 48), frames = 0
        /// The lowest and the highest tone of the last seconds: every song uses all the colors.
        private var span = Dye.Span()
        private var buffers: [MTLBuffer?] = []
        /// Where the line runs without sound, in dots from the left and in parts of the lane from its middle, and how much of the sound each place takes.
        private var way: [SIMD3<Float>] = []
        private var push: Float = 0, hop: Float = 0
        /// How much of the tree is there: with a new track the beam takes it back and draws it again from below.
        private var drawn: Float = 0, planted = -1
        /// On a calm track the line becomes a slow solid, another one with each such track: how much of it is there, for how long the track has been calm, how far it has turned.
        private var ease: Float = 0, soft: Float = 0, turned: Float = 0, sung = -1, slow = (name: "", song: -1)
        /// The figure of the last drop and how long ago it began.
        private var stroke = (name: "", time: Float(0)), since: Float = 9, seen = -1
        /// Seconds without a figure, and whether a strong kick came in this frame.
        private var idle: Float = 0, struck = false
        private var string = Pluck()
        /// The seconds since the picture began to fold up for the next track, and which track's picture this is.
        private var folding: Float?, folded = -1, waited: Float = 0, cover: NSImage?
        /// When the next track was heard of before its name, and the signs of that seen so far.
        private var early: Double?, called = 0
        /// How much of what breaks through is left while the tracks change.
        private var veil: Float = 1
        private let spark = CALayer()
        private var rests: Bool { ease == 0 && since > Self.sketch && string.still && folding == nil }
        private let formula = Formula()
        private var plain = false, quick: Float = 1, mate = 90, crest: Float = 0
        /// The formulas of the sound behind the line, while the track is not too hard.
        private func explain(_ pass: Float) {
            let meters = look.island.meters, (hard, tempo) = meters.lock.withLock { (meters.hardness, meters.pulse > 0 ? meters.pulse : meters.tempo) }, to = Float(number("wallFormulaTo"))
            plain = hard < (plain ? to : to - 0.05) // near the limit it must not come and go
            let on = look.kind == "wave" && look.live && plain && folding == nil && lens?.jump.on != true && seal?.on != true && setting("wallFormula")
            let menus = window?.screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0, single = look.color == "green" || look.color == "white", lead = look.island.dye.lead
            quick += (Formula.pace(tempo) - quick) * (1 - exp(-pass / 1.5))
            if colors.count > 240 { mate = Formula.mate(colors, of: colors[Int(lead * 255)], last: mate) }
            formula.step(pass * quick, on: on, meters, wide: bounds.width, middle: bounds.height * 0.55, top: bounds.height - menus, hop: hop, cell: (bounds.width / 14).rounded(), crest: crest * Float(Self.lane * bounds.height / 2), drawn: setting("wallPlot"),
                         color: single ? Self.plain(look) : colors[Int(lead * 255)], other: single ? Self.plain(look) * 0.6 : Formula.beside(colors[mate], colors[Int(lead * 255)]))
        }
        private lazy var beam = Beam(MetersView.gpu)
        private var figure: Bool { look.kind == "figure" && beam != nil }
        /// The sample the beam has come to, how long there have been no new ones, and where it stopped.
        private var played = 0.0, silent: Float = 1, spot = SIMD2<Float>.zero
        private var link: CADisplayLink?
        private var last = 0.0, force: Float = 0, watching = false
        /// Frames until the last picture of the other kind, which would be squeezed into the new size, has left the screen.
        private var fresh = 0
        var look: Tube {
            didSet {
                if look.kind != oldValue.kind { needsLayout = true; tint(); fresh = 4; show(false) }
                if look.color != oldValue.color || look.cover !== oldValue.cover { (aim, paints) = (Self.colors(look, heat), []); tint() }
                wake()
                if !guest { invite() }
            }
        }

        /// The other wallpaper lies between this one's ground and its grid, without a grid and words of its own. It is made when it is needed for the first time.
        private let guest: Bool
        private var other: Screen?
        /// When the other one was last asked for: after two minutes without it its memory is given back.
        private var asked = 0.0
        private var under: String? { didSet { if under != oldValue { invite() } } }
        private var glow: Float = 0
        private func invite() {
            guard var new = Optional(look), let kind = under, kind != look.kind else { if other?.look.live == true { other?.look.live = false }; return }
            new.kind = kind
            if let other { other.look = new } else {
                let other = Screen(new, guest: true)
                (other.frame, other.autoresizingMask) = (bounds, [.width, .height])
                other.layer?.opacity = 0
                addSubview(other)
                for line in lines { line.shadowOpacity = 1 } // its light would drown the words
                self.other = other
            }
            // Under the oscilloscope's line; the other two fill the whole screen, so on them it adds its light.
            other?.layer?.zPosition = look.kind != "figure" ? -1 : 0.5
            other?.layer?.compositingFilter = look.kind != "figure" ? nil : "screenBlendMode"
        }

        init(_ look: Tube, guest: Bool = false) {
            self.look = look
            self.guest = guest
            aim = Self.colors(look, nil)
            colors = aim
            super.init(frame: .zero)
            wantsLayer = true
            for (lines, width) in [(grid, 1.0), (axes, 2)] {
                (lines.lineWidth, lines.fillColor) = (width, nil)
                layer?.addSublayer(lines)
            }
            tint()
            for screen in [screen, noise, gauge] {
                screen.device = MetersView.gpu
                screen.pixelFormat = .bgra8Unorm
                screen.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
                screen.isOpaque = false
            }
            (noise.contentsScale, noise.magnificationFilter, noise.zPosition, noise.isHidden) = (1, .nearest, 0.8, true)
            (gauge.zPosition, gauge.isHidden) = (1, true)
            if !guest { layer?.addSublayer(formula.layer) }
            layer?.addSublayer(screen)
            if !guest { layer?.addSublayer(noise); layer?.addSublayer(gauge); layer?.addSublayer(spark) }
            (spark.zPosition, spark.isHidden) = (0.9, true)
            for line in lines { line.magnificationFilter = .nearest; line.zPosition = 1; layer?.addSublayer(line) }
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate()
            link = nil
            NotificationCenter.default.removeObserver(self)
            guard let window else { return watch(false) }
            NotificationCenter.default.addObserver(self, selector: #selector(wake), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = .init(minimum: 60, maximum: 60, preferred: 60)
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            self.link = link
            wake()
        }

        private func show(_ on: Bool) { // at once, without fading
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            screen.isHidden = !on
            CATransaction.commit()
        }

        private func watch(_ on: Bool) {
            guard on != watching else { return }
            watching = on
            look.island.meters.watch(on)
        }

        /// Draws only while some of the desktop can be seen, and until the beam comes to rest.
        @objc private func wake() {
            guard let link, link.isPaused, window?.occlusionState.contains(.visible) == true else { return }
            watch(true)
            link.isPaused = false
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let (w, h) = (bounds.width, bounds.height), scale = window?.backingScaleFactor ?? 2
            guard w > 0, h > 0 else { return }
            fold(1, 1)
            let middle = CGPoint(x: (w / 2).rounded(), y: (h * 0.55).rounded())
            let same = self.grid.frame == bounds && self.grid.contentsScale == scale // then only the kind is new, and the words stay
            for layer in [self.grid, self.axes] { (layer.frame, layer.contentsScale) = (bounds, scale) }
            mesh { $0 }

            let high = (h * Self.lane / Self.dot).rounded() * Self.dot
            let full = figure
            for layer in [self.grid, self.axes] { layer.isHidden = full || guest }
            for line in lines { (line.shadowOpacity, line.shadowRadius, line.shadowOffset) = (full || other != nil ? 1 : 0, 5, .zero) } // the picture runs behind the words
            screen.frame = full ? bounds : CGRect(x: 0, y: middle.y - high / 2, width: w, height: high)
            screen.contentsScale = full ? Glass.sharp : scale
            screen.drawableSize = CGSize(width: screen.frame.width * screen.contentsScale, height: screen.frame.height * screen.contentsScale)
            (noise.frame, noise.drawableSize) = (bounds, bounds.size)
            let menus = window?.screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0
            (gauge.frame, gauge.contentsScale) = (CGRect(x: w - 460, y: h - menus - 240, width: 460, height: 240), scale)
            gauge.drawableSize = CGSize(width: 460 * scale, height: 240 * scale)
            read = -1
            if let seal { // over the picture, under the words
                let side = (h * 0.29 * Seal.side).rounded()
                (seal.layer.frame, seal.layer.contentsScale, seal.layer.zPosition) = (CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side), scale, 0.6)
                seal.layer.drawableSize = CGSize(width: side * scale, height: side * scale)
            }
            if let lens { (lens.layer.frame, lens.layer.drawableSize) = (bounds, CGSize(width: w * Lens.sharp, height: h * Lens.sharp)) }
            picture = nil
            traces = traces.map { _ in Trace() }
            plan()
            // One more than the drawables there can be on their way to the screen.
            buffers = (0..<4).map { _ in MetersView.gpu?.makeBuffer(length: MemoryLayout<MetersView.Block>.stride * max(way.count, Sketch.places) * (Self.ages.count + 4) + MemoryLayout<MetersView.Block>.stride, options: .storageModeShared) }
            if !same {
                shown = ["", ""]
                for line in lines { line.contents = nil }
            }
            wake()
        }

        private func plan() {
            guard look.kind == "tree" else { way = (0..<Int(bounds.width / Self.dot)).map { SIMD3(Float($0), 0, 1) }; return }
            let dot = Float(Self.dot), size = SIMD2(Float(bounds.width), Float(bounds.height)), reach = Float(screen.frame.height) / 2 - 4 * dot, ground = size.y * -0.27
            way = Tree.line(size, step: dot, hop: hop).map { SIMD3((($0.x + size.x / 2) / dot).rounded(), ($0.y + ground) / reach, $0.z) }
        }

        /// Draws the grid with every point moved by `bend`; between the crossings only when it is bent.
        private func mesh(_ bend: ((SIMD2<Float>) -> SIMD2<Float>)) {
            let (w, h) = (bounds.width, bounds.height), middle = CGPoint(x: (w / 2).rounded(), y: (h * 0.55).rounded()), cell = (w / 14).rounded(), grid = CGMutablePath(), axes = CGMutablePath()
            func line(_ path: CGMutablePath, _ a: CGPoint, _ b: CGPoint) {
                let count = max(Int(hypot(b.x - a.x, b.y - a.y) / 26), 1)
                for i in 0...count {
                    let t = CGFloat(i) / CGFloat(count), p = bend(SIMD2(Float(a.x + (b.x - a.x) * t), Float(a.y + (b.y - a.y) * t))), at = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
                    if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
                }
            }
            for k in -8...8 {
                let x = middle.x + CGFloat(k) * cell, y = middle.y + CGFloat(k) * cell
                line(grid, CGPoint(x: x, y: 0), CGPoint(x: x, y: h))
                line(grid, CGPoint(x: 0, y: y), CGPoint(x: w, y: y))
            }
            line(axes, CGPoint(x: middle.x, y: 0), CGPoint(x: middle.x, y: h))
            line(axes, CGPoint(x: 0, y: middle.y), CGPoint(x: w, y: middle.y))
            for k in -40...40 { // five small steps to a cell
                let x = middle.x + CGFloat(k) * cell / 5, y = middle.y + CGFloat(k) * cell / 5
                line(axes, CGPoint(x: x, y: middle.y - 5), CGPoint(x: x, y: middle.y + 5))
                line(axes, CGPoint(x: middle.x - 5, y: y), CGPoint(x: middle.x + 5, y: y))
            }
            (self.grid.path, self.axes.path) = (grid, axes)
        }

        @objc private func tick(_ link: CADisplayLink) {
            let pass = min(link.targetTimestamp - last, 0.1)
            last = link.targetTimestamp
            force += ((look.live ? 1 : 0) - force) * Float(min(pass * 6, 1))
            if !guest { write(Tube.words(look.track, look.lyrics, at: .now)) }
            if look.color == "music" || look.color == "cover", look.island.heat != heat { heat = look.island.heat; aim = Self.colors(look, heat); tint() }
            blend(Float(pass))
            // In full flight only a tenth of its light comes through: every other frame is enough, for both pictures the same one.
            owed += pass
            even = Int((link.targetTimestamp * 60).rounded()) % 2 == 0
            if !dim || even {
                let pass = Float(min(owed, 0.1))
                owed = 0
                if figure { trace(pass) } else { draw(pass) }
            }
            if guest {
                glow += ((look.live && look.island.crack > 0 ? 0.12 + 0.88 * look.island.crack : 0) - glow) * Float(min(pass * 4, 1))
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.opacity = glow < 0.01 ? 0 : glow * veil
                CATransaction.commit()
                if !look.live, glow < 0.01 { watch(false); link.isPaused = true }
            } else {
                if !figure { warp(Float(pass)) }
                interfere()
                measure(Float(pass))
                stamp(Float(pass))
                turn(Float(pass))
                explain(Float(pass))
                // It is there as long as the track is hard enough.
                under = look.live && look.island.crack > 0 && setting("acidBreak") ? Breach.wall(under: look.kind, parts: UserDefaults.standard.string(forKey: "acidParts") ?? "", track: look.island.tracks) : nil
                if under != nil { asked = last } else if other != nil, last - asked > 120 {
                    other?.removeFromSuperview()
                    other = nil
                }
            }
            if fresh > 0 { fresh -= 1; if fresh == 0 { show(true) } }
            if window?.occlusionState.contains(.visible) != true || !look.live && force < 0.002 && colors == aim && look.track?.isPlaying != true && lens?.jump.on != true && seal?.on != true && (look.kind != "tree" || drawn == 1 && planted == look.island.tracks) && rests {
                seal?.end()
                lens?.end()
                dim = false
                other?.dim = false
                for line in lines { line.opacity = 1 }
                (reach, begun) = (Reach(), 0)
                watch(false)
                link.isPaused = true
            }
        }

        /// The part of the screen's height that the line has, and how much of it the sound takes until it is blown up.
        private static let lane: CGFloat = 0.84, calm: Float = 0.667
        private var blow: Float = 0
        private let noise = CAMetalLayer()
        private static let flakes = 3000
        private var snow: [MTLBuffer?] = [], falls = 0, luck: Float = -1
        /// A kick fills bands all over the screen with interference, which changes twenty times a second and is gone at once.
        private func interfere() {
            let jolt = look.island.jolt, much = look.live && folding == nil && jolt.x > 0 && setting("acidNoise") ? look.island.crack * min(jolt.x * 1.7, 1) : 0
            guard much > 0.06 else {
                if !noise.isHidden { CATransaction.begin(); CATransaction.setDisableActions(true); noise.isHidden = true; CATransaction.commit() }
                return
            }
            guard jolt.y != luck, let pipeline = MetersView.pipeline else { return }
            if snow.isEmpty { snow = (0..<4).map { _ in MetersView.gpu?.makeBuffer(length: MemoryLayout<MetersView.Block>.stride * Self.flakes, options: .storageModeShared) } }
            guard let buffer = snow[falls % 4], let drawable = noise.nextDrawable(), let commands = MetersView.queue?.makeCommandBuffer() else { return }
            (luck, falls) = (jolt.y, falls + 1)
            var chance = SplitMix(state: UInt64(jolt.y) &* 104729 &+ 3), next = 0
            let blocks = buffer.contents().bindMemory(to: MetersView.Block.self, capacity: Self.flakes), w = Float(noise.drawableSize.width), h = Float(noise.drawableSize.height)
            func add(_ x: Float, _ y: Float, _ width: Float, _ height: Float) {
                guard next < Self.flakes else { return }
                let tone = colors[Int.random(in: 0...255, using: &chance)] * Float.random(in: 0.25...1, using: &chance)
                blocks[next] = .init(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height, color: SoundMeters.pack(tone))
                next += 1
            }
            for _ in 0..<2 + Int(8 * much) {
                let top = Float.random(in: 0...h, using: &chance), rows = Int(Float.random(in: 1...15, using: &chance) * (0.4 + 0.6 * much)) + 1, gap = Float.random(in: 40...170, using: &chance)
                for row in 0..<rows {
                    var x = Float.random(in: 0...gap, using: &chance)
                    while x < w {
                        let long = Float.random(in: 3...(Float.random(in: 0...1, using: &chance) < 0.08 ? 280 : 34), using: &chance)
                        add(x, top + Float(row) * 3, long, 2)
                        x += long + Float.random(in: 3...gap, using: &chance)
                    }
                }
            }
            for _ in 0..<Int(4 * much) { add(0, Float.random(in: 0...h, using: &chance), w, 1) }
            let pass = MTLRenderPassDescriptor()
            (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (drawable.texture, .clear, .store)
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            fill(encoder, pipeline, buffer, next, noise.drawableSize)
            commands.present(drawable)
            commands.commit()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            noise.isHidden = false
            CATransaction.commit()
        }

        /// Made when the track first comes near the top, and kept.
        private var seal: Seal?, reach = Reach()
        /// How hard the track has been in the last minutes, and whether it runs up to a drop.
        private var hardest: Float = 0, awaits = false, song = -1
        /// How long there has been no music: a gap of a third of a second is none.
        private var hush: Float = 0
        /// Seconds since the track began: what the last one left behind goes at once, and for three seconds the hardness may still be the old one's.
        private var begun: Float = 0
        private var plays: Bool { hush < 0.35 && begun > 1.2 }
        private func stamp(_ pass: Float) {
            let meters = look.island.meters
            if song != look.island.tracks { (song, begun) = (look.island.tracks, 0); meters.turn() }
            begun += pass
            look.island.follow()
            let (hard, tempo, course) = meters.lock.withLock { (meters.hardness, meters.pulse > 0 ? meters.pulse : meters.tempo, meters.course) }
            hush = look.live ? 0 : hush + pass
            if look.live { hardest = max(hard, hardest * exp(-pass / 180)) }
            // A run-up draws the seal ahead of time, so that the flight can begin right with the drop; but not in soft songs.
            awaits = look.live && setting("acid") && setting("acidSeal") && setting("acidWarp") && setting("acidBrake") && (hardest > 0.6 || (course.ahead ?? 99) < 8) && course.settled && course.expects
            let near = look.live && begun > 3 && look.island.crack > 0 && setting("acidSeal") || awaits
            if near, seal == nil, let new = Seal(MetersView.gpu) { seal = new; layer?.addSublayer(new.layer); needsLayout = true }
            guard let seal else { return }
            if near, reach.new(hard, track: look.island.tracks) || awaits && !seal.on { seal.start() }
            let top = near && hard >= Reach.rest
            // It must not fall apart right before a drop.
            let soon = setting("acidWarp") && setting("acidBrake") && course.settled && (course.runup > 0.3 || (course.ahead ?? 99) < 12)
            // The jump holds the seal until the space has spread out again.
            if seal.on { seal.draw(colors, live: plays, top: plays && (top || awaits || soon || lens?.jump.on == true), tempo: tempo, spin: lens?.spin ?? 1, jolt: look.island.jolt, pass: pass) }
            leap(Float(pass), top, hard > 0.7, tempo)
        }

        /// It is seen only through the flight; the time since it was drawn; and whether this is a frame in which it is.
        private var dim = false, owed = 0.0, even = true
        private var lens: Lens?
        /// The last picture; only while there is a seal the drawables can be read, otherwise they are faster.
        private var picture: MTLTexture?
        private func keep(_ drawable: CAMetalDrawable) { picture = screen.framebufferOnly ? nil : drawable.texture }
        /// The lens covers everything under the seal and shows it bent, the words too; in flight there are none.
        private func leap(_ pass: Float, _ top: Bool, _ stays: Bool, _ tempo: Float) {
            guard let seal else { return }
            if seal.on, lens == nil, setting("acidWarp"), let new = Lens(MetersView.gpu) {
                lens = new
                (new.layer.frame, new.layer.contentsScale, new.layer.zPosition) = (bounds, Lens.sharp, 0.55)
                new.layer.drawableSize = CGSize(width: bounds.width * Lens.sharp, height: bounds.height * Lens.sharp)
                layer?.addSublayer(new.layer)
            }
            guard let lens else { return }
            let was = lens.jump.on
            lens.step(pass, look.island.meters, live: plays && setting("acidWarp") && setting("acidSeal"), seal: seal.whole, top: top, stays: stays, awaits: awaits)
            for one in [self, other] { if let one, one.screen.framebufferOnly == (seal.on || lens.jump.on) { one.screen.framebufferOnly.toggle(); one.picture = nil } }
            dim = lens.flight > 0.9
            other?.dim = dim
            look.island.flight = lens.signal
            guard was || lens.jump.on else { return }
            let (shown, h) = (lens.jump.shown, bounds.height)
            func place(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            (lens.layer.isHidden, lens.layer.opacity) = (!lens.jump.on, shown)
            for line in lines { line.opacity = 1 - shown }
            let k = CGFloat(lens.size), off = lens.shake * Float(h)
            seal.layer.transform = CATransform3DScale(CATransform3DMakeTranslation(CGFloat(off.x), -CGFloat(off.y), 0), k, k, 1) // in the shader y goes down
            CATransaction.commit()
            guard lens.jump.on else { return }
            var parts: [Lens.Part] = []
            for (one, light) in [(other, other?.layer?.opacity ?? 0), (self, 1)] { if let one, let picture = one.picture { parts.append(.init(texture: picture, place: place(one.screen.frame), light: light)) } }
            let grid = figure ? 0.7 * min(lens.squeeze * 2, 1) : 1, ink = look.color == "cover" ? colors[190] : Self.plain(look)
            lens.draw(parts, words: lines.map { ($0.contents.map { $0 as! CGImage }, place($0.frame)) }, .init(cell: Float((bounds.width / 14).rounded()), grid: grid, ink: ink, strain: strain, swell: swell, clock: clock),
                      colors, look.island.meters, live: look.live, tempo: tempo, pass: pass, anew: !dim || even)
        }

        private let gauge = CAMetalLayer()
        /// The number that is shown, when it came, and the pixels it is made of.
        private var read = -1, written = 0.0, dots: [SIMD2<Float>] = [], plates: [MTLBuffer?] = [], turns = 0, shake: Float = 0
        /// How hard the track is, in the upper right corner. The harder, the more the number itself falls to pieces.
        private func measure(_ pass: Float) {
            let meters = look.island.meters, (hard, loud) = meters.lock.withLock { (meters.hardness, min(meters.needle * meters.gain * 2.2, 1)) }
            let on = look.live && look.island.heat != nil && setting("acidCount")
            if gauge.isHidden == on { gauge.isHidden = !on; read = -1 }
            guard on, let pipeline = MetersView.pipeline else { return }
            turns += 1
            shake += pass
            let wild = min(max((hard - 0.4) / 0.5, 0), 1), force = wild * wild, value = Int((hard * 100).rounded()), fresh = read < 0 || value != read && last - written > 0.12
            guard fresh || wild > 0 && turns % 2 == 0 else { return }
            if fresh {
                (read, written) = (value, last)
                dots = Self.dots(of: "\(value)%")
            }
            if plates.isEmpty { plates = (0..<4).map { _ in MetersView.gpu?.makeBuffer(length: MemoryLayout<MetersView.Block>.stride * 900, options: .storageModeShared) } }
            guard let buffer = plates[turns / 2 % 4], let drawable = gauge.nextDrawable(), let commands = MetersView.queue?.makeCommandBuffer() else { return }
            let burst = look.island.jolt, jolt = burst.x, deal = jolt > 0 ? (burst.y / 8).rounded(.down) : 0, s = Float(gauge.contentsScale), big = 6 + force + 4 * force * jolt, right = Float(gauge.bounds.width) - 48, top: Float = 40
            let width = (dots.map(\.x).max() ?? 0) + 1, height = (dots.map(\.y).max() ?? 0) + 1, middle = SIMD2(right - width * 3, top + height * 3)
            let blocks = buffer.contents().bindMemory(to: MetersView.Block.self, capacity: 900), hue = colors[Int(60 + 195 * hard)], step = (shake * 14).rounded(.down)
            var next = 0
            for (side, tint) in [(Float(-1), FrameLayers.turned(hue, 2.1) * 0.6), (1, FrameLayers.turned(hue, -2.1) * 0.6), (0, hue + (255 - hue) * 0.35)] where side == 0 || force > 0.02 {
                let color = SoundMeters.pack(tint)
                for (i, dot) in dots.enumerated() where next < 900 {
                    func luck(_ k: Float) -> Float { let x = sin(Float(i) * 12.9898 + k * 78.233 + deal) * 43758.547; return (x - x.rounded(.down)) * 2 - 1 }
                    let off = (dot - SIMD2(width, height) / 2) * big, slip = sin(dot.y * 2.7 + step * 1.9 + side)
                    var p = middle + off + SIMD2(sin(shake * 31 + Float(i) * 1.7), sin(shake * 27 + Float(i) * 2.9)) * force * (0.3 + 1.3 * loud)
                    p += (off / 9 + SIMD2(luck(1), luck(2)) * 4) * (1 + luck(3) * 0.6) * jolt * jolt * force * 34 // a kick blows it apart
                    p.x += (slip > 0.8 ? slip * 6 * force : 0) + side * force * (4 + 26 * jolt)
                    let size = (big * s).rounded()
                    blocks[next] = .init(x: (p.x * s).rounded(), y: (p.y * s).rounded(), width: size, height: size, color: color)
                    next += 1
                }
            }
            let pass = MTLRenderPassDescriptor()
            (pass.colorAttachments[0].texture, pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction) = (drawable.texture, .clear, .store)
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            fill(encoder, pipeline, buffer, next, gauge.drawableSize)
            commands.present(drawable)
            commands.commit()
        }

        /// The lit pixels of a text, from its upper left one.
        static func dots(of text: String, tight: Bool = true) -> [SIMD2<Float>] {
            guard let image = letters(text, wide: 100, .white), let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return [] }
            var found: [SIMD2<Float>] = []
            for y in 0..<image.height { for x in 0..<image.width where bytes[y * image.bytesPerRow + x * 4 + 3] > 127 { found.append(SIMD2(Float(x), Float(y))) } }
            guard tight else { return found }
            let low = found.reduce(SIMD2(repeating: .infinity)) { simd_min($0, $1) }
            return found.map { $0 - low }
        }

        /// Draws plain blocks whose colors are burned already.
        private func fill(_ encoder: MTLRenderCommandEncoder, _ pipeline: MTLRenderPipelineState, _ buffer: MTLBuffer, _ count: Int, _ size: CGSize) {
            var size = SIMD2(Float(size.width), Float(size.height)), head: Int32 = 0, ready = SIMD4<Float>(-1, 0, 0, 0)
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
            encoder.setFragmentBytes(&head, length: 4, index: 0)
            encoder.setFragmentBytes(&ready, length: 16, index: 1)
            encoder.setFragmentBytes(&ready, length: 16, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            encoder.endEncoding()
        }

        private var strain: Float = 0, swell: Float = 0, clock: Float = 0, bent = false
        /// On a hard track the grid gives way: it bulges with the sound, ripples, and a kick tears its rows aside.
        private func warp(_ pass: Float) {
            strain += ((look.live && setting("acidGrid") ? look.island.crack : 0) - strain) * min(pass * 5, 1)
            clock += pass
            let meters = look.island.meters, loud = meters.lock.withLock { min(meters.needle * meters.gain * 2.2, 1) }
            swell += (loud - swell) * min(pass * 14, 1)
            guard strain > 0.01 || bent, frames % 2 == 0, lens?.layer.opacity != 1 else { return } // 30 times a second are enough for it
            bent = strain > 0.01
            let middle = SIMD2(Float(bounds.width) / 2, Float(bounds.height) * 0.55), jolt = look.island.jolt, strain = bent ? strain : 0, swell = swell, clock = clock
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            (grid.strokeColor, axes.strokeColor) = (ink(0.19 + 0.26 * strain, now: true).cgColor, ink(0.34 + 0.26 * strain, now: true).cgColor)
            mesh { p in
                guard strain > 0 else { return p }
                let off = p - middle, far = simd_length(off) / 430, row = (p.y / 38).rounded(.down)
                let ripple = SIMD2(sin(p.y / 74 + clock * 2.3) + 0.6 * sin(p.y / 31 - clock * 3.7), sin(p.x / 92 - clock * 1.9) + 0.6 * sin(p.x / 37 + clock * 3.1))
                let luck = sin(row * 12.9898 + jolt.y * 78.233) * 43758.547, tear = (luck - luck.rounded(.down)) * 2 - 1
                return p + strain * (off * (0.4 * swell * exp(-far * far)) + ripple * (2.5 + 7 * swell) + SIMD2(abs(tear) > 0.4 ? tear * 55 * jolt.x : 0, 0))
            }
            CATransaction.commit()
        }

        /// The next cover's colors come in gently.
        private func blend(_ pass: Float) {
            if look.color == "cover" { // together with all the other effects
                let new = Self.part(of: look.island.tones())
                guard new != colors || paints.isEmpty else { return }
                colors = new
                paints = Self.paints(colors, 0.25)
                return
            }
            guard colors != aim || paints.isEmpty else { return }
            let ease = SIMD3<Float>(repeating: min(pass * (folding == nil ? 5 : 14), 1))
            for i in 0..<256 {
                colors[i] = simd_mix(colors[i], aim[i], ease)
                if simd_distance(colors[i], aim[i]) < 1 { colors[i] = aim[i] }
            }
            paints = Self.paints(colors, look.color == "green" || look.color == "white" ? 0.72 : 0.25)
        }

        /// The color for each tone: the sounds of the last seconds take all of the palette.
        private func shades(_ tones: [Float], _ pass: Float) -> [Float] {
            span.places(tones, pass).map { $0 * 255 }
        }

        /// Moves the beam through the sound since the last frame; without sound it glides to the middle and rests there.
        private func trace(_ pass: Float) {
            guard let beam, bounds.height > 0, let drawable = screen.nextDrawable(), let commands = MetersView.queue?.makeCommandBuffer() else { return }
            let meters = look.island.meters
            var points: [SIMD2<Float>] = [], tones: [Float] = [], rate: Float = 48000
            let jolt = look.island.jolt, slip = SIMD2(sin(jolt.y * 12.9), sin(jolt.y * 78.2)) * jolt.x * 0.22 // with a kick the figure jumps out of its place
            if look.live {
                meters.lock.withLock {
                    guard meters.rate > 0, meters.written > 4096 else { return }
                    rate = meters.rate
                    // The sound comes in blocks: a little behind them the beam runs evenly.
                    let goal = Double(meters.written - 1536)
                    if abs(goal - played) > 4096 { played = goal - Double(pass * rate) }
                    let from = Int(played)
                    played += Double(pass * rate) + (goal - played - Double(pass * rate)) * 0.03
                    let to = min(Int(played), meters.written - Beam.tail - 1, from + Beam.most)
                    guard to > from else { return }
                    let loud = meters.gain * 1.25 * force // the loudest hits the edges of the screen
                    points = (from - Beam.lead..<to + Beam.tail).map { simd_clamp(SIMD2(meters.left[meters.at($0)], meters.right[meters.at($0)]) * loud + slip, SIMD2(repeating: -1), SIMD2(repeating: 1)) }
                    tones = (0...Beam.parts).map { meters.tone(at: from + $0 * (to - from) / Beam.parts) }
                }
            }
            silent = points.isEmpty ? silent + pass : 0
            var energy = 48000 / rate
            if let last = points.last { spot = last } else if silent > 0.1 || !look.live {
                let next = spot * exp(-pass * 8), count = Int(pass * 6000)
                points = (0..<count + Beam.lead + Beam.tail).map { spot + (next - spot) * min(Float($0) / Float(count + 1), 1) }
                spot = next
                energy = 0.4
            }
            let shades = tones.isEmpty ? [Float](repeating: 128, count: Beam.parts + 1) : shades(tones, pass)
            keep(drawable)
            beam.draw(points, shades.map { colors[Int($0)] / 255 }, doubles: tones.isEmpty ? 0 : look.island.twins, apart: jolt.x, energy: energy * 7, reach: SIMD2(Float(bounds.width), Float(bounds.height)) / 2 - 1, pass: pass, into: drawable.texture, commands)
            commands.present(drawable)
            commands.commit()
        }

        func kick(_ force: Float) {
            push = max(push, force)
            if force >= 1, look.island.meters.lock.withLock({ look.island.meters.hardness }) > 0.5 { string.tear() }
            struck = struck || force >= 1
            other?.kick(force)
            lens?.kick(force)
            formula.kick()
        }
        func foresee(_ force: Float) { lens?.kick(force, soon: true) }

        /// Seconds that a figure comes, stays and goes.
        private static let sketch: Float = 1.9
        /// The way of the line in this frame: straight, or on its way into a figure or a solid, and pulled by the pointer.
        private func bend(_ pass: Float) -> [SIMD3<Float>] {
            guard look.kind == "wave", !guest else { return way }
            let meters = look.island.meters, (hard, loud, drops, settled, count) = meters.lock.withLock { (meters.hardness, min(meters.needle * meters.gain * 2.2, 1), meters.course.drops, meters.course.settled, meters.course.count) }
            let size = SIMD2(Float(bounds.width), Float(bounds.height)), dot = Float(Self.dot), reach = Float(screen.frame.height) / 2 - 4 * dot, from = Float(number("wallCalmFrom")), away = lens?.jump.on == true || seal?.on == true
            if sung != look.island.tracks { (sung, soft, idle) = (look.island.tracks, 0, 0) }
            if !look.live || hard > from + 0.06 { soft = 0 } else if hard < from { soft += pass }
            let ticks = UserDefaults.standard.string(forKey: "wallCalms") ?? "", next = setting("wallCalm") ? Sketch.chosen(ticks, of: Shapes.calms, after: slow.name) : nil
            let calm = soft > 6 && next != nil && !away
            if calm, ease == 0, let next, slow.song != look.island.tracks || !ticks.contains(slow.name) { slow = (next, look.island.tracks) }
            ease = calm ? min(ease + pass / 3, 1) : max(ease - pass / 0.7, 0)
            turned += pass * (0.24 + 0.45 * loud) * force

            since += pass
            stroke.time += pass
            if look.live, !away, ease == 0 { idle += pass }
            let between = struck && !away && ease == 0 && Sketch.due(idle, every: Float(number("wallSketchEvery")), count.due, beat: count.period)
            struck = false
            if drops != seen || between {
                if between || seen >= 0 && drops > seen && settled, look.live, !away, folding == nil, setting("wallSketch"), let name = Sketch.chosen(UserDefaults.standard.string(forKey: "wallSketches") ?? "", after: stroke.name) {
                    (stroke, since, idle) = ((name, 0), 0, 0)
                }
                seen = drops
            }
            if away { since = max(since, Self.sketch - 0.4) }
            let shape = since < Self.sketch ? min(since / 0.16, 1, (Self.sketch - since) / 0.4) : 0

            let line = Float(screen.frame.midY)
            string.step(pass, wide: size.x, hand: look.live && setting("wallPluck") && shape == 0 ? hand().map { SIMD2($0.x, $0.y - line) } : nil) { onDesktop }
            guard ease > 0 || shape > 0 || !string.still else { return way }
            var all = ease > 0 || shape > 0 ? Sketch.flat(size) : way.map { SIMD3($0.x * dot - size.x / 2, 0, 1) }
            if ease > 0 { all = Sketch.mix(all, Shapes.calm(slow.name, size, turn: turned, loud: loud, hop: hop), ease) }
            if !string.still { for i in all.indices { // where it is pulled the sound gives way, so that the string can be seen
                let off = string.at(all[i].x + size.x / 2) * force
                all[i].y += off
                all[i].z *= 1 - 0.75 * min(abs(off) / 80, 1)
            } }
            if shape > 0 { all = Sketch.mix(all, Shapes.figure(stroke.name, size, since: stroke.time, hop: hop), shape) }
            return all.map { SIMD3((($0.x + size.x / 2) / dot).rounded(), $0.y / reach, $0.z) }
        }
        /// The pointer in this view, from the lower left corner.
        private func hand() -> SIMD2<Float>? {
            guard let window else { return nil }
            let at = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            return bounds.contains(at) ? SIMD2(Float(at.x), Float(at.y)) : nil
        }
        /// Whether the pointer is over the desktop and not over some window.
        private var onDesktop: Bool {
            let id = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            guard id > 0, let one = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(id)) as? [[String: Any]])?.first else { return true }
            return (one[kCGWindowLayer as String] as? Int ?? 0) < 0
        }

        /// The line on its way into the dot and out of it.
        private func roll(_ way: [SIMD3<Float>]) -> [SIMD3<Float>] {
            guard let time = folding, look.kind == "wave" else { return way }
            let middle = Float(bounds.width / Self.dot) / 2
            return way.map { let one = Sketch.roll(($0.x - middle) / middle, time); return SIMD3((middle + one.x * middle).rounded(), $0.y * one.high, $0.z * one.high) }
        }

        /// The last moments of a track: the line is in the dot when the next one begins.
        private var ends: Bool {
            guard let track = look.track, track.isPlaying, track.duration > 20 else { return false }
            let left = track.duration - track.position(at: .now)
            return left > 0 && left < 0.3
        }
        /// The next track: like an old tube the picture folds into a line and a dot, and opens again in the new colors.
        private func turn(_ pass: Float) {
            let now = look.island.tracks, clock = CACurrentMediaTime()
            func start() { if folded >= 0, look.live, folding == nil, look.kind != "tree", lens?.jump.on != true, setting("wallTurn") { (folding, waited) = (0, 0) } }
            if let at = early, clock - at > 5 { early = nil }
            if folded != now {
                if early == nil { start() }
                (folded, early) = (now, nil)
            } else if early == nil, called != look.island.calls || ends {
                // The sound of the next one is here before its name, so that is not waited for.
                start()
                early = clock
            }
            called = look.island.calls
            guard var time = folding else { cover = look.island.artwork; return }
            // The dot waits a little for the new cover, and for the name longer.
            let opens: Float = look.kind == "wave" ? Sketch.turn : 0.44, bare = look.color == "cover" && (look.island.artwork == nil || look.island.artwork === cover)
            if time > opens - 0.06, time < opens, early != nil && waited < 0.8 || bare && waited < 0.6 { waited += pass } else { time += pass }
            func part(_ from: Float, _ to: Float) -> Float { let x = min(max((time - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }
            if look.kind == "wave" {
                folding = time < Sketch.rolled ? time : nil
                other?.veil = 1 - part(0, 0.25) + part(0.9, Sketch.rolled)
                let (grid, words) = (1 - 0.65 * part(0, 0.3) + 0.65 * part(Sketch.turn, 1.1), 1 - part(0, 0.15) + part(0.75, 1.15))
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                (self.grid.opacity, axes.opacity) = (grid, grid)
                if lens?.jump.on != true { for line in lines { line.opacity = words } }
                CATransaction.commit()
                return
            }
            folding = time < 1.15 ? time : nil
            fold(folding == nil ? 1 : 1 - part(0.1, 0.34) + part(0.52, 0.8), folding == nil ? 1 : 1 - part(0, 0.18) + part(0.72, 1.15))
        }
        /// Presses the picture together towards its middle, 1 is as it is; what is left of it shines as a bar.
        /// The wave does this itself, in `roll`.
        private func fold(_ wide: Float, _ high: Float) {
            let flat = CGFloat(max(high, 0.004)), thin = CGFloat(max(wide, 0.004))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for one in [grid, axes, screen, other?.layer] {
                guard let one else { continue }
                let x = bounds.width / 2 - one.position.x, y = bounds.height * 0.55 - one.position.y // a view's layer hangs by its corner, the others by their middle
                one.transform = wide == 1 && high == 1 ? CATransform3DIdentity : CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), thin, flat, 1), -x, -y, 0)
                if one !== other?.layer { one.opacity = high * high }
            }
            if lens?.jump.on != true { for line in lines { line.opacity = high * high } }
            spark.isHidden = high > 0.6
            let long = max(bounds.width * thin, 8), tall: CGFloat = wide < 0.1 ? 8 : 4
            spark.frame = CGRect(x: ((bounds.width - long) / 2).rounded(), y: (bounds.height * 0.55 - tall / 2).rounded(), width: long.rounded(), height: tall)
            spark.backgroundColor = ink(1, white: 0.55).cgColor
            spark.opacity = 1 - min(high / 0.6, 1)
            CATransaction.commit()
        }

        /// A packed color with less light.
        static func dimmed(_ color: UInt32, _ much: Float) -> UInt32 {
            guard much < 1 else { return color }
            let part = UInt32(max(much, 0) * 256)
            return color & 0xFF000000 | ((color & 0xFF00FF) * part) >> 8 & 0xFF00FF | ((color & 0xFF00) * part) >> 8 & 0xFF00
        }

        private func draw(_ pass: Float) {
            push *= exp(-pass / 0.13)
            hop += (push - hop) * min(pass * 32, 1)
            if look.kind == "tree", hop > 0.001 { plan() }
            let way = roll(bend(pass)), count = way.count, meters = look.island.meters
            guard count > 0, buffers.count == 4, let buffer = buffers[frames % 4], let pipeline = MetersView.pipeline, let drawable = screen.nextDrawable(), let commands = MetersView.queue?.makeCommandBuffer() else { return }
            let length = 4000, parts = 40, jolt = look.island.jolt
            blow += ((setting("acidBlow") ? look.island.crack : 0) - blow) * min(pass * 6, 1)
            // Near the limit it gets more sensitive than the screen has room for, with every kick even more.
            let blow = blow > 0.01 ? blow : 0, gain = force * Self.calm * (1 + blow * (0.45 + 1.2 * jolt.x))
            func bound(_ x: Float) -> Float { let much = x / 0.88, square = much * much; return blow > 0 ? x / (1 + square * square * blow).squareRoot().squareRoot() : x }
            var trace = Trace(line: .init(repeating: .zero, count: count), shades: .init(repeating: 128, count: count), way: way), tones: [Float] = []
            meters.lock.withLock {
                guard let start = meters.trace(length, wide: count, { trace.line[$0] = SIMD2(bound($1 * gain), bound($2 * gain)) }), look.color == "music" || look.color == "cover" else { return }
                tones = (0...parts).map { meters.tone(at: start + $0 * length / parts) }
            }
            crest = trace.line.reduce(0) { max($0, abs($1.x), abs($1.y)) }
            let shades = shades(tones, pass)
            if !shades.isEmpty {
                for i in 0..<count {
                    let at = Float(i * parts) / Float(count), k = Int(at)
                    trace.shades[i] = UInt8(shades[k] + (shades[k + 1] - shades[k]) * (at - Float(k)))
                }
            }
            Sketch.close(&trace.line, &trace.shades, ease)
            traces[frames % traces.count] = trace
            keep(drawable)
            let blocks = buffer.contents().bindMemory(to: MetersView.Block.self, capacity: count * (Self.ages.count + 4))
            let s = Float(screen.contentsScale * Self.dot), rows = Float(screen.frame.height / Self.dot), reach = rows / 2 - 4
            var next = 0
            if jolt.x > 0 { // the beam loses its sync: pieces of the line slip aside and up or down
                let whole = trace, piece = max(count / 26, 1)
                var luck = SplitMix(state: UInt64(jolt.y) &* 7919 &+ 1)
                for from in stride(from: 0, to: count, by: piece) where Float.random(in: 0...1, using: &luck) < 0.55 {
                    let aside = Int(Float.random(in: -1...1, using: &luck) * jolt.x * Float(piece) * 2.5), off = Float.random(in: -1...1, using: &luck) * jolt.x * (0.2 + 0.3 * blow)
                    for i in from..<min(from + piece, count) {
                        let k = min(max(i + aside, 0), count - 1)
                        (trace.line[i], trace.shades[i]) = (simd_clamp(whole.line[k] + off, SIMD2(repeating: -1), SIMD2(repeating: 1)), whole.shades[k])
                    }
                }
            }
            var there = count
            if look.kind == "tree" {
                if planted != look.island.tracks { drawn = max(drawn - pass / 0.35, 0); if drawn == 0 { planted = look.island.tracks } } else { drawn = min(drawn + pass / 1.8, 1) }
                there = Int(Float(count) * drawn * drawn * (3 - 2 * drawn))
            }
            // The doubles are darker behind the words.
            let plates = lines.filter { $0.contents != nil }.map { ($0.frame.minX / Self.dot, $0.frame.maxX / Self.dot, (screen.frame.maxY - $0.frame.maxY) / Self.dot, (screen.frame.maxY - $0.frame.minY) / Self.dot) }.map { SIMD4(Float($0.0), Float($0.1), Float($0.2), Float($0.3)) }
            func behind(_ x: Float, _ top: Float, _ bottom: Float) -> Float {
                plates.reduce(1) { min($0, 0.2 + 0.8 * min(max($1.x - x, x - $1.y, $1.z - bottom, top - $1.w, 0) / 16, 1)) }
            }
            func add(_ trace: Trace, _ thick: Float, _ colors: [UInt32], shy: Bool = false) {
                let there = min(there, trace.way.count) // an older line may have fewer points
                for (i, x) in trace.line.prefix(there).enumerated() {
                    let at = trace.way[i], top = (rows / 2 - (at.y + x.y * at.z) * reach - thick / 2).rounded(), bottom = (rows / 2 - (at.y + x.x * at.z) * reach + thick / 2).rounded()
                    let step = i + 1 < there ? trace.way[i + 1].x - at.x : 1, wide = abs(step) > 1 && abs(step) < 5 ? abs(step) : 1 // no holes where the points are far apart
                    blocks[next] = .init(x: (step < 0 ? at.x + 1 - wide : at.x) * s, y: top * s, width: wide * s, height: (bottom - top) * s, color: shy ? Self.dimmed(colors[Int(trace.shades[i])], behind(at.x, top, bottom)) : colors[Int(trace.shades[i])])
                    next += 1
                }
            }
            for (age, colors) in zip(Self.ages, paints) { // a slow solid glows on for longer
                let age = Int(Float(age) * (1 + 3.2 * ease))
                if frames >= age { add(traces[(frames - age) % traces.count], 2, colors) }
            }
            // A hard track doubles the line in colors of its own: one rides over it, the other under it, and a kick throws them off.
            let twins = look.island.twins
            if twins > 0 {
                for (side, paint) in [(Float(1), 6), (-1, 7)] {
                    add(Trace(line: SoundMeters.double(trace.line, side, jolt.x), shades: trace.shades, way: way), 2 + (2 * twins).rounded(), paints[paint], shy: true)
                }
            }
            add(trace, 3, paints[4])
            add(trace, 1, paints[5])
            if let time = folding, look.kind == "wave" { // the dot is bigger than the line is thick, and the bass moves it
                let near = 1 - abs(Sketch.roll(1, time).x), size = ((3 + 6 * hop) * near * near * near * 2).rounded() + 1
                if size > 2 {
                    blocks[next] = .init(x: ((Float(bounds.width / Self.dot) - size) / 2).rounded() * s, y: ((rows - size) / 2).rounded() * s, width: size * s, height: size * s, color: SoundMeters.pack(colors[190] + (255 - colors[190]) * 0.6))
                    next += 1
                }
            }
            frames += 1

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            fill(encoder, pipeline, buffer, next, screen.drawableSize)
            commands.present(drawable)
            commands.commit()
        }

        /// The grid and the words are green, or in the cover's color together with the beam.
        /// `now`: as the line is colored this moment, not as it soon will be.
        private func ink(_ part: Float, white: Float = 0, now: Bool = false) -> NSColor {
            let color: SIMD3<Float> = look.color == "cover" ? (now ? colors : aim)[190] : Self.plain(look), c = (color + (255 - color) * white) * part / 255
            return NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        }

        private func tint() {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.6) // as gently as the beam
            if !guest { layer?.backgroundColor = ink(0.035).cgColor }
            grid.strokeColor = ink(0.19).cgColor
            axes.strokeColor = ink(0.34).cgColor
            CATransaction.commit()
            stale = true
        }

        private func write(_ words: [String]) {
            guard words != shown || stale, bounds.width > 0 else { return }
            let sung = words[0] != shown[0]
            (shown, stale) = (words, false)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // Above the Dock and the frame around the screen.
            let dock = window?.screen.map { $0.visibleFrame.minY - $0.frame.minY } ?? 0, base = max(bounds.height * 0.13, dock + 70)
            for (line, (text, big, color)) in zip(lines, [(words[0], 3.0, ink(1, white: 0.2)), (words[1], 2, ink(0.48))]) {
                let image = Self.letters(text, wide: Int((bounds.width - 160) / big), color)
                line.contents = image
                let size = CGSize(width: CGFloat(image?.width ?? 0) * big, height: CGFloat(image?.height ?? 0) * big)
                line.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: big == 3 ? base : base - 14 - size.height, width: size.width, height: size.height)
            }
            if sung { lines[0].mask = nil } // the last line's would cut a longer one
            guard sung, look.live, lines[0].frame.width > 0 else { return }
            // The beam writes it from left to right.
            let mask = CALayer(), size = lines[0].bounds.size
            mask.backgroundColor = .black
            mask.anchorPoint = .zero
            mask.bounds = CGRect(origin: .zero, size: size)
            lines[0].mask = mask
            let write = CABasicAnimation(keyPath: "bounds.size.width")
            (write.fromValue, write.toValue, write.duration) = (0, size.width, 0.3)
            mask.add(write, forKey: nil)
        }

        /// Text one pixel to a dot, without smoothing: enlarged, it looks like the letters of an old screen.
        static func letters(_ text: String, wide: Int, _ color: NSColor) -> CGImage? {
            guard !text.isEmpty, wide > 0 else { return nil }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let text = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Monaco", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: color, .paragraphStyle: style])
            let box = text.boundingRect(with: CGSize(width: CGFloat(wide), height: 64), options: .usesLineFragmentOrigin), size = CGSize(width: min(ceil(box.width) + 2, CGFloat(wide)), height: ceil(min(box.height, 64)))
            guard size.width > 0, size.height > 0, let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.setAllowsAntialiasing(false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            text.draw(with: CGRect(origin: .zero, size: size), options: .usesLineFragmentOrigin)
            NSGraphicsContext.restoreGraphicsState()
            return context.makeImage()
        }
    }

    func makeNSView(context: Context) -> Screen {
        let view = Screen(self)
        island.pulse = { [weak view] in view?.kick($0) }
        island.foresee = { [weak view] in view?.foresee($0) }
        return view
    }
    func updateNSView(_ view: Screen, context: Context) { view.look = self }
}

/// Luck that can be repeated: a torn picture stays the same for a few frames.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
