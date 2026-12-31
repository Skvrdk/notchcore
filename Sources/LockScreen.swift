import AppKit
import SwiftUI

/// Shows read-only widgets over the lock screen. macOS has no public API for this: the window is moved
/// into a private window-server space above the lock screen, and only while the screen is locked.
final class LockScreen {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private let island: Island
    private var panel: NSPanel?

    init(island: Island) {
        self.island = island
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            if setting("lockScreen") { _ = self?.show() }
        }
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.hide() }
    }

    func show() -> Bool {
        hide()
        guard let screen = NSScreen.screens.first, let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else { return false }
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let connection = load("SLSMainConnectionID", Connection.self)?(),
              let create = load("SLSSpaceCreate", Create.self), let setLevel = load("SLSSpaceSetAbsoluteLevel", SetLevel.self),
              let showSpaces = load("SLSShowSpaces", Show.self), let add = load("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindows.self) else { return false }

        // Between the clock at the top and the password field at the bottom.
        let size = CGSize(width: 380, height: 150)
        let frame = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.36, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: LockView(island: island))
        panel.orderFrontRegardless()
        self.panel = panel

        let space = create(connection, 1, 0)
        guard space != 0, setLevel(connection, space, 400) == 0, showSpaces(connection, [space] as CFArray) == 0,
              add(connection, space, [panel.windowNumber] as CFArray, 7) == 0 else { hide(); return false }
        return true
    }

    func hide() {
        panel?.close()
        panel = nil
    }
}

struct LockView: View {
    let island: Island

    var body: some View {
        VStack(spacing: 10) {
            if let track = island.track {
                HStack(spacing: 12) {
                    if let image = island.artwork {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(.rect(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 15, weight: .semibold))
                        Text(track.artist).font(.system(size: 13)).opacity(0.7)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: track.isPlaying ? "play.fill" : "pause.fill").opacity(0.7)
                }
                .padding(12)
                .background(.black.opacity(0.45), in: .rect(cornerRadius: 20, style: .continuous))
            }
            HStack(spacing: 8) {
                if let battery = island.battery { chip(battery.symbol, "\(battery.percent)%") }
                if let weather = island.weather { chip(weather.symbol, "\(weather.temperature)°") }
                if let event = island.events.first(where: { !$0.allDay && $0.start > .now }) {
                    chip("calendar", event.start.formatted(date: .omitted, time: .shortened))
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .environment(\.colorScheme, .dark)
    }

    private func chip(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.45), in: .capsule)
    }
}
