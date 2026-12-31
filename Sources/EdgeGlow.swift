import SwiftUI

/// A click-through window over the whole screen.
func edgePanel(level: NSWindow.Level, _ content: some View) -> NSPanel {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = level
    panel.ignoresMouseEvents = true
    // Never over full-screen apps: it would distract from a film.
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    panel.contentView = NSHostingView(rootView: content)
    return panel
}

/// Light that runs along the edges of the screen and around the island.
struct EdgeGlow: View {
    let island: Island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = island.revision
        // shortcut: the pill hangs below the edge, so there the light just passes above it.
        Ring(island: island, bay: island.pill ? .zero : island.size, shift: island.shift, flare: max(6, island.flare), corner: island.corner,
             shape: reduceMotion ? "smooth" : UserDefaults.standard.string(forKey: "glowShape") ?? "smooth",
             colors: glowColors(style: UserDefaults.standard.string(forKey: "glowStyle"), own: UserDefaults.standard.string(forKey: "glowColors")),
             lap: reduceMotion ? nil : number("glowSpeed"), width: number("glowWidth"),
             force: setting("glowMusic") && !reduceMotion ? number("glowForce") : 0)
            // The island's own animation, so the light stays on its outline while it moves.
            .animation(island.motion(reduced: reduceMotion), value: island.size)
            .animation(island.motion(reduced: reduceMotion), value: island.shift)
            .ignoresSafeArea()
    }
}

/// SwiftUI hands the layers the in-between sizes, frame by frame, while the island moves.
private struct Ring: View, Animatable {
    let island: Island
    var bay: CGSize, shift: CGFloat, flare: CGFloat, corner: CGFloat
    let shape: String, colors: [NSColor], lap: Double?, width: CGFloat, force: Double

    var animatableData: AnimatablePair<CGSize.AnimatableData, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(bay.animatableData, .init(shift, .init(flare, corner))) }
        set { (bay.animatableData, shift, flare, corner) = (newValue.first, newValue.second.first, newValue.second.second.first, newValue.second.second.second) }
    }

    var body: some View {
        if let kind = EdgeLook(rawValue: shape), FireLayers.pipeline != nil {
            FireLayers(island: island, kind: kind, bay: bay, shift: shift, corner: corner, colors: colors, lap: lap ?? 8, width: width, force: force)
        } else {
            GlowLayers(island: island, bay: bay, shift: shift, flare: flare, corner: corner, colors: colors, lap: lap, width: width, force: force)
        }
    }
}

/// The colors around the circle. The first one comes again at the end, so the circle has no seam.
func glowColors(style: String?, own: String?) -> [NSColor] {
    switch style {
    case "gradient":
        return [.systemBlue, .systemPurple, .systemPink, .systemOrange, .systemPink, .systemPurple, .systemBlue]
    case "fire":
        return [.systemRed, .systemOrange, .systemYellow, .systemOrange, .systemRed, .systemOrange, .systemRed]
    case "own":
        let colors = colorList(own ?? "")
        guard let first = colors.first else { return glowColors(style: "gradient", own: nil) }
        // A single color would stand still, so it fades out on the far side and runs as one light.
        return colors.count == 1 ? [first, first.withAlphaComponent(0), first] : colors + [first]
    default:
        return (0...12).map { NSColor(hue: Double($0 % 12) / 12, saturation: 0.95, brightness: 1, alpha: 1) }
    }
}

/// Colors are kept in the settings as "0A84FF BF5AF2".
func colorList(_ text: String) -> [NSColor] {
    text.split(separator: " ").compactMap { UInt32($0, radix: 16) }.map {
        NSColor(srgbRed: Double($0 >> 16 & 255) / 255, green: Double($0 >> 8 & 255) / 255, blue: Double($0 & 255) / 255, alpha: 1)
    }
}

func colorText(_ colors: [NSColor]) -> String {
    colors.compactMap { $0.usingColorSpace(.sRGB) }.map { color in
        [color.redComponent, color.greenComponent, color.blueComponent]
            .map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }.joined(separator: " ")
}

/// The parts of the screen the light can reach, from the top left. The last one holds the island.
/// Strips instead of one layer over the whole screen: that one kept the GPU half busy.
/// `widest` is the widest the island gets.
func lightStrips(in screen: CGSize, depth: CGFloat, bay: CGFloat, widest: CGFloat) -> [CGRect] {
    // The strips next to the island keep at least a point: a layer cannot be drawn without any.
    let w = screen.width, h = screen.height, side = max((w - max(640, widest + 2 * depth)) / 2, depth + 1).rounded(.down)
    return [CGRect(x: 0, y: 0, width: depth, height: h), CGRect(x: w - depth, y: 0, width: depth, height: h),
            CGRect(x: depth, y: h - depth, width: w - 2 * depth, height: depth),
            CGRect(x: depth, y: 0, width: side - depth, height: depth), CGRect(x: w - side, y: 0, width: side - depth, height: depth),
            CGRect(x: side, y: 0, width: w - 2 * side, height: (bay + depth).rounded(.up))]
}

/// Everything the light comes from: the frame around the screen, its rounded corners and the island.
/// The origin is at the top left; `curve` is the screen's top left corner.
func lightSource(in screen: CGSize, curve: CGPath?, bay: CGSize, shift: CGFloat = 0, flare: CGFloat, corner: CGFloat) -> CGPath {
    let w = screen.width, h = screen.height, rim: CGFloat = 100
    let path = CGMutablePath()
    path.addRects([CGRect(x: -rim, y: -rim, width: w + 2 * rim, height: rim), CGRect(x: -rim, y: h, width: w + 2 * rim, height: rim),
                   CGRect(x: -rim, y: 0, width: rim, height: h), CGRect(x: w, y: 0, width: rim, height: h)])
    if let curve {
        path.addPath(curve)
        path.addPath(curve, transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0))
    }
    if bay.width > 0 {
        path.addPath(NotchShape(top: flare, bottom: corner).path(in: CGRect(x: (w - bay.width) / 2 + shift, y: 0, width: bay.width, height: bay.height)).cgPath)
    }
    return path
}

extension NSScreen {
    /// The display's real top left corner, as a closed shape. Nil for square corners.
    var cornerCurve: CGPath? {
        // shortcut: private API. Without it the corners count as square, and the bezel hides a bit of the light.
        let name = NSSelectorFromString("bezelPath")
        guard responds(to: name), let bezel = perform(name)?.takeUnretainedValue() as? NSBezierPath, bezel.elementCount > 2 else { return nil }
        let box = bezel.bounds, path = CGMutablePath()
        for index in 0..<bezel.elementCount {
            var points = [NSPoint](repeating: .zero, count: 3)
            let kind = bezel.element(at: index, associatedPoints: &points)
            let p = points.map { CGPoint(x: $0.x - box.minX, y: box.maxY - $0.y) }
            if index == 0 {
                path.move(to: p[0])
            } else if kind == .cubicCurveTo {
                path.addCurve(to: p[2], control1: p[0], control2: p[1])
            } else {
                break
            }
        }
        // It starts on the left edge and must have reached the top one.
        guard path.currentPoint.x > 1, path.currentPoint.x < 100, path.currentPoint.y < 1 else { return nil }
        path.addLine(to: .zero)
        path.closeSubpath()
        return path
    }
}

private struct GlowLayers: NSViewRepresentable {
    let island: Island
    let bay: CGSize, shift: CGFloat, flare: CGFloat, corner: CGFloat, colors: [NSColor], lap: Double?, width: CGFloat
    /// How strongly the light jumps to music, from 0 (not at all) to 1.
    let force: Double

    /// How far the light reaches at the top of a jump.
    var reach: CGFloat { force > 0 ? max(width, min(width * (1 + 5 * force), 20 + 110 * force)) : width }

    /// Core Animation turns the colors outside the app; masks leave only the edge of them.
    final class Glow: NSView {
        private final class Strip: CALayer {
            let stretch = CALayer(), colors = CAGradientLayer(), edge = CALayer()
            /// The same edge drawn wider. A jump only fades it in and out, so nothing is redrawn to the beat.
            let wide = CALayer()

            override init() {
                super.init()
                colors.type = .conic
                colors.startPoint = CGPoint(x: 0.5, y: 0.5)
                colors.endPoint = CGPoint(x: 0.5, y: 0)
                stretch.addSublayer(colors)
                addSublayer(stretch)
                mask = edge
                wide.opacity = 0
                edge.addSublayer(wide)
                masksToBounds = true
            }
            override init(layer: Any) { super.init(layer: layer) }
            required init?(coder: NSCoder) { nil }
        }

        /// The last one holds the island and is the only one redrawn while the island moves.
        private let strips = (0..<6).map { _ in Strip() }
        private var drawnSize = CGSize.zero, widest: CGFloat = 0
        private var curve: CGPath?
        var look: GlowLayers { didSet { apply(old: oldValue) } }

        init(_ look: GlowLayers) {
            self.look = look
            super.init(frame: .zero)
            wantsLayer = true
            strips.forEach { layer?.addSublayer($0) }
        }
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            if drawnSize != bounds.size { apply(old: nil) }
        }

        private func apply(old: GlowLayers?) {
            guard bounds.width > 640 else { return }
            drawnSize = bounds.size
            if old == nil { curve = window?.screen?.cornerCurve }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            if old == nil || old?.width != look.width || old?.force != look.force || widest != look.island.widest {
                widest = look.island.widest
                strips.indices.forEach(draw)
            } else if old?.bay != look.bay || old?.shift != look.shift || old?.flare != look.flare || old?.corner != look.corner {
                draw(strips.count - 1)
            }
            if old == nil || old?.colors != look.colors {
                strips.forEach { $0.colors.colors = look.colors.map(\.cgColor) }
            }
            if old == nil || old?.lap != look.lap {
                let angle = strips[0].colors.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double ?? 0
                strips.forEach { $0.colors.removeAnimation(forKey: "run") }
                guard let lap = look.lap else { return }
                let run = CABasicAnimation(keyPath: "transform.rotation.z")
                (run.fromValue, run.toValue) = (angle, angle - 2 * .pi)
                run.duration = max(lap, 1)
                run.repeatCount = .infinity
                run.isRemovedOnCompletion = false
                run.preferredFrameRateRange = .init(minimum: 24, maximum: 30, preferred: 30) // enough for a soft gradient, at half the cost
                run.beginTime = CACurrentMediaTime() // one clock, so the strips join without a seam
                strips.forEach { $0.colors.add(run, forKey: "run") }
            }
        }

        func jump(_ strength: Float) {
            guard look.force > 0 else { return }
            let now = strips[0].wide.presentation()?.opacity ?? 0
            let jump = CAKeyframeAnimation(keyPath: "opacity")
            jump.values = [now, max(min(strength * Float(0.5 + look.force), 1), now), 0]
            jump.keyTimes = [0, 0.12, 1]
            jump.timingFunctions = [.init(name: .easeOut), .init(name: .easeOut)]
            jump.duration = 0.5
            strips.forEach { $0.wide.add(jump, forKey: "jump") }
        }

        private func draw(_ index: Int) {
            let w = bounds.width, h = bounds.height
            let area = lightStrips(in: bounds.size, depth: (look.reach * 1.4).rounded(.up), bay: look.bay.height, widest: look.island.widest)[index] // the blur has faded out by then
            let strip = strips[index]
            strip.frame = CGRect(x: area.minX, y: h - area.maxY, width: area.width, height: area.height)
            strip.edge.frame = strip.bounds
            strip.edge.contents = mask(area, width: look.width)
            strip.wide.frame = strip.bounds
            strip.wide.contents = look.force > 0 ? mask(area, width: look.reach, scale: 0.5) : nil // so wide a blur has no detail to lose
            // Turning a square and stretching it to the screen keeps the light's speed more even along the edges.
            strip.colors.bounds = CGRect(x: 0, y: 0, width: h * 1.5, height: h * 1.5)
            strip.stretch.position = CGPoint(x: w / 2 - strip.frame.minX, y: h / 2 - strip.frame.minY)
            strip.stretch.transform = CATransform3DMakeScale(w / h, 1, 1)
        }

        /// All of it is blur, so Retina detail would only cost time.
        private func mask(_ area: CGRect, width: CGFloat, scale: CGFloat = 1) -> CGImage? {
            // The display's own color space: Core Animation would otherwise convert the mask on every frame of a move.
            guard let context = CGContext(data: nil, width: Int((area.width * scale).rounded(.up)), height: Int((area.height * scale).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: window?.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.translateBy(x: 0, y: CGFloat(context.height))
            context.scaleBy(x: CGFloat(context.width) / area.width, y: -CGFloat(context.height) / area.height)
            context.translateBy(x: -area.minX, y: -area.minY)
            let source = lightSource(in: bounds.size, curve: curve, bay: look.bay, shift: look.shift, flare: look.flare, corner: look.corner)
            // A real blur keeps the light round where two edges meet; the second, narrow one keeps the edge itself bright.
            context.setFillColor(.white)
            for blur in [width, 5] {
                context.setShadow(offset: .zero, blur: blur * scale, color: .white)
                context.addPath(source)
                context.fillPath()
            }
            return context.makeImage()
        }
    }

    func makeNSView(context: Context) -> Glow {
        let view = Glow(self)
        island.beat = { [weak view] in view?.jump($0) }
        return view
    }
    func updateNSView(_ view: Glow, context: Context) { view.look = self }
}
