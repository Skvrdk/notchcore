import MetalKit
import SwiftUI

/// The strip of seven meters: spectrogram, waveform, loudness, stereo, VU, oscilloscope and spectrum.
/// Raw pixels on black, nothing blurred. Metal draws what moves, plain layers hold the scales and texts.
struct MetersView: NSViewRepresentable {
    static let height: CGFloat = 110
    /// The most it takes on each side of the notch: a wider waveform would outrun the measured history.
    static let limit: CGFloat = 596, width: CGFloat = 1440
    let island: Island
    let reach: (left: CGFloat, right: CGFloat)
    let form: Form
    /// Next to the notch, taken by an alert or an event; the meters there make room for it.
    let cleared: (left: CGFloat, right: CGFloat)

    /// Slim: inside the menu bar only, fewer meters without scales. Open: around the player, which takes `beside` on both sides of the notch.
    enum Form: Equatable { case slim, full, open(beside: CGFloat, height: CGFloat) }

    enum Kind: Int, CaseIterable { case spectrogram, wave, loudness, stereo, needle, scope, spectrum }

    private static let edge: CGFloat = 6, gap: CGFloat = 5
    /// To the rim of the open island: its corners are rounder.
    private static let margin: CGFloat = 10
    /// Which meters fit on one side, from the notch outwards. A meter without a width of its own shares what is left.
    private static func fitting(_ space: CGFloat, left: Bool, slim: Bool) -> [(kind: Kind, width: CGFloat?)] {
        switch space - 2 * edge {
        case ..<56: []
        case ..<150 where slim && !left: [(.stereo, 56)]
        case ..<250 where slim && !left: [(.stereo, 56), (.spectrum, nil)]
        case _ where slim && !left: [(.stereo, 56), (.scope, nil), (.spectrum, nil)]
        case 190... where slim: [(.wave, nil), (.spectrogram, nil)]
        case ..<90: []
        case ..<190: [(left ? .spectrogram : .spectrum, nil)]
        case ..<(left ? 290 : 240): left ? [(.wave, nil), (.spectrogram, nil)] : [(.scope, nil), (.spectrum, nil)]
        case ..<330 where !left: [(.needle, 148), (.spectrum, nil)]
        default: left ? [(.loudness, 80), (.wave, nil), (.spectrogram, nil)] : [(.needle, 148), (.scope, nil), (.spectrum, nil)]
        }
    }

    /// How much of the free space on both sides the meters use.
    static func reach(left: CGFloat, right: CGFloat, _ form: Form) -> (left: CGFloat, right: CGFloat) {
        func used(_ space: CGFloat, _ left: Bool) -> CGFloat {
            if case .open(let beside, _) = form { return space < beside + edge + margin + 57 ? 0 : min(space, limit).rounded(.down) }
            let slim = form == .slim
            let meters = fitting(space, left: left, slim: slim), most: CGFloat = slim && left ? 516 : limit
            if meters.isEmpty { return 0 }
            // Without a meter that stretches, no wider than needed.
            return meters.contains { $0.width == nil } ? min(space, most).rounded(.down) : meters[0].width! + 2 * edge
        }
        return (used(left, true), used(right, false))
    }

    /// Where the meters are: x from the notch's middle, y from the top.
    static func boxes(reach: (left: CGFloat, right: CGFloat), _ form: Form, notch: CGSize) -> [Kind: CGRect] {
        var boxes: [Kind: CGRect] = [:]
        if case .open(let beside, let height) = form {
            for (space, side, kinds) in [(reach.left, -1.0, [Kind.wave, .spectrogram]), (reach.right, 1, [.stereo, .spectrum])] where space > 0 {
                // One above the other, or side by side where that would make them too flat.
                let all = CGSize(width: space - beside - edge - margin, height: height - 2 * margin), flat = all.width > 250
                let size = CGSize(width: flat ? ((all.width - gap) / 2).rounded(.down) : all.width, height: flat ? all.height : ((all.height - gap) / 2).rounded(.down))
                for (i, kind) in kinds.enumerated() {
                    let x = notch.width / 2 + beside + edge + (flat ? CGFloat(i) * (size.width + gap) : 0)
                    boxes[kind] = CGRect(origin: CGPoint(x: side < 0 ? -x - size.width : x, y: margin + (flat ? 0 : CGFloat(i) * (size.height + gap))), size: size)
                }
            }
            return boxes
        }
        let slim = form == .slim
        if !slim { boxes[.stereo] = CGRect(x: 0.5 - notch.width / 2, y: notch.height + 2, width: notch.width - 1, height: height - notch.height - 4) } // under the camera
        for (space, side) in [(reach.left, -1.0), (reach.right, 1)] {
            let meters = fitting(space, left: side < 0, slim: slim), shared = CGFloat(meters.filter { $0.width == nil }.count)
            let rest = space - 2 * edge - meters.reduce(0) { $0 + ($1.width ?? 0) } - gap * CGFloat(meters.count - 1)
            var x = notch.width / 2 + edge
            for meter in meters {
                let width = meter.width ?? (rest / shared).rounded(.down)
                boxes[meter.kind] = CGRect(x: side < 0 ? -x - width : x, y: slim ? 3 : 5, width: width, height: slim ? notch.height - 6 : 100)
                x += width + gap
            }
        }
        return boxes
    }

    /// How much of the spectrum's height this value takes. Music falls off towards the treble; the tilt evens it out.
    static func share(of value: Float, at hertz: Float, _ gain: Float) -> Float {
        min(max((20 * log10(value * gain + 1e-7) + 3.5 * log2(hertz / 1000) + 66) / 66, 0), 1)
    }

    static func note(_ hertz: Float) -> String {
        let key = Int((69 + 12 * log2(hertz / 440)).rounded())
        return ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][key % 12] + "\(key / 12 - 1)"
    }

    struct Block { var x, y, width, height: Float; var color: UInt32 }

    static let gpu = MTLCreateSystemDefaultDevice()
    static let queue = gpu?.makeCommandQueue()
    static let pipeline: MTLRenderPipelineState? = {
        guard let gpu, let library = try? gpu.makeLibrary(source: shader, options: nil) else { return nil }
        let setup = MTLRenderPipelineDescriptor()
        setup.vertexFunction = library.makeFunction(name: "blocks")
        setup.fragmentFunction = library.makeFunction(name: "paint")
        setup.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? gpu.makeRenderPipelineState(descriptor: setup)
    }()

    /// A block without alpha is the spectrogram; its red then says how bright it is.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Block { packed_float4 box; uchar4 color; };
    struct Spot { float4 at [[position]]; float2 inside; float4 color [[flat]]; float rows [[flat]], wide [[flat]]; };
    vertex Spot blocks(uint v [[vertex_id]], uint i [[instance_id]], device const Block *all [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
        float4 box = float4(all[i].box); float2 inside = float2(v & 1, v >> 1) * box.zw, p = (box.xy + inside) / size;
        return { float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), inside, float4(all[i].color) / 255, box.w, box.z };
    }
    // The same as `FrameLayers.burn`; `all` holds the fields of `Heat`.
    float3 burn(float3 c, float4 all) {
        float heat = all.x, over = all.y;
        if (heat < 0 || max3(c.r, c.g, c.b) <= 0) return c;
        float turn = over * (heat * heat * (dot(c, float3(0.21, 0.72, 0.07)) - 0.4) * 1.8 + all.z * 0.4);
        c = saturate(c * cos(turn) + cross(float3(0.57735), c) * sin(turn) + float3(dot(c, float3(1.0 / 3))) * (1 - cos(turn)));
        float top = max(max3(c.r, c.g, c.b), 0.001), vivid = (top - min3(c.r, c.g, c.b)) / top;
        float juice = heat < 0.4 ? 0.5 + heat / 0.8 : mix(1.0, min(1 / max(vivid, 0.01), 3.5), saturate((heat - 0.4) / 0.35));
        c = saturate((top - (top - c) * juice) * (pow(top, 1.15 - 0.55 * heat - 0.3 * over) / top));
        c.g = max(c.g, (c.b - c.r) * 0.6 * over);
        return c;
    }
    fragment float4 paint(Spot in [[stage_in]], constant int &head [[buffer(0)]], constant float4 &heat [[buffer(1)]], constant float2 &jolt [[buffer(2)]], texture2d<float> picture [[texture(0)]]) {
        if (in.color.a > 0) return float4(burn(in.color.rgb, heat), in.color.a);
        // In a low strip several rows share a pixel: the brightest one shows, or the thin threads would drop out.
        // With a kick on a hard track its rows slip aside.
        float luck = fract(sin(dot(float2(floor(in.inside.y / 5), jolt.y), float2(12.9898, 78.233))) * 43758.5453);
        uint x = uint(clamp(in.inside.x + (luck < 0.6 ? (luck / 0.6 - 0.5) * 70 * jolt.x : 0), 0.0, in.wide - 1)) + head, high = picture.get_height();
        x %= picture.get_width();
        uint row = uint((in.inside.y - 0.5) / in.rows * high), count = max(uint(ceil(high / in.rows)), 1u);
        float3 best = 0;
        for (uint i = 0; i < count; i++) {
            float3 c = picture.read(uint2(x, min(row + i, high - 1))).rgb;
            if (c.r * 2 + c.g > best.r * 2 + best.g) best = c; // grows all the way from black to white
        }
        return float4(burn(best, heat) * in.color.r, 1);
    }
    """

    final class Strip: NSView {
        private static let ink = NSColor(srgbRed: 0.69, green: 0.77, blue: 0.9, alpha: 1), red = NSColor(srgbRed: 1, green: 0.23, blue: 0.12, alpha: 1)
        private static let inkColor = SoundMeters.pack([176, 196, 230]), redColor = SoundMeters.pack([255, 59, 31]), dimColor = SoundMeters.pack([90, 96, 112]), black = UInt32(255) << 24
        private static let font = NSFont.monospacedSystemFont(ofSize: 8, weight: .semibold)

        private let screen = CAMetalLayer()
        /// The scales, one layer for each meter, in the order of `Kind`.
        private let scales = Kind.allCases.map { _ in CALayer() }
        private let needle = CALayer(), badge = CALayer(), badgeValue = CATextLayer(), badgeUnit = CATextLayer(), note = CATextLayer()
        private let picture: MTLTexture?
        /// One more than the drawables there can be on their way to the screen, so none is overwritten while it is drawn.
        private let buffers = (0..<4).map { _ in gpu?.makeBuffer(length: MemoryLayout<Block>.stride * capacity, options: .storageModeShared) }
        private static let capacity = 6000
        private var link: CADisplayLink?
        private var frames = 0, copied = 0, shown = 0.0, last = 0.0, lastText = 0.0, scale: CGFloat = 0, swing: Float = 0
        /// How bright the doubles are, and the jolt of a hard track.
        private var wild = SIMD2<Float>.zero
        /// It takes the strip over while the wallpaper flies; made with the first flight.
        private var nose: NotchFlight?, building = false, emerged = 0.0
        /// How much wider the notch is on each side for an alert in flight: as drawn right now, or eased while the strip is not folded.
        private var wing = 0.0, unalerted = 1.0
        private var fades = [Float](repeating: 0, count: Kind.allCases.count)
        var look: MetersView { didSet { if oldValue.reach != look.reach || oldValue.form != look.form { needsLayout = true } } }

        init(_ look: MetersView) {
            self.look = look
            let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: SoundMeters.columns, height: SoundMeters.rows, mipmapped: false)
            picture = gpu?.makeTexture(descriptor: kind)
            super.init(frame: .zero)
            wantsLayer = true
            screen.device = gpu
            screen.pixelFormat = .bgra8Unorm
            screen.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            screen.isOpaque = false
            for scale in scales { scale.masksToBounds = true; layer?.addSublayer(scale) }
            layer?.addSublayer(screen)
            needle.backgroundColor = CGColor(srgbRed: 1, green: 0.54, blue: 0.12, alpha: 1)
            needle.allowsEdgeAntialiasing = true
            scales[Kind.needle.rawValue].addSublayer(needle)
            badge.addSublayer(badgeValue)
            badge.addSublayer(badgeUnit)
            badgeUnit.string = "LUFS"
            for (text, color, alignment) in [(badgeValue, NSColor.black, CATextLayerAlignmentMode.center), (badgeUnit, Self.ink, .center), (note, .white, .right)] {
                text.font = Self.font
                text.fontSize = 8
                text.foregroundColor = color.cgColor
                text.alignmentMode = alignment
            }
            badgeValue.backgroundColor = Self.ink.cgColor
            layer?.addSublayer(badge)
            layer?.addSublayer(note)
        }
        required init?(coder: NSCoder) { nil }

        /// The view is wider than the strip ever gets and has the notch in its middle.
        private var boxes: [Kind: CGRect] = [:]
        /// Where the meters are heading, and how fast; they move with the island, on the same spring.
        private var goals: [Kind: CGRect] = [:], speeds: [Kind: CGRect.AnimatableData] = [:]
        /// The sizes the scales were drawn for.
        private var drawn: [Kind: CGSize] = [:], starting = false
        private var opened: Bool { if case .open = look.form { true } else { false } }
        private func hides(_ kind: Kind) -> Bool {
            guard let box = goals[kind] else { return true }
            if opened { return false }
            if kind == .stereo, look.form == .full { return false }
            let half = look.island.notch.width / 2, middle = bounds.width / 2
            return box.maxX > middle - half - look.cleared.left && box.minX < middle + half + look.cleared.right
        }

        override func viewWillMove(toWindow new: NSWindow?) {
            super.viewWillMove(toWindow: new)
            if new == nil { (look.island.folded, look.island.fires, look.island.emerging) = (false, false, false) }
            if (window == nil) != (new == nil) { look.island.meters.watch(new != nil) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            copied = 0
            needsLayout = true
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = .init(minimum: 60, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let scale = window?.backingScaleFactor ?? 2
            let goals = MetersView.boxes(reach: look.reach, look.form, notch: look.island.notch).mapValues { $0.offsetBy(dx: bounds.width / 2, dy: 0) }
            guard bounds.width > 0, self.goals != goals || self.scale != scale else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // As wide as the free space, so it keeps its size while the meters move inside.
            let half = look.island.notch.width / 2, free = look.island.free
            let left = (bounds.width / 2 - half - min(free.left, MetersView.limit)).rounded(.down), right = (bounds.width / 2 + half + min(free.right, MetersView.limit)).rounded(.up)
            screen.frame = CGRect(x: left, y: 0, width: right - left, height: bounds.height)
            screen.contentsScale = scale
            screen.drawableSize = CGSize(width: screen.frame.width * scale, height: bounds.height * scale)
            if self.scale != scale { drawn = [:] }
            let old = self.goals, still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            (self.goals, self.scale, starting) = (goals, scale, true)
            for (kind, goal) in goals {
                // What is not on show yet fades in at its place, the others move there.
                if still, old[kind] != goal { fades[kind.rawValue] = 0 }
                if fades[kind.rawValue] == 0 { (boxes[kind], speeds[kind]) = (goal, .zero) }
                // A shrinking scale is redrawn on arrival: a small picture would look coarse stretched.
                if drawn[kind] == nil || boxes[kind] == goal || goal.width > boxes[kind]!.width { draw(kind) }
            }
            for text in [badgeValue, badgeUnit, note] { text.contentsScale = scale }
            needle.bounds = CGRect(x: 0, y: 0, width: 2, height: 98)
            needle.anchorPoint = CGPoint(x: 0.5, y: -20.0 / 98) // it turns around a point below the strip
            badgeValue.frame = CGRect(x: 0, y: 10, width: 34, height: 11)
            place()
        }

        private func draw(_ kind: Kind) {
            guard let size = goals[kind]?.size, drawn[kind] != size else { return }
            drawn[kind] = size
            scales[kind.rawValue].contentsScale = scale
            scales[kind.rawValue].contents = still(size) { drawScale(kind, size) }
        }

        /// One step of the way to the new places.
        private func move(_ seconds: Double) {
            let spring = look.island.spring
            for (kind, goal) in goals {
                guard var box = boxes[kind], box != goal else { continue }
                var speed = speeds[kind] ?? .zero
                spring.update(value: &box.animatableData, velocity: &speed, target: goal.animatableData, deltaTime: seconds)
                var left = goal.animatableData
                left -= box.animatableData
                if left.magnitudeSquared < 0.02, speed.magnitudeSquared < 25 { (box, speed) = (goal, .zero) }
                (boxes[kind], speeds[kind]) = (box, speed)
                if box == goal { draw(kind) }
            }
        }

        private func place() {
            for (kind, box) in boxes { scales[kind.rawValue].frame = CGRect(x: box.minX, y: bounds.height - box.maxY, width: box.width, height: box.height) }
            needle.position = CGPoint(x: (boxes[.needle]?.width ?? 0) / 2, y: -34)
            let area = boxes[.spectrum] ?? .zero
            note.frame = CGRect(x: area.minX, y: bounds.height - area.minY - 11, width: area.width - 4, height: 11)
        }

        /// Draws once, from the top left; nothing of it moves later.
        private func still(_ size: CGSize, _ draw: () -> Void) -> CGImage? {
            guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.translateBy(x: 0, y: size.height * scale)
            context.scaleBy(x: scale, y: -scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            draw()
            NSGraphicsContext.restoreGraphicsState()
            return context.makeImage()
        }

        private func write(_ text: String, at p: CGPoint, _ color: NSColor, size: CGFloat = 8, align: CGFloat = 0.5) {
            let text = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
            text.draw(at: CGPoint(x: p.x - text.size().width * align, y: p.y - text.size().height / 2))
        }

        private func drawScale(_ kind: Kind, _ size: CGSize) {
            let (w, h) = (size.width, size.height), hair = 1 / scale
            func line(_ a: CGPoint, _ b: CGPoint, _ color: NSColor, _ width: CGFloat) {
                let path = NSBezierPath()
                path.move(to: a); path.line(to: b)
                path.lineWidth = width; color.setStroke(); path.stroke()
            }
            switch kind {
            case .loudness:
                for level in [0, 6, 12, 24, 36, 50] {
                    let y = Self.height(of: -Float(level), in: h)
                    write("\(level)", at: CGPoint(x: 14, y: y), Self.ink, size: 7.5, align: 1)
                    Self.ink.setFill()
                    CGRect(x: 16, y: y - hair, width: 4, height: 2 * hair).fill()
                }
                NSColor(white: 0.1, alpha: 1).setFill()
                for x in [23.0, 32] { CGRect(x: x, y: 6, width: 7, height: h - 10).fill() }
            case .stereo:
                let center = CGPoint(x: w / 2, y: h - 1), r = min(h, w / 2) - 3, gray = NSColor(white: 0.27, alpha: 1)
                for k in [1, 0.8, 0.6, 0.4] {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: r * k, startAngle: 180, endAngle: 360)
                    arc.lineWidth = 0.8; gray.setStroke(); arc.stroke()
                }
                for side in [-1.0, 1] { line(center, CGPoint(x: center.x + side * r * 0.707, y: center.y - r * 0.707), gray, 0.8) }
            case .needle:
                let center = CGPoint(x: w / 2, y: h + 34), r = 98.0
                func point(_ angle: Double, _ r: Double) -> CGPoint { CGPoint(x: center.x + sin(angle) * r, y: center.y - cos(angle) * r) }
                func arc(_ from: Double, _ to: Double, _ color: NSColor, _ width: CGFloat) {
                    let path = NSBezierPath()
                    path.appendArc(withCenter: center, radius: r, startAngle: from * 180 / .pi - 90, endAngle: to * 180 / .pi - 90)
                    path.lineWidth = width; color.setStroke(); path.stroke()
                }
                arc(Self.angle(0), Self.angle(1), Self.ink, 2)
                arc(Self.angle(1), Self.angle(1.4125), Self.red, 4)
                for mark in [-20, -10, -7, -5, -3, -1, 0, 1, 2, 3] {
                    let angle = Self.angle(pow(10, Double(mark) / 20)), color = mark > 0 ? Self.red : Self.ink
                    line(point(angle, r), point(angle, r + 9), color, 1.6)
                    write("\(abs(mark))", at: point(angle, r + 16), color)
                }
                write("VU", at: CGPoint(x: center.x, y: center.y - r + 20), NSColor(white: 0.4, alpha: 1), size: 10)
            case .spectrum:
                for decade in [10.0, 100, 1000, 10000] {
                    for i in 1..<10 where decade * Double(i) > 30 && decade * Double(i) < 18000 {
                        NSColor(white: i == 1 ? 0.3 : 0.15, alpha: 1).setFill()
                        CGRect(x: Self.place(of: decade * Double(i)) * w, y: 0, width: hair, height: h).fill()
                    }
                }
                for (hertz, name) in [(100.0, "100"), (1000, String(localized: "1к")), (10000, String(localized: "10к"))] where h > 60 && Self.place(of: hertz) * w + 18 < w {
                    write(name, at: CGPoint(x: Self.place(of: hertz) * w + 3, y: h - 6), NSColor(white: 0.5, alpha: 1), size: 7, align: 0)
                }
            default: break
            }
        }

        /// From decibels to points below the top of the loudness meter.
        private static func height(of level: Float, in h: CGFloat) -> CGFloat { 6 + (h - 10) * CGFloat(min(max(-level, 0), 54) / 54) }
        private static func angle(_ value: Double) -> Double { -0.62 + 1.24 * min(max(value / 1.4125, 0), 1.03) }
        private static func place(of hertz: Double) -> Double { log(hertz / 30) / log(18000 / 30) }

        @objc private func tick(_ link: CADisplayLink) {
            // The time this frame is shown, not the time it is drawn: the picture moves by even steps.
            let now = link.targetTimestamp, pass = min(now - last, 0.1)
            last = now
            // On the move, the picture and the scales under it have to reach the screen in the same frame.
            let moving = goals.contains { boxes[$0.key] != $0.value }
            screen.presentsWithTransaction = moving
            guard scale > 0, screen.drawableSize.width > 0, let picture, let pipeline = MetersView.pipeline,
                  let buffer = buffers[frames % buffers.count], let commands = MetersView.queue?.makeCommandBuffer(), let drawable = screen.nextDrawable() else { return }
            frames += 1
            // A new meter appears once the others are out of its way.
            let busy = goals.contains { abs((boxes[$0.key] ?? $0.value).midX - $0.value.midX) > 12 }
            for kind in Kind.allCases {
                let old = fades[kind.rawValue], goal: Float = hides(kind) || busy && old == 0 ? 0 : 1
                guard old != goal else { continue }
                let new = old + (goal - old) * Float(1 - exp(-pass / 0.06))
                fades[kind.rawValue] = abs(new - goal) < 0.01 ? goal : new
            }

            // The island starts moving on this frame too, however long it took to prepare.
            if moving { move(starting ? min(pass, 1 / 60) : pass) }
            starting = false

            if !building, look.island.flight != nil { // its shader takes a while, and the leap must not stutter
                building = true
                DispatchQueue.global(qos: .userInitiated).async { let new = NotchFlight(MetersView.gpu); DispatchQueue.main.async { self.nose = new } }
            }
            nose?.step(Float(pass), look.island.flight, free: !opened && look.island.nextEvent == nil, leaving: !look.island.showsMeters, now: CACurrentMediaTime())
            if look.island.folded != (nose?.folded ?? false) {
                (look.island.emerging, emerged) = (look.island.folded, now)
                look.island.folded.toggle()
            } else if look.island.emerging, now - emerged > 1.4 { look.island.emerging = false }
            if look.island.fires != (nose?.fires ?? false) { look.island.fires.toggle() }
            unalerted = look.island.alert == nil ? unalerted + min(pass, 1 / 30) : 0
            let widens = unalerted < 0.18 // the alert fades before the notch narrows
            wing += ((widens ? 100 : 0) - wing) * (1 - exp(-pass / 0.09))
            if !widens, wing < 0.5 { wing = 0 }
            var wave = [SIMD2<Float>](repeating: .zero, count: nose?.on == true ? NotchFlight.points : 0)

            let meters = look.island.meters
            wild = SIMD2(look.island.twins, look.island.jolt.x) // before the lock
            var count = 0, head = Int32(0), texts: (loudness: Float, loudest: (hertz: Float, decibels: Float), needle: Float) = (-70, (0, -90), 0)
            meters.lock.withLock {
                // The sound comes in uneven portions; the picture glides behind it at an even pace.
                let goal = Double(meters.step) - 6
                shown += pass * SoundMeters.pace
                shown = abs(goal - shown) > 60 ? goal : min(shown + (goal - shown) * min(pass * 3, 1), Double(meters.step))
                let done = max(meters.step - SoundMeters.delay, 0)
                if copied == 0 || done < copied || done - copied >= SoundMeters.columns {
                    picture.replace(region: MTLRegionMake2D(0, 0, SoundMeters.columns, SoundMeters.rows), mipmapLevel: 0, withBytes: turned(meters.picture), bytesPerRow: 4 * SoundMeters.columns)
                    copied = max(done, 1)
                }
                while copied < done {
                    let column = copied % SoundMeters.columns
                    picture.replace(region: MTLRegionMake2D(column, 0, 1, SoundMeters.rows), mipmapLevel: 0, withBytes: meters.picture + column * SoundMeters.rows, bytesPerRow: 4)
                    copied += 1
                }
                let blocks = buffer.contents().bindMemory(to: Block.self, capacity: Self.capacity)
                head = build(blocks, &count, meters)
                texts = (meters.loudness, meters.loudest, meters.needle)
                if !wave.isEmpty, meters.rate > 0, meters.written > 4096 { meters.trace(2600, wide: wave.count) { wave[$0] = SIMD2($1, $2) } }
            }

            let pass0 = MTLRenderPassDescriptor()
            pass0.colorAttachments[0].texture = drawable.texture
            pass0.colorAttachments[0].loadAction = .clear
            pass0.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            pass0.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass0) else { return }
            var size = SIMD2(Float(screen.drawableSize.width), Float(screen.drawableSize.height))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            encoder.setFragmentBytes(&head, length: 4, index: 0)
            let heat = look.island.heat ?? Heat(-1)
            swing += (heat.swing - swing) * Float(min(pass * 5, 1))
            var burning = SIMD4(heat.hard, heat.over, swing, 0), jolt = look.island.jolt
            encoder.setFragmentBytes(&burning, length: 16, index: 1)
            encoder.setFragmentBytes(&jolt, length: 8, index: 2)
            encoder.setFragmentTexture(picture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            if let nose, nose.on {
                let notch = look.island.notch, tall = look.form == .slim ? notch.height : MetersView.height
                let wing = wing > 0 && look.island.folded ? min(max((look.island.drawn.x - notch.width) / 2, 0), 110) : wing
                nose.draw(encoder, SIMD2(Float(screen.frame.width), Float(bounds.height)), notch: SIMD3(Float(bounds.width / 2 - screen.frame.minX), Float(notch.width / 2 + wing), Float(notch.height)),
                          sides: SIMD2(Float(max(look.reach.left - wing, 0)), Float(max(look.reach.right - wing, 0))), tall: Float(tall), scale: Float(scale), wave)
            }
            encoder.endEncoding()
            CATransaction.begin()
            defer { CATransaction.commit() }
            follow(texts.loudness, texts.loudest, needle: texts.needle, now: now, moving: moving)
            if moving {
                commands.commit()
                commands.waitUntilScheduled()
                drawable.present()
            } else {
                commands.present(drawable)
                commands.commit()
            }
        }

        /// The measured columns stand upright in memory, a texture wants rows.
        private func turned(_ columns: UnsafeMutablePointer<UInt32>) -> [UInt32] {
            (0..<SoundMeters.rows).flatMap { row in (0..<SoundMeters.columns).map { columns[$0 * SoundMeters.rows + row] } }
        }

        /// The numbers and the needle.
        private func follow(_ loudness: Float, _ loudest: (hertz: Float, decibels: Float), needle value: Float, now: Double, moving: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if moving { place() }
            let seen = 1 - (nose?.cover ?? 0)
            for kind in Kind.allCases where scales[kind.rawValue].opacity != seen * fades[kind.rawValue] { scales[kind.rawValue].opacity = seen * fades[kind.rawValue] }
            badge.opacity = seen * fades[Kind.loudness.rawValue]
            note.opacity = seen * fades[Kind.spectrum.rawValue] * Float(min(max(((boxes[.spectrum]?.height ?? 0) - 40) / 20, 0), 1)) // no room in the slim strip
            // 0 VU is set to -9 dB, where loud modern tracks live.
            needle.transform = CATransform3DMakeRotation(-Self.angle(Double(value) / pow(10, -9.0 / 20)), 0, 0, 1)
            guard now - lastText > 0.1 else { return } // faster could not be read
            lastText = now
            let area = boxes[.loudness] ?? CGRect(x: 0, y: 5, width: 80, height: 100), low = area.height - 9, y = min(Self.height(of: loudness, in: area.height), low)
            badgeValue.string = loudness < -60 ? "—" : String(format: "%.1f", loudness)
            // The unit goes below the number, or above it near the bottom.
            badgeUnit.frame = CGRect(x: 0, y: y > area.height / 2 ? 21 : 0, width: 34, height: 10)
            badge.frame = CGRect(x: area.minX + 42, y: bounds.height - area.minY - y - 15.5, width: 34, height: 31)
            if loudest.decibels > -60 {
                note.string = (note.frame.width > 100 ? String(format: String(localized: "%.1fдБ "), loudest.decibels) : "") + String(format: String(localized: "%.1fГц "), loudest.hertz) + MetersView.note(loudest.hertz)
            } else {
                note.string = ""
            }
        }

        /// Everything that moves, as blocks of whole pixels. Returns the spectrogram's first column.
        private func build(_ blocks: UnsafeMutablePointer<Block>, _ count: inout Int, _ meters: SoundMeters) -> Int32 {
            let s = Float(scale), columns = SoundMeters.columns
            func add(_ x: Float, _ y: Float, _ width: Float, _ height: Float, _ color: UInt32) {
                guard count < Self.capacity else { return }
                blocks[count] = Block(x: x, y: y, width: width, height: height, color: color)
                count += 1
            }
            func area(_ kind: Kind) -> (x: Float, y: Float, w: Float, h: Float) {
                let a = (fades[kind.rawValue] > 0 ? boxes[kind] ?? .zero : .zero).offsetBy(dx: -screen.frame.minX, dy: 0)
                return ((Float(a.minX) * s).rounded(), (Float(a.minY) * s).rounded(), (Float(a.width) * s).rounded(), (Float(a.height) * s).rounded())
            }
            func fade(_ color: UInt32, _ kind: Kind) -> UInt32 {
                let f = fades[kind.rawValue]
                return f == 1 ? color : SoundMeters.pack(SIMD3(Float(color & 255), Float(color >> 8 & 255), Float(color >> 16 & 255)) * f)
            }
            let now = Int(shown), gain = meters.gain

            var a = area(.spectrogram)
            add(a.x, a.y, a.w, a.h, UInt32(fades[Kind.spectrogram.rawValue] * 255))
            let head = Int32((now - SoundMeters.delay - Int(a.w) + 4 * columns) % columns)

            a = area(.wave)
            for i in 0..<Int(a.w) {
                let index = now - Int(a.w) + i
                guard index >= 0 else { continue }
                let column = meters.wave[index % columns], top = (a.h / 2 * (1 - min(column.top * gain, 1))).rounded(), bottom = (a.h / 2 * (1 - max(column.bottom * gain, -1))).rounded()
                add(a.x + Float(i), a.y + top, 1, max(bottom - top, 1), fade(column.color, .wave))
            }

            a = area(.loudness)
            if fades[Kind.loudness.rawValue] > 0 {
                for (x, level) in zip([Float(23), 32], meters.levels) {
                    let zero = 6 * s, top = Float(Self.height(of: level, in: CGFloat(a.h / s))) * s
                    add(a.x + x * s, a.y + top, 7 * s, a.h - 4 * s - top, fade(Self.inkColor, .loudness))
                    if level > -0.3 { add(a.x + x * s, a.y + zero, 7 * s, 4 * s, fade(Self.redColor, .loudness)) }
                }
            }

            a = area(.stereo)
            if fades[Kind.stereo.rawValue] > 0 {
                let r = min(a.h, a.w / 2) - 3 * s, dot = max((1.3 * s).rounded(), 1)
                for i in 0..<min(1300, meters.written / 2) {
                    let at = meters.at(meters.written - 1 - i * 2), l = meters.left[at], right = meters.right[at]
                    let middle = abs(l + right) / 2 * gain, side = (right - l) / 2 * gain, size = min((middle * middle + side * side).squareRoot(), 1)
                    guard size > 0.012 else { continue }
                    // Most music is nearly mono; spread out, the fan shows its width.
                    let angle = atan2(side * 1.6, middle), far = r * pow(size, 0.8)
                    add((a.x + a.w / 2 + sin(angle) * far).rounded(), (a.y + a.h - s - cos(angle) * far).rounded(), dot, dot,
                        fade(SoundMeters.color(0.5 + 0.5 * size * (1 - Float(i) / 2600)), .stereo))
                }
            }

            a = area(.scope)
            if wild.x > 0, a.w > 0 { // the line's doubles, over and under it
                var line = [SIMD2<Float>](repeating: .zero, count: Int(a.w) + 1)
                meters.trace(2400, wide: Int(a.w)) { i, low, high in if line.indices.contains(i) { line[i] = SIMD2(low, high) } }
                for (side, color) in [(Float(1), SIMD3<Float>(255, 30, 150)), (-1, [170, 255, 20])] {
                    let color = fade(SoundMeters.pack(color * wild.x), .scope)
                    for (i, ends) in SoundMeters.double(line, side, wild.y).enumerated() where Float(i) < a.w - s {
                        let top = (a.h * (0.5 - 0.47 * ends.y)).rounded(), bottom = (a.h * (0.5 - 0.47 * ends.x)).rounded()
                        add(a.x + Float(i), a.y + top, s, max(bottom - top, s), color)
                    }
                }
            }
            meters.trace(2400, wide: Int(a.w)) { i, low, high in
                let top = (a.h * (0.5 - 0.47 * high)).rounded(), bottom = (a.h * (0.5 - 0.47 * low)).rounded()
                add(a.x + Float(i), a.y + top, min(s, a.w - Float(i)), max(bottom - top, s), fade(Self.inkColor, .scope))
            }

            a = area(.spectrum)
            if meters.rate > 0, a.w > 0 {
                curve(meters.peaks, a, meters.rate, gain, fade(Self.dimColor, .spectrum), add)
                curve(meters.spectrum, a, meters.rate, gain, fade(Self.inkColor, .spectrum), add)
            }
            return head
        }

        private func curve(_ values: UnsafeMutablePointer<Float>, _ a: (x: Float, y: Float, w: Float, h: Float), _ rate: Float, _ gain: Float, _ color: UInt32, _ add: (Float, Float, Float, Float, UInt32) -> Void) {
            let size = Float(SoundMeters.size), growth = pow(SoundMeters.high / SoundMeters.low, 1 / a.w), end = SoundMeters.size / 2 - 1
            var bin = SoundMeters.low * size / rate, before: Float = -1
            for i in 0..<Int(a.w) {
                let next = bin * growth, k = min(max(Int(bin), 1), end - 1), last = min(Int(next), end)
                // Between two values in the bass, the range of many in the treble.
                var low = values[k] + (values[k + 1] - values[k]) * min(max(bin - Float(k), 0), 1), high = low
                if last > k { for j in k + 1...last { (low, high) = (min(low, values[j]), max(high, values[j])) } }
                func height(_ value: Float) -> Float { a.y + (a.h - (a.h - 8) * MetersView.share(of: value, at: bin * rate / size, gain)).rounded() }
                var top = height(high), bottom = height(low)
                let ending = (top + bottom) / 2
                if before >= 0 { (top, bottom) = (min(top, before), max(bottom, before)) }
                add(a.x + Float(i), top, min(2, a.w - Float(i)), max(bottom - top, 2), color)
                (before, bin) = (ending, next)
            }
        }
    }

    func makeNSView(context: Context) -> Strip { Strip(self) }
    func updateNSView(_ view: Strip, context: Context) { view.look = self }
    /// The strip leaves the window at once instead of drawing on while SwiftUI lets go of it.
    static func dismantleNSView(_ view: Strip, coordinator: ()) { view.removeFromSuperview() }
}

extension SoundMeters {
    static let pitches = 64
    /// The loudness of each pitch, from 32 Hz on, seven to an octave. Call it under `lock`.
    func pitches() -> [Float] {
        var bands = [Float](repeating: 0, count: Self.pitches)
        let bin = rate / Float(Self.size)
        for i in 0..<Self.pitches {
            let from = 32 * pow(2, Float(i) / 7), a = max(Int(from / bin), 1), b = max(Int(from * pow(2, 1 / 7) / bin), a)
            guard b < Self.size / 2 else { break }
            let value = (a...b).reduce(Float(0)) { max($0, spectrum[$1]) }
            bands[i] = max(MetersView.share(of: value, at: from, gain) - 0.4, 0) / 0.6
        }
        return bands
    }
}
