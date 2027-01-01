import CoreAudio
import ImageIO
import SwiftUI

enum IslandAlert: Equatable {
    case volume(Float)
    case brightness(Float)
    case battery(Battery)
    case device(OutputDevice, charge: Int?)
}

enum Page { case music, calendar }

/// On the hardest tracks the effects break for a moment, and others that are switched off come through.
struct Breach: Equatable {
    var toys: [Toy], frame: FrameLook?

    /// What can come through, by the names the setting keeps.
    static let walls = [("wave", String(localized: "Волна на сетке")), ("figure", String(localized: "Фигуры из стерео"))]
    static let parts: [(title: String, names: [(name: String, title: String)])] = [
        ("Игрушки", Toy.allCases.map { ($0.rawValue, $0.title) }), ("Рамка", FrameLook.allCases.map { ("frame." + $0.rawValue, $0.title) }), ("Обои", walls.map { ("wall." + $0.0, $0.1) }),
    ]
    /// The other toys are for those who ask.
    static let usual = parts.flatMap(\.names).map(\.name).filter { $0 == "bolts" || $0.hasPrefix("frame.") || $0 == "wall.wave" || $0 == "wall.figure" }.joined(separator: ",")

    /// The wallpaper out of the chosen `parts` that shows through under the one that is on: another with each track.
    static func wall(under wall: String, parts: String, track: Int) -> String? {
        let names = parts.split(separator: ","), all = walls.map(\.0).filter { $0 != wall && names.contains("wall." + $0) }
        return all.isEmpty ? nil : all[track % all.count]
    }

    /// At most two toys and a frame out of the chosen `parts` that are not on already; nil when there are none.
    static func new(on: [Toy], frame: FrameLook, parts: String) -> Breach? {
        let names = Set(parts.split(separator: ",").map(String.init))
        let new = Breach(toys: Array(Toy.allCases.filter { !on.contains($0) && names.contains($0.rawValue) }.shuffled().prefix(2)),
                         frame: FrameLook.allCases.filter { $0 != frame && names.contains("frame." + $0.rawValue) }.randomElement())
        return new == Breach(toys: [], frame: nil) ? nil : new
    }
}

@Observable final class Island {
    var notch = CGSize(width: 185, height: 32)
    /// Detached from the screen edge, for displays without a notch.
    var pill = false
    /// A full-screen app is showing on the island's display.
    var fullScreen = false
    var track: Track?
    var artwork: NSImage?
    /// The words of the track with their times, for the wallpaper.
    var lyrics: [LyricLine] = []
    var battery = Battery.current()
    var weather: Weather?
    var events: [CalendarEvent] = []
    var nextEvent: CalendarEvent?
    var now = Date.now
    var expanded = false
    var page = Page.music
    var alert: IslandAlert?
    /// The new track's name, shown under the closed island for a moment.
    var peeking = false
    /// Counts key presses beyond the end of a level; each one nudges the island.
    var bumps = 0
    /// Free space in the menu bar to the left and to the right of the notch.
    var free = (left: CGFloat(0), right: CGFloat(0))
    /// The strip is folded into the notch while the wallpaper flies.
    var folded = false
    /// It comes out of the notch again after the flight, slower than at any other time.
    var emerging = false
    /// It fires over the wallpaper from there.
    var fires = false
    private var tucked: Bool { folded && showsMeters && !expanded }
    /// A window lies under the strip of meters.
    var covered = false
    /// How many tracks there have been: the frame can change its look with each.
    var tracks = 0
    /// Counts the tracks whose sound was heard to begin; the name may come later.
    var calls = 0
    /// A window reaches the left, right or bottom edge of the screen.
    var edged = false
    /// Like `isPlaying`, but short pauses between tracks do not count, so the strip does not blink.
    var sounding = false
    /// Position under the finger while the user drags the track bar.
    var scrub: Double?
    /// Settings live in UserDefaults, which views do not observe: raising this redraws the island after a change.
    var revision = 0
    @ObservationIgnored var send: (NowPlaying.Command) -> Void = { _ in }
    @ObservationIgnored var sendSeek: (Double) -> Void = { _ in }
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var followSound: ([Float]?) -> Void = { _ in }
    @ObservationIgnored var beat: (Float) -> Void = { _ in }
    /// The same beat for the frame.
    @ObservationIgnored var hit: (Float) -> Void = { _ in }
    /// The same for the wallpaper.
    @ObservationIgnored var pulse: (Float) -> Void = { _ in }
    /// The same shortly before a beat that is foreseen, for the flight.
    @ObservationIgnored var foresee: (Float) -> Void = { _ in }
    /// How much later than the player says the song is heard.
    @ObservationIgnored var late = 0.0
    /// And for the drop.
    @ObservationIgnored let toys = NSHashTable<Overlay>.weakObjects()
    @ObservationIgnored var levels: ([Float]?) -> Void = { _ in }
    @ObservationIgnored let meters = SoundMeters()
    /// The wallpaper's flight, for the strip.
    @ObservationIgnored var flight: NotchFlight.Signal?
    /// How hard the music is, in steps, or nil while the colors do not depend on it. It locks the meters, so never ask for it, `fury` or `jolt` under their lock.
    var heat: Heat? { setting("acid") ? Heat((meters.lock.withLock { meters.hardness } * 32).rounded() / 32, force: Float(number("acidForce")), swing: last.swing) : nil }
    @ObservationIgnored let dye = Dye()
    @ObservationIgnored private let plain = Dye()
    /// The palette of the cover for this frame, or the strip's own one.
    func tones(covered: Bool = true) -> [SIMD3<Float>] { covered ? dye.now(artwork, meters) { heat } : plain.now(nil, nil) { heat } }
    @ObservationIgnored private var last = (swing: Float(1), loudest: Float(0), kicked: 0.0, kicks: 0, broke: 0.0)
    private(set) var breach: Breach?
    /// Claps and hats do not count.
    func kick(_ force: Float) {
        last.loudest = max(force, last.loudest * 0.96)
        if force > last.loudest * 0.6 { (last.swing, last.kicked, last.kicks) = (-last.swing, CACurrentMediaTime(), last.kicks + 1) } else { return }
        guard breach == nil, setting("acidBreak"), peak, last.kicked - last.broke > number("acidPause"), Bool.random() else { return }
        smash()
    }
    func smash() {
        let defaults = UserDefaults.standard
        last.broke = CACurrentMediaTime()
        breach = .new(on: Toy.chosen(defaults.string(forKey: "toy"), turns: setting("toyTurns"), track: tracks), frame: .chosen(defaults.string(forKey: "frameLook"), track: tracks), parts: defaults.string(forKey: "acidParts") ?? "")
        guard breach != nil else { return }
        Timer.scheduledTimer(withTimeInterval: number("acidLasts") * .random(in: 0.7...1.3), repeats: false) { [weak self] _ in
            self?.last.broke = CACurrentMediaTime()
            self?.breach = nil
        }
    }
    /// How wild the effects of a hard track are right now, from 0 to 1.
    var fury: Float { setting("acidEffects") ? heat?.over ?? 0 : 0 }
    /// As hard as the setting asks for the wildest effects.
    var peak: Bool { crack == 1 }
    /// How near that is: from 0 at ten percent below it to 1.
    var crack: Float { heat.map { min(max(($0.hard - Float(number("acidFrom"))) * 10 + 1.1, 0), 1) } ?? 0 }
    /// How much lightning there is, from 0 where the setting lets it begin to 1; nil below that.
    var strikes: Float? {
        guard let hard = heat?.hard else { return nil }
        return Self.strikes(hard, from: Float(number("acidBolts")))
    }
    static func strikes(_ hard: Float, from: Float) -> Float? { hard < from - 0.01 ? nil : min(max((hard - from) / max(0.9 - from, 0.05), 0), 1) }
    /// How bright the doubles of the oscilloscope's lines are.
    var twins: Float { setting("acidTwins") ? heat?.over ?? 0 : 0 }
    /// The picture loses its sync with a kick and catches it again: how badly, and a number that changes twenty times a second.
    var jolt: SIMD2<Float> {
        let now = CACurrentMediaTime(), age = min(now - last.kicked, now - last.broke), force = age < 0.4 ? fury * Float(exp(-age * 9)) : 0
        return SIMD2(force > 0.03 ? force : 0, Float((last.kicks * 8 + Int(min(age, 0.4) / 0.05)) % 4096))
    }
    /// Half-way through a movement too: the width, the height and the shift of the island as drawn right now.
    @ObservationIgnored var drawn = SIMD3<Double>.zero
    @ObservationIgnored var outputs: () -> [OutputDevice] = { [] }
    @ObservationIgnored var currentOutput: () -> AudioObjectID = { 0 }
    @ObservationIgnored var selectOutput: (AudioObjectID) -> Void = { _ in }
    /// Spotify announces the link to its current track; other players do not.
    @ObservationIgnored var spotifyTrack: (name: String, id: String)?
    @ObservationIgnored private var alertTimer: Timer?
    @ObservationIgnored private var coverTimer: Timer?
    @ObservationIgnored private var peekTimer: Timer?
    @ObservationIgnored private var soundTimer: Timer?

    var showsMusic: Bool { _ = revision; return track?.isPlaying == true && setting("music") && !(fullScreen && setting("musicHidesInFullscreen")) }

    /// The island is a strip of meters for as long as music plays.
    var showsMeters: Bool { _ = revision; return metersOn && sounding && track != nil && !(fullScreen && setting("musicHidesInFullscreen")) }
    private var metersOn: Bool { setting("meters") && setting("music") && MetersView.pipeline != nil }
    var widest: CGFloat { metersOn ? notch.width + 2 * MetersView.limit : player.width }
    /// The open island with the player.
    var player: CGSize { CGSize(width: max(400, notch.width + 160), height: notch.height + 124) }

    /// Width of each side of the closed island, next to the camera.
    var wing: CGFloat {
        if alert != nil { return 100 }
        if nextEvent != nil { return 62 }
        return showsMusic ? notch.height + 6 : 0
    }

    var size: CGSize {
        if tucked { return CGSize(width: notch.width + (alert == nil ? 0 : 200), height: notch.height) } // an alert only widens the notch
        if showsMeters { return CGSize(width: sides.left + notch.width + sides.right, height: expanded ? player.height : stripHeight + (showsPeek ? 20 : 0)) }
        if expanded { return player }
        return CGSize(width: notch.width + 2 * wing, height: notch.height + (showsPeek ? 22 : 0))
    }

    /// Over a window the strip stays inside the menu bar, so it hides nothing. The open player takes the full height anyway.
    var slim: Bool { covered && !expanded }
    var form: MetersView.Form { expanded ? .open(beside: (player.width - notch.width) / 2, height: player.height) : covered ? .slim : .full }
    /// How deep the frame around the screen is.
    var frame: CGFloat { showsMeters && setting("meterFrame") && FrameLayers.pipeline != nil ? edged ? FrameLayers.thin : FrameLayers.deep : 0 }
    var stripHeight: CGFloat { slim ? notch.height : MetersView.height }
    /// How far the meters go to the left and to the right of the notch.
    var reach: (left: CGFloat, right: CGFloat) { MetersView.reach(left: free.left, right: free.right, form) }
    /// The same for the whole island: what it shows next to the camera may need more than the meters take.
    private var sides: (left: CGFloat, right: CGFloat) {
        let least = cleared
        return (max(reach.left, least.left), max(reach.right, least.right))
    }
    /// The space next to the notch that belongs to something else than the meters.
    var cleared: (left: CGFloat, right: CGFloat) {
        let both = expanded ? (player.width - notch.width) / 2 : alert != nil ? 100 : 0
        return (both, max(both, nextEvent != nil ? 62 : 0))
    }
    /// From the screen's middle to the island's middle.
    var shift: CGFloat { showsMeters && !tucked ? (sides.right - sides.left) / 2 : 0 }

    func fit(left: CGFloat, right: CGFloat, covered: Bool, edged: Bool) {
        // Shrinks at once, but does not grow for a few points: the clock alone changes its width all the time.
        let left = left < free.left || left > free.left + 10 ? left : free.left
        let right = right < free.right || right > free.right + 10 ? right : free.right
        if (left, right) != free { free = (left, right) }
        if covered != self.covered { self.covered = covered }
        if edged != self.edged { self.edged = edged }
    }

    /// Tells the meters what they hear, so that they know it the next time.
    func follow() {
        let on = setting("wallpaper") && setting("acid") && setting("acidBrake") && setting("acidMemory") && track?.podcast != true
        meters.follow(on ? track.map { $0.title + "\n" + $0.artist } : nil, at: track?.position(at: .now) ?? 0, plays: track?.isPlaying == true)
    }

    var showsPeek: Bool { peeking && alert == nil && showsMusic && !(folded && showsMeters) }

    var trackLink: URL? {
        guard let track, let spotifyTrack, spotifyTrack.name == track.title else { return nil }
        return URL(string: "https://open.spotify.com/track/" + spotifyTrack.id)
    }

    func show(_ alert: IslandAlert) {
        self.alert = alert
        alertTimer?.invalidate()
        alertTimer = Timer.scheduledTimer(withTimeInterval: number("alertDuration"), repeats: false) { [weak self] _ in self?.alert = nil }
    }

    /// A key press. At the end of the scale the level no longer changes, so the island itself reacts.
    func showLevel(_ new: IslandAlert) {
        if alert == new { bumps += 1 }
        show(new)
    }

    func open() {
        page = track == nil && setting("calendar") ? .calendar : .music
        expanded = true
    }

    func seek(to position: Double) {
        guard let duration = track?.duration, duration > 0 else { return }
        let position = min(max(position, 0), duration)
        sendSeek(position)
        // Shown at once: the player reports the new position only a moment later.
        track?.elapsed = position
        track?.timestamp = Date.now.timeIntervalSince1970
    }

    func update(_ new: Track) {
        if let art = new.art {
            coverTimer?.invalidate()
            if let cover = Data(base64Encoded: art).flatMap(thumbnail) {
                artwork = cover
            } else {
                // Players often send the new title first and its cover a moment later: do not flash the placeholder.
                coverTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in self?.artwork = nil }
            }
        }
        if let old = track, old.title != new.title, new.isPlaying, !new.title.isEmpty, setting("peek") {
            peeking = true
            peekTimer?.invalidate()
            peekTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in self?.peeking = false }
        }
        // The same track stopped: a pause, so the strip goes at once. Otherwise the next one is about to start.
        let wait = new.title == track?.title ? 0.1 : 1
        if !new.title.isEmpty, new.title != track?.title { tracks += 1 }
        track = new.title.isEmpty ? nil : new
        follow()
        soundTimer?.invalidate()
        if track?.isPlaying == true {
            sounding = true
        } else {
            soundTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in self?.sounding = false }
        }
    }
}

/// Covers arrive much larger than the 96 pt they are shown at, so keep only the pixels needed.
func thumbnail(_ data: Data) -> NSImage? {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 192] as CFDictionary // 2x
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    return NSImage(cgImage: image, size: .zero)
}

/// Flares out at the top edge so the island looks cut from the bezel, like the hardware notch.
/// Moves the island aside and notes its place in every frame of a movement: the drops hang on it.
private struct Slide: GeometryEffect {
    var animatableData: CGFloat
    let island: Island
    func effectValue(size: CGSize) -> ProjectionTransform {
        island.drawn = SIMD3(size.width, size.height, animatableData)
        return ProjectionTransform(CGAffineTransform(translationX: animatableData, y: 0))
    }
}

struct NotchShape: Shape {
    var top: CGFloat, bottom: CGFloat
    var pill = false
    /// It hangs from a frame this deep.
    var rim: CGFloat = 0
    /// It cuts nothing off.
    var open = false
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(top, .init(bottom, rim)) }
        set { (top, bottom, rim) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func path(in r: CGRect) -> Path {
        if open { return Path(r.insetBy(dx: -2000, dy: -2000)) }
        if pill { return Path(roundedRect: r, cornerRadius: min(bottom, r.height / 2), style: .continuous) }
        return Path { p in
            p.move(to: CGPoint(x: r.minX - top, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX - top, y: r.minY + rim))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + rim + top), control: CGPoint(x: r.minX, y: r.minY + rim))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - bottom))
            p.addQuadCurve(to: CGPoint(x: r.minX + bottom, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX - bottom, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - bottom), control: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + rim + top))
            p.addQuadCurve(to: CGPoint(x: r.maxX + top, y: r.minY + rim), control: CGPoint(x: r.maxX, y: r.minY + rim))
            p.addLine(to: CGPoint(x: r.maxX + top, y: r.minY))
            p.closeSubpath()
        }
    }
}

/// Core Animation runs these bars outside the app. A looping symbolEffect here held the whole island at 30 fps.
/// They follow the live sound while there is any, and loop on their own otherwise.
struct PlayingBars: NSViewRepresentable {
    let island: Island
    let animated: Bool

    final class Bars: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var following = false
        var animated = true { didSet { if animated != oldValue { loop() } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for (index, bar) in bars.enumerated() {
                bar.backgroundColor = .white
                bar.cornerRadius = 1.25
                bar.frame = CGRect(x: Double(index) * 4.5, y: 0, width: 2.5, height: 14)
                bar.transform = CATransform3DMakeScale(1, 0.5, 1)
                layer?.addSublayer(bar)
            }
            loop()
        }
        required init?(coder: NSCoder) { nil }

        func follow(_ levels: [Float]?) {
            guard animated, let levels else {
                if following { following = false; loop() }
                return
            }
            following = true
            for (bar, level) in zip(bars, levels) {
                let height = 0.18 + 0.82 * Double(level)
                let current = bar.presentation()?.value(forKeyPath: "transform.scale.y") as? Double ?? 0.5
                let move = CABasicAnimation(keyPath: "transform.scale.y")
                (move.fromValue, move.toValue) = (current, height)
                move.duration = height > current ? 0.05 : 0.14 // quick to rise, slower to fall
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bar.transform = CATransform3DMakeScale(1, height, 1)
                CATransaction.commit()
                bar.add(move, forKey: "move")
            }
        }

        private func loop() {
            for (bar, duration) in zip(bars, [0.42, 0.31, 0.5, 0.37]) {
                bar.removeAnimation(forKey: "move")
                guard animated else { continue }
                let bounce = CABasicAnimation(keyPath: "transform.scale.y")
                (bounce.fromValue, bounce.toValue) = (0.25, 1)
                bounce.duration = duration
                bounce.autoreverses = true
                bounce.repeatCount = .infinity
                bounce.isRemovedOnCompletion = false
                bounce.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.add(bounce, forKey: "move")
            }
        }
    }

    func makeNSView(context: Context) -> Bars {
        let bars = Bars()
        // Straight to the layers: passing 30 updates a second through SwiftUI would redraw the island each time.
        island.followSound = { [weak bars] in bars?.follow($0) }
        return bars
    }
    func updateNSView(_ bars: Bars, context: Context) { bars.animated = animated }
}

/// A level that glides to its new value in Core Animation, without redrawing the island on every frame.
struct LevelBar: NSViewRepresentable {
    let value: Double

    final class Bar: NSView {
        private let fill = CALayer()
        private var value = 0.0

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = CGColor(gray: 1, alpha: 0.2)
            layer?.masksToBounds = true
            fill.backgroundColor = .white
            fill.anchorPoint = .zero
            layer?.addSublayer(fill)
        }
        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            layer?.cornerRadius = bounds.height / 2
            fill.cornerRadius = bounds.height / 2
            resizeFill()
        }

        func move(to new: Double) {
            guard new != value else { return }
            value = new
            // Start from what is on screen, so quick key repeats join into one movement.
            let glide = CABasicAnimation(keyPath: "bounds.size.width")
            glide.fromValue = (fill.presentation() ?? fill).bounds.width
            glide.duration = 0.15
            glide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if bounds.width > 0 { fill.add(glide, forKey: "glide") }
            resizeFill()
        }

        private func resizeFill() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.bounds = CGRect(x: 0, y: 0, width: bounds.width * min(max(value, 0), 1), height: bounds.height)
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Bar { Bar() }
    func updateNSView(_ bar: Bar, context: Context) { bar.move(to: value) }
}

private let coverFadeDuration = 0.4

private extension AnyTransition {
    /// The old cover stays solid until the new one has faded in over it; fading both would dip to black halfway.
    static let coverFade = asymmetric(
        insertion: .opacity,
        removal: .opacity.animation(.linear(duration: 0.01).delay(coverFadeDuration)))
}

/// The island's outline, shared by the island and the edge light that runs around it.
extension Island {
    var idle: Bool { !expanded && size == notch }
    var corner: CGFloat { expanded ? 28 : pill ? 20 : showsPeek || showsMeters && !slim && !idle && !tucked ? 16 : 10 }
    var flare: CGFloat { pill || idle ? 0 : expanded ? 12 : 6 }

    /// Growing may bounce. Shrinking must not: past its final size the island would visibly correct its edges.
    var spring: Spring { expanded || alert != nil ? Spring(duration: 0.42, bounce: 0.28) : emerging ? Spring(duration: 1.1) : Spring(duration: sounding || track == nil ? 0.36 : 0.25) }
    func motion(reduced: Bool) -> Animation { reduced ? .easeOut(duration: 0.15) : .spring(spring) }
}

struct IslandView: View {
    let island: Island
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = island.revision
        ZStack(alignment: .top) {
            if island.showsMeters {
                MetersView(island: island, reach: island.reach, form: island.form, cleared: island.cleared)
                    .frame(width: MetersView.width, height: island.player.height)
                    .accessibilityElement().accessibilityLabel("Играет")
                    .transition(.opacity)
            }
            if island.expanded {
                expanded.transition(.blurReplace)
            } else if let alert = island.alert {
                alertRow(alert).transition(.blurReplace)
            } else if island.showsMeters {
                stripRow
            } else if island.wing > 0 {
                activityRow.transition(.blurReplace)
            }
        }
        .offset(x: -island.shift) // everything inside is placed around the camera
        .frame(width: island.size.width, height: island.size.height, alignment: .top)
        .overlay(alignment: .topLeading) { cover }
        .background(island.fires ? .clear : .black)
        .clipShape(NotchShape(top: 0, bottom: island.corner, pill: island.pill, open: island.fires))
        .background(outline.fill(.black))
        .overlay { if setting("outline"), !island.idle { outline.stroke(.white.opacity(0.22), lineWidth: 1).allowsHitTesting(false) } }
        .contentShape(.rect)
        .onTapGesture { if !island.expanded { island.open() } }
        .foregroundStyle(.white)
        .modifier(Slide(animatableData: island.shift, island: island))
        .animation(island.motion(reduced: reduceMotion), value: island.size)
        .animation(island.motion(reduced: reduceMotion), value: island.shift)
        .animation(.easeOut(duration: 0.2), value: island.alert)
        .animation(.easeOut(duration: 0.2), value: island.page)
        // Without a notch to hide in, the idle island disappears.
        .opacity(island.pill && island.idle && !island.fires ? 0 : 1)
        .padding(.top, island.pill ? 6 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Outside the full-size frame: closer in, it stops the island's position from animating with its size.
        .keyframeAnimator(initialValue: 1.0, trigger: island.bumps) { view, stretch in
            view.scaleEffect(x: stretch, anchor: .top)
        } keyframes: { _ in
            CubicKeyframe(reduceMotion ? 1 : 1.035, duration: 0.08)
            SpringKeyframe(1, duration: 0.3, spring: .bouncy)
        }
        .environment(\.colorScheme, .dark)
    }

    private var outline: NotchShape {
        NotchShape(top: island.flare, bottom: island.corner, pill: island.pill, rim: min(island.frame, FrameLayers.thin))
    }

    /// One view for both states, so the cover grows out of the island instead of being swapped for another.
    @ViewBuilder private var cover: some View {
        if let track = island.track, island.expanded ? island.page == .music : island.showsMusic && island.alert == nil && !island.showsMeters {
            let side = island.expanded ? 96 : island.notch.height - 12
            ZStack {
                if let image = island.artwork {
                    Image(nsImage: image).resizable().scaledToFill()
                        .id(ObjectIdentifier(image))
                        .transition(.coverFade)
                } else {
                    Image(systemName: "music.note").font(.system(size: side * 0.45))
                        .frame(width: side, height: side).background(Color(white: 0.15))
                        .transition(.coverFade)
                }
            }
            .animation(.easeInOut(duration: coverFadeDuration), value: island.artwork)
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: island.expanded ? 14 : 5, style: .continuous))
            .offset(x: island.expanded ? (island.size.width - island.player.width) / 2 - island.shift + 20 : 10, y: island.expanded ? island.notch.height + 8 : 6)
            .transition(.opacity)
            .onTapGesture {
                guard island.expanded else { return island.open() }
                guard let app = track.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return }
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
            .help("Открыть плеер")
            .accessibilityHidden(true)
        }
    }

    /// Music, an upcoming event, or both: then the cover stays on the left and the countdown takes the right side.
    private var activityRow: some View {
        VStack(spacing: 0) {
            HStack {
                if !island.showsMusic, let event = island.nextEvent {
                    Image(systemName: "calendar").foregroundStyle(event.color)
                }
                Spacer()
                if let event = island.nextEvent {
                    Text(event.countdown(at: island.now)).font(.system(size: 11, weight: .semibold)).monospacedDigit().accessibilityLabel("\(event.title), \(event.countdown(at: island.now))")
                } else {
                    PlayingBars(island: island, animated: !reduceMotion).frame(width: 16, height: 14).accessibilityLabel("Играет")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: island.notch.height)
            peek
        }
    }

    /// What the strip of meters shows besides them: the countdown next to the camera and the new track's name at the bottom.
    private var stripRow: some View {
        VStack(spacing: 0) {
            ZStack {
                if let event = island.nextEvent {
                    Text(event.countdown(at: island.now)).foregroundStyle(event.color)
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .accessibilityLabel("\(event.title), \(event.countdown(at: island.now))")
                        .frame(height: island.notch.height)
                        .offset(x: island.notch.width / 2 + 31)
                }
            }
            .frame(height: island.stripHeight, alignment: .top)
            peek
        }
    }

    @ViewBuilder private var peek: some View {
        if island.showsPeek, let track = island.track {
            Text(track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)")
                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 18)
                .transition(.opacity)
        }
    }

    private func alertRow(_ alert: IslandAlert) -> some View {
        // The camera covers the middle, so content lives in the two 100 pt wings.
        HStack(spacing: island.notch.width) {
            Group {
                switch alert {
                case .volume(let level):
                    // Fixed symbols: an animated variableValue halves the frame rate, like symbolEffect.
                    Image(systemName: level == 0 ? "speaker.slash.fill" : "speaker.wave.\(level < 0.34 ? 1 : level < 0.67 ? 2 : 3).fill")
                case .brightness(let level):
                    Image(systemName: level < 0.5 ? "sun.min.fill" : "sun.max.fill")
                case .battery(let battery):
                    Text(battery.pluggedIn ? battery.percent == 100 ? "Заряжено" : "Зарядка" : battery.percent <= 20 ? "Мало заряда" : "От батареи")
                case .device(let device, let charge):
                    HStack(spacing: 5) {
                        Image(systemName: device.wireless ? "headphones" : "hifispeaker.fill").accessibilityLabel("Вывод звука")
                        if let charge { Text("\(charge)%").monospacedDigit().foregroundStyle(charge <= 20 ? .red : .green) }
                    }
                }
            }
            .frame(width: 84, alignment: .leading)
            Group {
                switch alert {
                case .volume(let level), .brightness(let level):
                    HStack(spacing: 6) {
                        LevelBar(value: Double(level)).frame(height: 6)
                        if setting("hudPercent") { Text("\(Int((level * 100).rounded()))").monospacedDigit().frame(width: 24, alignment: .trailing) }
                    }
                        .accessibilityElement()
                        .accessibilityLabel(alert == .brightness(level) ? "Яркость" : "Громкость")
                        .accessibilityValue(Text(Double(level), format: .percent.precision(.fractionLength(0))))
                case .battery(let battery):
                    batteryLabel(battery)
                case .device(let device, _):
                    Text(device.name).truncationMode(.tail)
                }
            }
            .frame(width: 84, alignment: .trailing)
        }
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: island.expanded ? island.player.width : island.notch.width + 200, height: island.notch.height)
    }

    private func batteryLabel(_ battery: Battery) -> some View {
        HStack(spacing: 4) {
            Text("\(battery.percent)%").monospacedDigit()
            Image(systemName: battery.symbol)
        }
        .foregroundStyle(battery.pluggedIn ? .green : battery.percent <= 20 ? .red : .white)
    }

    private var expanded: some View {
        VStack(spacing: 0) {
            if let alert = island.alert {
                alertRow(alert)
            } else {
                HStack(spacing: 8) {
                    if setting("calendar") {
                        pageButton(.music, "music.note", "Музыка")
                        pageButton(.calendar, "calendar", "Календарь")
                    } else {
                        Text(Date.now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    }
                    Spacer()
                    if let weather = island.weather {
                        HStack(spacing: 3) {
                            Image(systemName: weather.rainChance >= 40 ? "umbrella.fill" : weather.symbol)
                            Text("\(weather.temperature)°")
                        }
                        .help("\(weather.place), вероятность осадков \(weather.rainChance.formatted(.percent))")
                    }
                    if let battery = island.battery { batteryLabel(battery) }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(height: island.notch.height)
            }

            if island.page == .calendar {
                CalendarPage(events: island.events, now: island.now).padding(.top, 6)
            } else if let track = island.track {
                player(track).padding(.top, 8)
            } else {
                Text("Сейчас ничего не играет").foregroundStyle(.white.opacity(0.6)).frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .frame(width: island.player.width, height: island.player.height, alignment: .top)
    }

    private func pageButton(_ page: Page, _ symbol: String, _ label: LocalizedStringKey) -> some View {
        Button { island.page = page } label: {
            Image(systemName: symbol).frame(width: 24, height: 22)
                .background(.white.opacity(island.page == page ? 0.2 : 0), in: .capsule).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(island.page == page ? .isSelected : [])
    }

    /// Small actions at the end of the title line.
    @ViewBuilder private var trackActions: some View {
        if let link = island.trackLink {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link.absoluteString, forType: .string)
            } label: { Image(systemName: "link").frame(width: 20, height: 18).contentShape(.rect) }
                .buttonStyle(.plain).help("Скопировать ссылку").accessibilityLabel("Скопировать ссылку на трек")
        }
        Menu {
            ForEach(island.outputs()) { device in
                Button { island.selectOutput(device.id) } label: {
                    if device.id == island.currentOutput() { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                }
            }
        } label: { Image(systemName: "hifispeaker") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Вывод звука")
        Button(action: island.openSettings) { Image(systemName: "gearshape").frame(width: 20, height: 18).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel("Настройки")
    }

    private func player(_ track: Track) -> some View {
        HStack(spacing: 14) {
            Color.clear.frame(width: 96) // the cover is drawn on top, see `cover`
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(track.title).font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 4)
                    trackActions.font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
                Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 4)
                if track.duration > 0 {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let position = island.scrub ?? track.position(at: context.date)
                        HStack(spacing: 8) {
                            Text(clock(position))
                            trackBar(position, of: track.duration)
                            Text(clock(track.duration))
                        }
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                    }
                } else if track.isPlaying {
                    Label("В эфире", systemImage: "dot.radiowaves.left.and.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.red)
                }
                HStack(spacing: setting("extraControls") ? 10 : 26) {
                    if setting("extraControls") {
                        if track.podcast == true {
                            skip("gobackward.15", "Назад на 15 секунд", -15)
                        } else {
                            button("shuffle", "Вперемешку", .shuffle).font(.system(size: 12)).opacity((track.shuffle ?? 0) > 1 ? 1 : 0.6)
                        }
                    }
                    button("backward.fill", "Предыдущий трек", .previous)
                    button(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Пауза" : "Играть", .toggle)
                    button("forward.fill", "Следующий трек", .next)
                    if setting("extraControls") {
                        if track.podcast == true {
                            skip("goforward.15", "Вперёд на 15 секунд", 15)
                        } else {
                            button(track.repeats == 2 ? "repeat.1" : "repeat", "Повтор", .repeats).font(.system(size: 12)).opacity((track.repeats ?? 0) > 1 ? 1 : 0.6)
                        }
                    }
                }
                .font(.system(size: 17))
                .frame(maxWidth: .infinity)
            }
            .lineLimit(1)
            .frame(height: 96)
        }
    }

    private func trackBar(_ position: Double, of duration: Double) -> some View {
        GeometryReader { area in
            LevelBar(value: position / duration)
                .frame(height: island.scrub == nil ? 5 : 8)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { island.scrub = min(max($0.location.x / area.size.width, 0), 1) * duration }
                    .onEnded { _ in
                        if let target = island.scrub { island.seek(to: target) }
                        island.scrub = nil
                    })
        }
        .frame(height: 18) // easier to grab than the thin bar itself
        .accessibilityElement()
        .accessibilityLabel("Позиция трека")
        .accessibilityValue(clock(position))
        .accessibilityAdjustableAction { island.seek(to: position + ($0 == .increment ? 10 : -10)) }
    }

    private func skip(_ symbol: String, _ label: LocalizedStringKey, _ seconds: Double) -> some View {
        Button { if let track = island.track { island.seek(to: track.position(at: .now) + seconds) } } label: {
            Image(systemName: symbol).font(.system(size: 14)).frame(width: 32, height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func button(_ symbol: String, _ label: LocalizedStringKey, _ command: NowPlaying.Command) -> some View {
        Button { island.send(command) } label: {
            Image(systemName: symbol).contentTransition(.symbolEffect(.replace)).frame(width: 32, height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A week to pick from and the chosen day's events.
struct CalendarPage: View {
    let events: [CalendarEvent]
    let now: Date
    @State private var offset = 0

    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: now))! }

    private var shown: [CalendarEvent] {
        let start = day(offset), end = day(offset + 1)
        return events.filter { $0.start < end && $0.end > max(start, offset == 0 ? now : start) }.sorted { $0.start < $1.start }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    Button { offset = index } label: {
                        VStack(spacing: 0) {
                            Text(day(index), format: .dateTime.weekday(.abbreviated)).font(.system(size: 9)).opacity(0.6)
                            Text(day(index), format: .dateTime.day()).font(.system(size: 13, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity).frame(height: 32)
                        .background(.white.opacity(index == offset ? 0.2 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(index == offset ? .isSelected : [])
                }
            }
            if shown.isEmpty {
                Text("Событий нет").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 3) {
                    ForEach(shown.prefix(shown.count > 3 ? 2 : 3)) { row($0) }
                    if shown.count > 3 { Text("Ещё \(shown.count - 2)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 11) }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func row(_ event: CalendarEvent) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(event.color).frame(width: 3, height: 14)
            Text(event.title).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 4)
            if let link = event.link {
                Button("Войти") { NSWorkspace.shared.open(link) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(.green)
            }
            Text(event.allDay ? String(localized: "весь день") : event.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
        }
        .lineLimit(1)
        .frame(height: 17)
    }
}

func clock(_ seconds: Double) -> String {
    Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}
