import AVFoundation
import SwiftUI

/// How an effect looks, above the settings: a short silent film made with the app's own drawing code, so that it can be seen without music.
/// A film is named like the setting that turns the effect on: "toy.sand", "frame.wave". A figure of the line is drawn here.
struct Preview: View {
    let name: String
    let title: String
    /// What flickers, and everything when motion is reduced, waits for a click.
    @State private var asked = ""
    @Environment(\.accessibilityReduceMotion) private var still
    static let size = CGSize(width: 288, height: 162)
    private static let flickers: Set = ["toy.bolts", "glow.lightning", "seal", "warp", "break"]

    private var plays: Bool { asked == name || !still && !Self.flickers.contains(name) }

    /// The films of `name`; "frame.all" has those of every look.
    static func films(_ name: String) -> [URL] {
        let names = name == "frame.all" ? FrameLook.allCases.map { "frame." + $0.rawValue } : [name]
        return names.compactMap { Bundle.main.url(forResource: $0, withExtension: "mp4", subdirectory: "Previews") }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if name.hasPrefix("figure.") || name.hasPrefix("calm.") { Figure(name: name, plays: plays) } else { Film(films: Self.films(name), plays: plays) }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .background(.black)
            .overlay {
                if !plays {
                    Button { asked = name } label: { Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(.white).frame(width: 48, height: 48).background(.black.opacity(0.6), in: .circle) }
                        .buttonStyle(.plain).accessibilityLabel("Показать эффект")
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12)) }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if Self.flickers.contains(name) { Text("Этот эффект мерцает.") }
                Text("Наведи на строку ниже, и здесь появится её эффект.")
            }
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 4)
        .onChange(of: name) { asked = "" }
    }
}

/// Films one after another, over and over, while the window can be seen.
private struct Film: NSViewRepresentable {
    let films: [URL]
    let plays: Bool

    func makeNSView(context: Context) -> Reel { Reel() }
    func updateNSView(_ reel: Reel, context: Context) { reel.show(films, plays) }
    static func dismantleNSView(_ reel: Reel, coordinator: ()) { reel.show([], false) }

    final class Reel: NSView {
        private let player = AVPlayer(), screen = AVPlayerLayer()
        private var films: [URL] = [], at = 0, plays = false

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            screen.player = player
            screen.videoGravity = .resizeAspectFill
            layer?.addSublayer(screen)
            player.actionAtItemEnd = .none
            player.preventsDisplaySleepDuringVideoPlayback = false
            NotificationCenter.default.addObserver(self, selector: #selector(ended), name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(seen), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        }
        required init?(coder: NSCoder) { nil }

        override func layout() { super.layout(); screen.frame = bounds }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); seen() }

        func show(_ new: [URL], _ plays: Bool) {
            self.plays = plays
            if new != films { (films, at) = (new, 0); load() }
            seen()
        }
        private func load() {
            guard !films.isEmpty else { return player.replaceCurrentItem(with: nil) }
            player.replaceCurrentItem(with: AVPlayerItem(url: films[at]))
            if !plays { player.seek(to: CMTime(seconds: 2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) } // a picture that shows more than the first
        }
        @objc private func ended(_ note: Notification) {
            guard note.object as? AVPlayerItem === player.currentItem, !films.isEmpty else { return }
            at = (at + 1) % films.count
            if films.count > 1 { load() } else { player.seek(to: .zero) }
        }
        @objc private func seen() {
            if plays, window?.occlusionState.contains(.visible) == true { player.play() } else { player.pause() }
        }
    }
}

/// A figure of the oscilloscope's line, drawn as on the wallpaper but without its sound. A `Canvas` took a whole core for it.
private struct Figure: NSViewRepresentable {
    let name: String
    let plays: Bool

    func makeNSView(context: Context) -> Pen { Pen() }
    func updateNSView(_ pen: Pen, context: Context) { pen.show(name, plays) }
    static func dismantleNSView(_ pen: Pen, coordinator: ()) { pen.show("", false) }

    final class Pen: NSView {
        private let line = CAShapeLayer()
        private var name = "", start = 0.0, link: CADisplayLink?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            line.fillColor = nil
            line.strokeColor = CGColor(red: 0.55, green: 1, blue: 0.65, alpha: 1)
            line.lineWidth = 1
            line.actions = ["path": NSNull()]
            layer?.addSublayer(line)
        }
        required init?(coder: NSCoder) { nil }

        func show(_ new: String, _ plays: Bool) {
            if new != name { (name, start) = (new, CACurrentMediaTime()) }
            if plays, link == nil {
                link = displayLink(target: self, selector: #selector(tick)) // rests by itself while the window cannot be seen
                link?.preferredFrameRateRange = .init(minimum: 24, maximum: 30, preferred: 30)
                link?.add(to: .main, forMode: .common)
            } else if !plays { link?.invalidate(); link = nil }
            if !plays, !name.isEmpty { draw(1.5) }
        }
        override func layout() { super.layout(); if link == nil, !name.isEmpty { draw(1.5) } }
        @objc private func tick() { draw(Float(CACurrentMediaTime() - start)) }

        private func draw(_ time: Float) {
            let part = name.split(separator: "."), kind = String(part[1]), beat = exp(-time.truncatingRemainder(dividingBy: 0.5) / 0.12)
            let screen = SIMD2<Float>(1968, 1107), scale = bounds.height / CGFloat(screen.y), path = CGMutablePath()
            let points = part[0] == "calm" ? Shapes.calm(kind, screen, turn: time * 0.4, loud: 0.3, hop: beat) : Shapes.figure(kind, screen, since: time.truncatingRemainder(dividingBy: 3), hop: beat)
            path.addLines(between: points.map { CGPoint(x: bounds.midX + CGFloat($0.x) * scale, y: bounds.midY + CGFloat($0.y) * scale) })
            line.path = path
        }
    }
}
