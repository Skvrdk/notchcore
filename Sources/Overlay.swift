import MetalKit
import SwiftUI

/// What the toys over the windows share: the frames, the beats, the colors of the cover, the island and the free part of the screen.
class Overlay: NSView {
    struct Scene {
        let island: Island
        let cover: NSImage?
        var live: Bool
        init(_ island: Island, still: Bool) { (self.island, cover, live) = (island, island.artwork, island.sounding && island.showsMusic && !island.fullScreen && !still) }
    }

    /// A picture somewhere over the screen, no bigger than it has to be.
    final class Pane {
        let glass = CAMetalLayer()
        private(set) var low = SIMD2<Float>.zero, high = SIMD2<Float>.zero
        var size: SIMD2<Float> { high - low }
        init() {
            (glass.device, glass.pixelFormat, glass.isOpaque) = (MetersView.gpu, .bgra8Unorm, false)
            glass.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            glass.presentsWithTransaction = true // the picture and its place change together
        }

        /// A new size means new memory, so unless it is `exact` it has some to spare and changes seldom.
        func fit(_ low: SIMD2<Float>, _ high: SIMD2<Float>, exact: Bool, _ scale: CGFloat) -> CAMetalDrawable? {
            let slack = size - (high - low)
            if exact { (self.low, self.high) = (low, high) } else if glass.isHidden || any(low .< self.low) || any(high .> self.high) || slack.max() > 260 {
                (self.low, self.high) = ((low / 64).rounded(.down) * 64 - 32, (high / 64).rounded(.up) * 64 + 32)
            }
            let dots = CGSize(width: CGFloat(size.x) * scale, height: CGFloat(size.y) * scale)
            if glass.contentsScale != scale || glass.drawableSize != dots { (glass.contentsScale, glass.drawableSize) = (scale, dots) }
            return glass.nextDrawable()
        }

        func lay(on view: NSView) {
            if glass.superlayer == nil { view.layer?.addSublayer(glass) }
            glass.isHidden = false
            glass.frame = CGRect(x: CGFloat(low.x), y: view.bounds.height - CGFloat(high.y), width: CGFloat(size.x), height: CGFloat(size.y))
        }
    }

    private var link: CADisplayLink?, watching = false
    private(set) var last = 0.0
    /// The loudest beat lately, how many kicks there were, and whether one has just come.
    private var loud: Float = 0
    private(set) var kicks = 0
    var kicked = false
    /// The strip a frame ago: while it closes the toys stay a frame ahead, or they would show under it and beside it.
    private var was = SIMD3<Double>.zero
    private(set) var bass: Float = 0, middle: Float = 0, treble: Float = 0
    private var peak: Float = 0.3
    private(set) var colors: [SIMD3<Float>]
    var look: Scene { didSet { wake() } }

    init(_ look: Scene) {
        self.look = look
        colors = Self.colors(look.island.tones(), look.island.dye.lead)
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }

    /// Its own ones out of the palette that all share, and where in it the wallpaper's line is.
    class func colors(_ tones: [SIMD3<Float>], _ lead: Float) -> [SIMD3<Float>] { [] }
    func hit(_ force: Float, kick: Bool) {}
    func frame(_ pass: Float, _ screen: NSScreen, _ display: CGRect) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return watch(false) }
        look.island.toys.add(self)
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = .init(minimum: 60, maximum: 60, preferred: 60)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        wake()
    }

    private func watch(_ on: Bool) {
        guard on != watching else { return }
        watching = on
        look.island.meters.watch(on)
    }

    private func wake() {
        guard look.live, let link, link.isPaused else { return }
        watch(true)
        last = 0
        link.isPaused = false
    }

    /// Nothing is left to draw.
    func rest() {
        link?.isPaused = true
        watch(false)
    }

    func beat(_ force: Float) {
        guard link?.isPaused == false else { return }
        loud = max(force, loud * 0.96)
        let kick = force > loud * 0.6 // claps and hats only shake them
        hit(force, kick: kick)
        if kick { (kicks, kicked) = (kicks + 1, true) }
    }

    var pointer: SIMD2<Float> {
        guard let all = window?.frame else { return .zero }
        return SIMD2(Float(NSEvent.mouseLocation.x - all.minX), Float(all.maxY - NSEvent.mouseLocation.y))
    }

    private var visible = CGRect.zero, whole = CGRect.zero, asked = 0.0
    /// The screen without the menu bar, the Dock and the frame: the toys never cover them.
    func free(_ screen: NSScreen) -> Plate {
        // The system is slow to answer this one, and the Dock seldom changes: four times a second are enough.
        if last - asked > 0.25 || last < asked || screen.frame != whole { (visible, whole, asked) = (screen.visibleFrame, screen.frame, last) }
        let free = visible, all = whole, edge = look.island.frame
        return Plate(low: SIMD2(Float(max(free.minX - all.minX, edge)), Float(look.island.notch.height)), high: SIMD2(Float(min(free.maxX - all.minX, all.width - edge)), Float(all.height - max(free.minY - all.minY, edge))))
    }

    /// The island with its strip, as it is drawn right now.
    func strip() -> Plate {
        let island = look.island, now = island.drawn, middle = bounds.midX + now.z, drawn = now + simd_min(now - was, .zero)
        was = now
        return Plate(id: -1, low: SIMD2(Float(middle - drawn.x / 2), -400), high: SIMD2(Float(middle + drawn.x / 2), Float(drawn.y + (island.pill ? 6 : 0))), round: Float(island.corner))
    }
    /// The flat part of its lower edge.
    static func flat(_ island: Plate) -> ClosedRange<Float> {
        let middle = (island.low.x + island.high.x) / 2, aside = min(island.round + 26, middle - island.low.x)
        return island.low.x + aside...max(island.high.x - aside, island.low.x + aside)
    }

    func listen(_ pass: Float) {
        var goal = SIMD3<Float>.zero
        if look.live {
            let meters = look.island.meters
            meters.lock.withLock {
                guard meters.rate > 0, meters.written > 4096 else { return }
                let bin = meters.rate / Float(SoundMeters.size)
                func loud(_ from: Float, _ to: Float) -> Float {
                    let best = (max(Int(from / bin), 1)...Int(to / bin)).max { meters.spectrum[$0] < meters.spectrum[$1] }!
                    return max(MetersView.share(of: meters.spectrum[best], at: Float(best) * bin, meters.gain) - 0.4, 0) / 0.6
                }
                goal = SIMD3(loud(35, 140), loud(350, 2200), loud(4000, 12000))
            }
        }
        peak = max(peak * exp(-pass / 4), goal.max(), 0.3)
        goal /= peak
        func ease(_ value: inout Float, _ goal: Float) { value += (goal * goal - value) * (1 - exp(-pass / (goal * goal > value ? 0.025 : 0.14))) }
        ease(&bass, goal.x)
        ease(&middle, goal.y)
        ease(&treble, goal.z)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let window, let screen = window.screen else { return }
        let pass = last == 0 ? 1 / 60 : Float(min(link.targetTimestamp - last, 0.05))
        last = link.targetTimestamp
        let all = window.frame, main = NSScreen.screens[0].frame
        colors = Self.colors(look.island.tones(), look.island.dye.lead)
        frame(pass, screen, CGRect(x: all.minX, y: main.maxY - all.maxY, width: all.width, height: all.height))
    }
}
