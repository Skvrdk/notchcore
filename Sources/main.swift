import Metal
import AppKit
import SwiftUI

enum Swipe: Equatable {
    case open, close, next, previous

    /// Finger travel in points, right and down positive.
    init?(x: CGFloat, y: CGFloat) {
        guard max(abs(x), abs(y)) > 40 else { return nil }
        self = abs(x) > abs(y) ? (x < 0 ? .next : .previous) : (y > 0 ? .open : .close)
    }
}

final class HostingView: NSHostingView<IslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let island = Island()
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var glow: NSPanel?, frame: NSPanel?, wallpaper: NSPanel?, drop: NSPanel?, dropUnder: NSPanel?, windowWave: NSPanel?
    private var nowPlaying: NowPlaying?
    private var mediaKeys: MediaKeys?
    private var calendar: CalendarFeed?
    private var weather: WeatherFeed?
    private var lyrics: LyricsFeed?
    private var lockScreen: LockScreen?
    private let wave = LiveWave()
    private let menuBar = MenuBar()
    private var waveOn = false
    private var settingsWindow: NSWindow?, welcome: NSWindow?
    private var hovering = false
    private var hoverTimer: Timer?
    private var travel = CGPoint.zero
    private var swiped = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: defaultSettings)
        if UserDefaults.standard.string(forKey: "wallpaperLook") == "tree" { UserDefaults.standard.removeObject(forKey: "wallpaperLook") } // an early look that is gone
        guard Welcome.isDue(UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")) else { return launch() }
        UserDefaults.standard.set(false, forKey: "welcomed")
        let window = NSWindow(contentViewController: NSHostingController(rootView: Welcome(quit: { NSApp.terminate(nil) }, done: { [weak self] in
            guard let self, let window = self.welcome else { return } // a second click while it closes
            self.welcome = nil
            UserDefaults.standard.set(true, forKey: "welcomed")
            window.orderOut(nil)
            self.launch()
        })))
        window.title = "Notchcore"
        window.styleMask = [.titled]
        window.isReleasedWhenClosed = false
        window.setContentSize(Welcome.size) // the view's own size comes only after the first layout, too late to center
        window.center()
        welcome = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func launch() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.contentView = HostingView(rootView: IslandView(island: island))
        wave.onLevels = { [weak self] in
            self?.island.followSound(setting("liveWave") ? $0 : nil)
            self?.island.levels($0)
        }
        wave.meters = island.meters
        menuBar.onChange = { [weak self] in self?.island.fit(left: $0, right: $1, covered: $2, edged: $3) }
        wave.onLate = { [weak self] in self?.island.late = $0 }
        wave.onSoon = { [weak self] in self?.island.foresee($0) }
        wave.onBeat = { [weak self] force in self?.island.kick(force); self?.island.beat(force); self?.island.hit(force); self?.island.pulse(force); self?.island.toys.allObjects.forEach { $0.beat(force) } }
        island.openSettings = { [weak self] in self?.showSettings() }
        applySettings()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.place()
            self?.updateWave()
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.applySettings() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.place()
            self?.updateWave()
        }

        // The global monitor covers other apps' windows, the local one our own panel.
        NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] _ in self?.trackMouse() }
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] in self?.trackMouse(); return $0 }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] in self?.scroll($0); return $0 }

        let nowPlaying = NowPlaying { [weak self] in self?.island.update($0); self?.updateWave(); self?.lyrics?.follow() }
        self.nowPlaying = nowPlaying
        lyrics = LyricsFeed(island: island)
        island.send = nowPlaying.send
        // Nagikana says at once that the next track begins; its name comes through macOS half a second later.
        DistributedNotificationCenter.default().addObserver(forName: .init("local.nagikana.started"), object: nil, queue: .main) { [weak self] _ in self?.island.calls += 1 }
        island.sendSeek = nowPlaying.seek

        let sound = SoundOutput(onVolume: { [weak self] in if setting("hudVolume") { self?.island.show(.volume($0)) } },
                                onDevice: { [weak self] in self?.announce($0) })
        island.outputs = sound.outputs
        island.currentOutput = { sound.current }
        island.selectOutput = sound.select
        let mediaKeys = MediaKeys(sound: sound) { [weak self] in self?.island.showLevel($0) }
        self.mediaKeys = mediaKeys
        mediaKeys.start()

        Battery.observe { [weak self] in
            guard let self, let new = Battery.current() else { return }
            let old = self.island.battery
            guard new != old else { return }
            self.island.battery = new
            if let old, setting("alertBattery"), Battery.shouldAlert(from: old, to: new) { self.island.show(.battery(new)) }
        }

        // Spotify is the only player that announces a link to its track.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] note in
            guard let name = note.userInfo?["Name"] as? String, let id = note.userInfo?["Track ID"] as? String, id.hasPrefix("spotify:track:") else { return }
            self?.island.spotifyTrack = (name, String(id.dropFirst("spotify:track:".count)))
        }

        let calendar = CalendarFeed(island: island), weather = WeatherFeed(island: island)
        (self.calendar, self.weather, lockScreen) = (calendar, weather, LockScreen(island: island))
        calendar.refresh()
        weather.apply()
    }

    private func applySettings() {
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, setting("fullscreen") ? .fullScreenAuxiliary : .fullScreenNone]
        place()
        island.revision += 1
        calendar?.refresh()
        weather?.apply()
        lyrics?.follow()
        if (needsSound || glowJumps) != waveOn {
            waveOn.toggle()
            // Start even without music, so that macOS asks for permission right when the user turns this on.
            if waveOn { wave.start() } else { wave.stop() }
        } else {
            updateWave()
        }
    }

    private var needsSound: Bool { ["liveWave", "meters", "wallpaper", "drop", "windowWave"].contains(where: setting) }
    private var glowJumps: Bool { setting("glow") && setting("glowMusic") }

    /// Listens only while the bars or the light are in use.
    private var awake: NSObjectProtocol?
    private func updateWave() {
        if let screen = panel.screen { menuBar.watch(setting("meters") && island.showsMusic, screen: screen.frame, notch: island.notch.width) }
        // The sound itself keeps the Mac awake, but not its screen.
        let watched = setting("stayAwake") && setting("music") && island.track?.isPlaying == true
        if watched, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "Music is playing") }
        if !watched, let held = awake { ProcessInfo.processInfo.endActivity(held); awake = nil }
        guard waveOn else { return }
        let lit = glowJumps && !island.fullScreen && island.track?.isPlaying == true
        if lit || needsSound && island.showsMusic { wave.start() } else { wave.stop() }
    }

    /// There is no menu bar icon, so opening the app once more leads to the settings too.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let welcome { NSApp.activate(); welcome.makeKeyAndOrderFront(nil) } else { showSettings() }
        return false
    }

    private func showSettings() {
        let window = settingsWindow ?? NSWindow(contentViewController: NSHostingController(rootView: SettingsView(island: island) { [weak self] done in
            self?.calendar?.requestAccess(done)
        }))
        window.title = String(localized: "Настройки Notchcore")
        window.styleMask = [.titled, .closable, .resizable] // only in height
        window.isReleasedWhenClosed = false
        if settingsWindow == nil {
            window.setContentSize(SettingsView.size)
            window.center()
        }
        settingsWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func announce(_ device: OutputDevice) {
        wave.restart() // the sample rate may differ
        guard setting("alertDevice") else { return }
        island.show(.device(device, charge: nil))
        guard device.wireless else { return }
        device.readCharge { [weak self] charge in
            if let charge { self?.island.show(.device(device, charge: charge)) }
        }
    }

    private func place() {
        let notched = UserDefaults.standard.string(forKey: "screen") == "main" ? nil : NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
        guard let screen = notched ?? NSScreen.screens.first else { return }
        var notch = CGSize(width: 185, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            // macOS rounds the notch size, so the real cutout can stick out from under the island.
            notch = CGSize(width: right.minX - left.maxX + number("extraWidth"), height: screen.safeAreaInsets.top + number("extraHeight"))
            island.pill = false
        } else {
            island.pill = setting("pill")
        }
        if island.notch != notch { island.notch = notch }
        let fullScreen = FullScreen.isShowing(on: screen)
        if island.fullScreen != fullScreen { island.fullScreen = fullScreen }
        let size = CGSize(width: MetersView.width + 40, height: 220) // the widest island and room for its bounce
        panel.setFrame(CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height), display: true)

        if setting("glow") {
            let glow = self.glow ?? edgePanel(level: .init(rawValue: panel.level.rawValue - 1), EdgeGlow(island: island)) // just under the island
            self.glow = glow
            if glow.frame != screen.frame { glow.setFrame(screen.frame, display: true) }
            if !glow.isVisible { glow.orderFrontRegardless() }
        } else {
            glow?.close()
            glow = nil
        }
        if setting("meters"), setting("meterFrame") {
            let frame = self.frame ?? edgePanel(level: .init(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1), ScreenFrame(island: island)) // over the windows, under the Dock and the menu bar
            self.frame = frame
            if frame.frame != screen.frame { frame.setFrame(screen.frame, display: true) }
            if !frame.isVisible { frame.orderFrontRegardless() }
        } else {
            frame?.close()
            frame = nil
        }
        // shortcut: only on the island's display; give every screen its own window if someone asks.
        if setting("wallpaper"), setting("music"), MetersView.pipeline != nil {
            let wallpaper = self.wallpaper ?? edgePanel(level: .init(rawValue: Int(CGWindowLevelForKey(.desktopWindow))), Wallpaper(island: island)) // over the picture, under the icons
            self.wallpaper = wallpaper
            if wallpaper.frame != screen.frame { wallpaper.setFrame(screen.frame, display: true) }
            if !wallpaper.isVisible { wallpaper.orderFrontRegardless() }
        } else {
            wallpaper?.close()
            wallpaper = nil
        }
        if setting("drop"), setting("music"), DropView.Pond.ready, Stage.ready {
            let drop = self.drop ?? edgePanel(level: .floating, Drop(island: island)) // over the windows, under the menu bar and the island
            self.drop = drop
            if drop.frame != screen.frame { drop.setFrame(screen.frame, display: true) }
            if !drop.isVisible { drop.orderFrontRegardless() }
            let under = dropUnder ?? edgePanel(level: .init(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1), Drop(island: island, under: true)) // over the wallpaper, under the icons
            dropUnder = under
            if under.frame != screen.frame { under.setFrame(screen.frame, display: true) }
            if !under.isVisible { under.orderFrontRegardless() }
        } else {
            drop?.close()
            dropUnder?.close()
            (drop, dropUnder) = (nil, nil)
        }
        if setting("windowWave"), setting("music"), Stage.ready {
            let windowWave = self.windowWave ?? edgePanel(level: .floating, WindowWave(island: island))
            self.windowWave = windowWave
            if windowWave.frame != screen.frame { windowWave.setFrame(screen.frame, display: true) }
            if !windowWave.isVisible { windowWave.orderFrontRegardless() }
        } else {
            windowWave?.close()
            windowWave = nil
        }
    }

    private func trackMouse() {
        var size = island.size
        let frame = panel.frame
        if island.pill { size.height += 6 }
        // 2 pt past the top: a pointer pushed against the edge reports y == maxY, which contains() excludes.
        let rect = CGRect(x: frame.midX + island.shift - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height + 2)
        let inside = rect.contains(NSEvent.mouseLocation)
        guard inside != hovering else { return }
        if hovering, island.scrub != nil, NSEvent.pressedMouseButtons & 1 == 1 { return } // the pointer may leave the island while dragging the track position
        hovering = inside
        panel.ignoresMouseEvents = !inside
        hoverTimer?.invalidate()
        guard !inside || setting("openOnHover") else { return }
        // A short dwell keeps the island shut when the pointer only crosses it on the way to the menu bar.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: inside ? number("hoverDelay") : 0.1, repeats: false) { [weak self] _ in self?.setExpanded(inside) }
    }

    private func setExpanded(_ expanded: Bool) {
        guard island.expanded != expanded else { return }
        if expanded { island.open() } else { island.expanded = false }
        island.scrub = nil // a drag cut short by closing never reports its end
        if expanded, setting("haptics") { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        trackMouse()
    }

    private func scroll(_ event: NSEvent) {
        if event.phase == .began { travel = .zero; swiped = false }
        guard !swiped, event.phase == .began || event.phase == .changed else { return }
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        travel.x += event.scrollingDeltaX * sign
        travel.y += event.scrollingDeltaY * sign
        guard let swipe = Swipe(x: travel.x, y: travel.y) else { return }
        swiped = true
        hoverTimer?.invalidate()
        switch swipe {
        case .open: setExpanded(true)
        case .close: setExpanded(false)
        case .next: if setting("swipeTracks") { nowPlaying?.send(setting("swipeInvert") ? .previous : .next) }
        case .previous: if setting("swipeTracks") { nowPlaying?.send(setting("swipeInvert") ? .next : .previous) }
        }
    }
}

func selfTest() {
    var track = Track(title: "t", artist: "a", duration: 100, elapsed: 10, rate: 1, timestamp: 1000)
    precondition(track.position(at: Date(timeIntervalSince1970: 1005)) == 15)
    precondition(MTLCreateSystemDefaultDevice() == nil || FireLayers.pipeline != nil && MetersView.pipeline != nil && FrameLayers.pipeline != nil) // the shader is compiled at run time
    precondition(track.position(at: Date(timeIntervalSince1970: 9999)) == 100)
    track.rate = 0
    precondition(track.position(at: Date(timeIntervalSince1970: 1005)) == 10)
    precondition(clock(65.9) == "1:05" && clock(3661) == "1:01:01")

    let source = lightSource(in: CGSize(width: 1000, height: 600), curve: nil, bay: CGSize(width: 200, height: 40), flare: 6, corner: 10)
    precondition(source.contains(CGPoint(x: 500, y: 38)) && source.contains(CGPoint(x: -5, y: 300)) && source.contains(CGPoint(x: 500, y: 605)))
    precondition(!source.contains(CGPoint(x: 500, y: 42)) && !source.contains(CGPoint(x: 390, y: 5)) && !source.contains(CGPoint(x: 5, y: 595)))

    precondition(colorText(colorList("0A84FF zz FF375F")) == "0A84FF FF375F" && glowColors(style: "own", own: "0A84FF FF375F").count == 3)
    precondition(glowColors(style: "own", own: "FF0000")[1].alphaComponent == 0 && glowColors(style: "own", own: "").count > 1)

    let displays: [[String: Any]] = [["Display Identifier": "A", "Current Space": ["type": 0]], ["Display Identifier": "B", "Current Space": ["type": 4]]]
    precondition(!FullScreen.isShowing(in: displays, display: "A") && FullScreen.isShowing(in: displays, display: "B"))
    precondition(!FullScreen.isShowing(in: displays, display: nil) && !FullScreen.isShowing(in: [], display: "A"))

    precondition(Swipe(x: 10, y: 39) == nil)
    precondition(Swipe(x: -50, y: 5) == .next && Swipe(x: 50, y: 5) == .previous)
    precondition(Swipe(x: 0, y: 50) == .open && Swipe(x: 0, y: -50) == .close)

    precondition(stepped(0.5, up: true, steps: 16) == 0.5625 && stepped(0.51, up: false, steps: 16) == 0.4375)
    precondition(stepped(1, up: true, steps: 16) == 1 && stepped(0, up: false, steps: 64) == 0)

    func battery(_ percent: Int, _ pluggedIn: Bool = false) -> Battery { Battery(percent: percent, pluggedIn: pluggedIn) }
    precondition(Battery.shouldAlert(from: battery(50), to: battery(50, true)))
    precondition(Battery.shouldAlert(from: battery(21), to: battery(20)))
    precondition(!Battery.shouldAlert(from: battery(20), to: battery(19)))
    precondition(!Battery.shouldAlert(from: battery(19, true), to: battery(20, true)))
    precondition(Battery.shouldAlert(from: battery(99, true), to: battery(100, true)))

    let now = Date(timeIntervalSince1970: 1_000_000)
    func event(_ minutes: Double, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: "\(minutes)", title: "e", start: now + minutes * 60, end: now + minutes * 60 + 3600, allDay: allDay)
    }
    precondition(CalendarEvent.upcoming(in: [event(40), event(14), event(9), event(1, allDay: true)], at: now, lead: 15)?.id == "9.0")
    precondition(CalendarEvent.upcoming(in: [event(16), event(-6)], at: now, lead: 15) == nil)
    precondition(event(-4).countdown(at: now) == String(localized: "сейчас") && event(8.2).countdown(at: now) == String(localized: "\(9) мин"))
    precondition(CalendarEvent.meetingLink(in: "Повестка https://example.com, вход https://us02web.zoom.us/j/1?pwd=a")?.host() == "us02web.zoom.us")
    precondition(CalendarEvent.meetingLink(in: "https://notzoom.us/j/1 http://zoom.us/j/1") == nil)

    func bands(_ hertz: Float, volume: Float) -> [Float]? { // levels averaged over the last 20 blocks
        var meter = BandMeter(), sum: [Float]?
        for block in 0..<60 { // stereo, 512 frames each
            let samples = (0..<1024).map { volume * sin(2 * .pi * hertz * Float(block * 512 + $0 / 2) / 48000) }
            let levels = samples.withUnsafeBufferPointer { meter.feed($0, channels: 2, rate: 48000) }
            if block >= 40, let levels { sum = zip(sum ?? [0, 0, 0, 0], levels).map { $0 + $1 / 20 } }
        }
        return sum
    }
    func loudest(_ levels: [Float]?) -> Int? { levels.flatMap { $0.firstIndex(of: $0.max()!) } }
    precondition(loudest(bands(60, volume: 0.5)) == 0 && bands(350, volume: 0.5)![1] > 0.9 && loudest(bands(9000, volume: 0.5)) == 3)
    precondition(loudest(bands(60, volume: 0.01)) == 0 && bands(60, volume: 0) == nil)

    let meters = SoundMeters()
    meters.watch(true)
    for block in 0..<330 { // 3.5 seconds of the standard's test tone: 997 Hz at full scale in both channels is 0 LUFS
        let samples = (0..<1024).map { sin(2 * .pi * 997 * Double(block * 512 + $0 / 2) / 48000) }.map(Float.init)
        samples.withUnsafeBufferPointer { meters.feed($0, channels: 2, rate: 48000) }
    }
    precondition(abs(meters.loudness) < 0.1 && abs(meters.loudest.hertz - 997) < 1 && meters.levels.allSatisfy { abs($0) < 0.1 })
    precondition(meters.hardness < 0.05) // loud, but clean
    // The tone is one thin thread in the spectrogram, at the right height.
    let lit = (0..<SoundMeters.rows).filter { meters.picture[SoundMeters.rows * 200 + $0] & 0xFFFFFF != 0 }
    precondition(!lit.isEmpty && lit.count < 6 && abs(lit[lit.count / 2] - 90) <= 3)

    let hard = SoundMeters()
    hard.watch(true)
    for _ in 0..<700 { // clipped noise is as hard as it gets
        let samples = (0..<1024).map { _ in min(max(Float.random(in: -2...2), -0.7), 0.7) }
        samples.withUnsafeBufferPointer { hard.feed($0, channels: 2, rate: 48000) }
    }
    precondition(hard.hardness > 0.9)
    let hush = [Float](repeating: 0, count: 1024)
    for _ in 0..<94 { hush.withUnsafeBufferPointer { hard.feed($0, channels: 2, rate: 48000) } } // a second of silence is enough to cool down
    precondition(hard.hardness < 0.5)
    let blue = SoundMeters.ramp([.zero, [10, 20, 70], [30, 60, 160], [70, 110, 210], [140, 170, 240], [240, 245, 255]]), gray = SoundMeters.ramp((0..<6).map { SIMD3(repeating: Float($0) * 51) })
    func vivid(_ tones: [SIMD3<Float>]) -> Float { (tones[150].max() - tones[150].min()) / tones[150].max() }
    precondition(FrameLayers.burn(blue, nil) == blue && vivid(FrameLayers.burn(blue, Heat(0))) < vivid(blue) && vivid(FrameLayers.burn(blue, Heat(1))) > 0.95)
    precondition(Heat(0.3, force: 1).over == 0 && Heat(1, force: 0.5).over == 0.5 && FrameLayers.burn(blue, Heat(0.3, force: 1, swing: 1)) == FrameLayers.burn(blue, Heat(0.3)) && FrameLayers.burn(blue, Heat(1, force: 1)) != FrameLayers.burn(blue, Heat(1)))
    precondition(vivid(FrameLayers.burn(gray, Heat(0))) < 0.01 && vivid(FrameLayers.burn(gray, Heat(1))) > 0.9 && FrameLayers.burn(blue, Heat(1, force: 1, swing: 1)).allSatisfy { $0.min() >= 0 && $0.max() <= 255 })

    let line = (0..<500).map { _ in let a = Float.random(in: -1...1), b = Float.random(in: -1...1); return SIMD2(min(a, b), max(a, b)) }
    for jolt: Float in [0, 1] { // the doubles never cross their line nor leave the screen
        precondition(zip(line, SoundMeters.double(line, 1, jolt)).allSatisfy { $1.x >= $0.y - 1e-4 && $1.y <= 1.001 } && zip(line, SoundMeters.double(line, -1, jolt)).allSatisfy { $1.y <= $0.x + 1e-4 && $1.x >= -1.001 })
    }

    precondition(Island.strikes(0.2, from: 0.3) == nil && Island.strikes(0.3, from: 0.3) == 0 && Island.strikes(1, from: 0.3) == 1 && Island.strikes(1, from: 0.95) == 1)
    for beats: Float in [100, 128, 150, 174] { // a kick on each beat and a hat between them
        let onsets = (0..<480).map { i in let t = Float(i) / 3600 * beats * 2, near = abs(t - t.rounded()) / beats * 1800; return near < 0.5 ? (Int(t.rounded()) % 2 == 0 ? Float(1) : 0.5) : 0 }
        precondition(abs((SoundMeters.tempo(onsets) ?? 0) - beats) <= 2)
    }
    precondition(SoundMeters.hard(-6.5, -5) == 1 && SoundMeters.hard(-7.5, -6.5) < 0.95 && SoundMeters.hard(-12, -4) == 0 && abs(SoundMeters.hard(-9.15, -11) - 0.5) < 0.01)
    precondition(SoundMeters.tempo([Float](repeating: 0, count: 480)) == nil && Seal.speed(170) > 2 * Seal.speed(110) && Seal.speed(0) == Seal.speed(120))
    var seal = Seal.Life()
    func lives(_ seconds: Int, live: Bool = true, top: Bool) -> Bool { for _ in 0..<(seconds * 4) { seal.step(0.25, live: live, top: top) }; return seal.on }
    precondition(!seal.on)
    seal.start()
    precondition(lives(4, top: false) && lives(60, top: true) && lives(1, top: false) && !lives(2, top: false)) // stays while the track is at its top
    seal.start()
    precondition(lives(5, top: false) && !lives(3, top: false)) // five seconds at least
    seal.start()
    precondition(lives(5, top: false))
    seal.start() // the track is back at its top while the seal falls apart
    precondition(lives(4, top: true))
    while seal.on { seal.step(0.25, live: true, top: false) }
    seal.start() // a drop is coming while it has just begun to fall apart: it is whole again at once
    precondition(lives(5, top: false) && seal.fall > 0)
    for _ in 0..<4 { seal.step(0.25, live: true, top: true) }
    precondition(seal.on && seal.fall == 0)
    while seal.on { seal.step(0.25, live: true, top: false) }
    seal.start()
    precondition(!lives(1, live: false, top: true))
    var reach = Reach()
    precondition(!reach.new(0.99, track: 1) && reach.new(1, track: 1) && !reach.new(1, track: 1) && !reach.new(0.96, track: 1) && !reach.new(1, track: 1) && reach.new(1, track: 2))
    precondition(!reach.new(0.9, track: 2) && reach.new(1, track: 2))
    precondition(MetersView.gpu == nil || NotchFlight(MetersView.gpu) != nil)
    if let nose = NotchFlight(MetersView.gpu), UserDefaults.standard.string(forKey: "acidNotch") != "off" {
        func flies(_ seconds: Double, ending: Bool) {
            for i in 0..<Int(seconds * 60) { nose.step(1 / 60, .init(gather: 0, flight: 1, far: Float(i), time: 0, inflow: 0, beat: 0, bass: 0, push: 0, ending: ending, ahead: nil, tints: [], bands: [], at: 5), free: true, leaving: false, now: 5) }
        }
        flies(2, ending: false)
        precondition(nose.cover == 1)
        flies(0.2, ending: true) // the strip goes into the notch before the meters come out of it, never half seen
        precondition(nose.cover == 1 && nose.folded && !nose.fires)
        flies(0.3, ending: true)
        precondition(nose.cover == 0 && !nose.folded)
    }
    precondition(NotchFlight.reading(ahead: 3.21, flight: 1, air: 5, gather: 0) == (String(localized: "ДО ДРОПА"), "03.2") && NotchFlight.reading(ahead: 60, flight: 1, air: 5, gather: 0) == (String(localized: "В ПОЛЁТЕ"), "05.0") && NotchFlight.reading(ahead: nil, flight: 0, air: 0, gather: 0.5) == (String(localized: "ЗАРЯД"), "0.50"))
    precondition(NotchFlight.pick("turns", jump: 1) != NotchFlight.pick("turns", jump: 2) && NotchFlight.pick("off", jump: 1) == .off && NotchFlight.pick("reactor", jump: 2) == .reactor)
    precondition(MetersView.gpu == nil || Lens(MetersView.gpu) != nil) // its shader is compiled only when it is needed
    var jump = Lens.Jump()
    jump.away = 10 // three seconds of holding and seven of squeezing
    func leaps(_ quarters: Int, live: Bool = true, seal: Bool = true, top: Bool = true) -> Bool { for _ in 0..<quarters { jump.step(0.25, live: live, seal: seal, top: top) }; return jump.on }
    precondition(!leaps(11) && !leaps(8, seal: false) && !leaps(11) && leaps(1) && jump.squeeze == 0 && jump.shown == 0) // only a seal that has held for three seconds
    precondition(leaps(27) && jump.squeeze > 0.95 && jump.flight == 0 && leaps(4) && jump.flight == 1)
    precondition(leaps(200) && leaps(3, top: false) && leaps(4) && jump.flight == 1 && leaps(14, top: false) && jump.flight < 1 && leaps(4) && jump.flight == 1) // a short weakness doesn't end it, and it may change its mind
    precondition(leaps(20, top: false) && jump.flight == 0)
    precondition(!leaps(2, top: false) && !leaps(11) && leaps(1) && leaps(8) && !leaps(5, live: false)) // and without music it is over in a second
    // A run-up holds the space until its drop, which begins the flight at once; without one it spreads out again.
    func awaited(_ quarters: Int, _ awaits: Bool, drop: Bool = false) { for _ in 0..<quarters { jump.step(0.25, live: true, seal: true, top: false, awaits: awaits, drop: drop) } }
    (jump, jump.away) = (Lens.Jump(), 2)
    awaited(60, true)
    precondition(jump.squeeze > 0.9 && jump.flight == 0)
    awaited(1, false, drop: true)
    precondition(jump.flight == 1)
    (jump, jump.away) = (Lens.Jump(), 2)
    awaited(60, true); awaited(12, false)
    precondition(jump.squeeze > 0.9 && jump.flight == 0) // the silence right before a drop
    awaited(1, false, drop: true)
    precondition(jump.flight == 1)
    (jump, jump.away) = (Lens.Jump(), 2)
    awaited(60, true); awaited(36, false); awaited(1, false, drop: true)
    precondition(jump.flight == 1) // even while it spreads out
    (jump, jump.away) = (Lens.Jump(), 2)
    awaited(60, true); awaited(46, false)
    precondition(!jump.on)
    // Kicks, a rest with a snare that rolls faster and faster, a breath, and the drop; then a single kick in a rest, which is none.
    // A listening of forty seconds of kicks, a rest of ten and kicks again; the second one runs a quarter of a second behind.
    func beat(_ s: Float) -> Float { s > 40 && s < 50 ? 0 : 0.9 * exp(-s.truncatingRemainder(dividingBy: 0.5) * 8) }
    func hear(_ recall: inout Recall, to end: Int, late: Double, _ each: (Float, Float?) -> Void = { _, _ in }) {
        for i in 0..<end * 60 {
            let s = Float(i) / 60
            recall.locate(Double(s) + late, plays: true)
            each(s, recall.step(beat(s), 0.1 + 0.3 * beat(s) + 0.05 * sin(s), 0.1 + 0.2 * beat(s), 1))
        }
    }
    var once = Recall("t"), twice = Recall("t"), least: Float = 99
    hear(&once, to: 70, late: 0)
    let heard = Recall.Kept(once.sum(false)!).heard!
    twice.known = .init(heard)
    precondition(twice.known!.drops.count == 1 && abs(twice.known!.drops[0] - 50) < 0.1, "\(twice.known!.drops)")
    hear(&twice, to: 60, late: 0.25) { s, ahead in
        if s > 5, s < 50 { precondition(abs(ahead! - (50 - s)) < 0.12, "\(s) \(ahead!)") }
        if s > 50.5, s < 58 { precondition(ahead! > 100) }
        least = min(least, ahead ?? 99)
    }
    precondition(least <= 0 && twice.sum(true) == nil) // nothing new was heard
    var count = Count()
    for i in 0..<32 * 60 { count.step(i < 960 ? beat(Float(i) / 60) : 0, tempo: i < 240 || i > 990 ? 0 : 120, pass: 1 / 60); if i == 990 { count.rest(0.5) } }
    precondition(count.sure > 0.8 && min(count.due!, 8 - count.due!) < 0.15, "\(count)") // sixteen beats of a rest at half a second each

    var course = Course(), clock = 0
    precondition(!course.settled)
    func plays(_ steps: Int, kicks: Bool, roll: Int = 0, silent: Bool = false) {
        for i in 0..<steps {
            let k = Float(clock % 30), snare = roll > 0 ? 0.6 * exp(-Float(i % roll) / 2) * Float(1 + clock % 7) / 7 : 0
            course.step(kicks ? 0.9 * exp(-k / 6) : 0, silent ? 0 : max(0.1, kicks ? 0.4 * exp(-k / 4) : 0, snare), silent ? 0 : max(0.1, snare), tempo: 120)
            clock += 1
        }
    }
    plays(900, kicks: true)
    precondition(course.drops == 0 && course.tension < 0.1 && !course.settled) // the gaps between the kicks are no rest
    for roll in [30, 15, 8, 4] { plays(120, kicks: false, roll: roll) }
    precondition(course.drops == 0 && course.runup > 0.5 && course.waits)
    plays(30, kicks: false, silent: true)
    precondition(course.breath)
    clock = 0
    plays(4, kicks: true)
    precondition(course.drops == 1 && course.tension == 0 && course.waits && course.settled)
    plays(600, kicks: true)
    plays(300, kicks: false)
    clock = 0
    plays(12, kicks: true); plays(200, kicks: false)
    precondition(course.drops == 1 && course.rest > 0.5)
    plays(700, kicks: false)
    precondition(course.waits)
    plays(240, kicks: false) // quiet for longer than that ends the flight, but not right before a drop that is known
    var known = course
    known.step(0, 0.1, 0.1, tempo: 120, ahead: 10)
    precondition(!course.waits && known.waits)
    plays(3660, kicks: false)
    precondition(!course.waits) // no drop comes any more
    var early = Course() // a drop that is known is waited for only in its last three seconds, however early the run-up is heard
    for i in 0..<1200 { let left = Float(1200 - i) / 60; early.step(0, 0.6 * exp(-Float(i % 6) / 2), 0.6, tempo: 120, ahead: left); precondition(early.expects == (left < 3)) }
    let digits = Tube.Screen.dots(of: "100%")
    precondition(digits.count > 40 && digits.count < 300 && digits.allSatisfy { $0.x >= 0 && $0.x < 40 && $0.y >= 0 && $0.y < 14 }) // three layers of them fit the buffer

    let many = Breach.parts.flatMap(\.names).map(\.name).filter { $0 != "drops" && $0 != "cubes" }.joined(separator: ",")
    for _ in 0..<50 { // only what is off comes through, and nothing that takes the mouse
        let breach = Breach.new(on: [.bolts, .sand], frame: .wave, parts: many)!
        precondition(breach.toys.count == 2 && Set(breach.toys).isDisjoint(with: [.bolts, .sand, .drops, .cubes]) && breach.frame != .wave)
    }
    precondition(Breach.new(on: Toy.allCases, frame: .wave, parts: many)!.toys.isEmpty)
    precondition(Breach.usual == "bolts,frame.wave,frame.spectrum,frame.heat,frame.level,frame.clash,frame.scope,wall.wave,wall.figure" && Toy.chosen(defaultSettings["toy"] as? String) == [.bolts])
    precondition(Breach.new(on: [.sand], frame: .wave, parts: "sand,cubes,frame.wave,wall.figure") == Breach(toys: [.cubes], frame: nil))
    precondition(Breach.new(on: [.sand], frame: .wave, parts: "sand,frame.wave,wall.figure") == nil)
    precondition(Breach.wall(under: "wave", parts: "wall.wave,wall.figure", track: 7) == "figure" && Breach.wall(under: "wave", parts: "sand,wall.wave", track: 7) == nil)

    // Rumble below hearing, a constant, noise, silence and broken samples: the loudest note is a real one or there is none.
    let odd: [(Int) -> Float] = [{ sin(2 * .pi * 9 * Float($0) / 48000) }, { 0.5 + 0.4 * sin(2 * .pi * 21 * Float($0) / 48000) }, { _ in 0.7 }, { _ in .random(in: -1...1) }, { _ in 0 },
                                 { $0 % 700 == 0 ? .nan : 0.3 }, { $0 % 900 == 0 ? .infinity : -0.3 }, { $0 % 500 == 0 ? 1e30 : 0 }, { $0 % 4096 < 2048 ? 1 : -1 }]
    for sound in odd {
        for block in 0..<60 {
            let samples = (0..<1024).map { sound(block * 512 + $0 / 2) }
            samples.withUnsafeBufferPointer { meters.feed($0, channels: 2, rate: 48000) }
            precondition(meters.loudest.hertz == 0 || MetersView.note(meters.loudest.hertz).count >= 2)
        }
        precondition(meters.loudness.isFinite && meters.needle.isFinite)
    }
    // A second of bass, then a hiss: each keeps its own tone in the sound that is kept.
    for block in 0..<110 {
        let samples = (0..<1024).map { (block * 512 + $0 / 2) }.map { 0.5 * sin(2 * .pi * (block < 94 ? 60 : 9000) * Float($0 % 48000) / 48000) }
        samples.withUnsafeBufferPointer { meters.feed($0, channels: 2, rate: 48000) }
    }
    precondition(meters.tone(at: meters.written - 12000) < 0.65 && meters.tone(at: meters.written - 1000) > 0.9)
    precondition(MetersView.note(440) == "A4" && MetersView.note(261.6) == "C4" && MetersView.note(30) == "B0")

    // The same sound in both channels is a bright diagonal from the lower left to the upper right, dark beside it.
    if let gpu = MetersView.gpu, let commands = MetersView.queue?.makeCommandBuffer() {
        let all = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 256, mipmapped: false)
        (all.usage, all.storageMode) = (.renderTarget, .shared)
        let target = gpu.makeTexture(descriptor: all)!, mono = (0..<807).map { SIMD2<Float>(repeating: sin(Float($0) / 20)) }
        Beam(gpu)!.draw(mono, .init(repeating: [1, 1, 1], count: Beam.parts + 1), energy: 5, reach: [70, 70], pass: 0.016, into: target, commands)
        commands.commit()
        commands.waitUntilCompleted()
        func light(_ x: Int, _ y: Int) -> UInt8 { var dot: [UInt8] = [0, 0, 0, 0]; target.getBytes(&dot, bytesPerRow: 1024, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0); return dot[1] }
        precondition(light(178, 77) > 150 && light(78, 177) > 150 && light(78, 78) < 100 && light(178, 178) < 100)
    }


    // Every figure has a place for each point of the straight line, leaves no holes, and stays on the screen.
    let wall = SIMD2<Float>(1710, 1107), flat = Sketch.flat(wall)
    let figures = Shapes.all.flatMap { one in stride(from: Float(0), to: 1.9, by: 0.19).flatMap { time in [Float(0), 1].map { Shapes.figure(one.0, wall, since: time, hop: $0) } } }
    let solids = Shapes.calms.flatMap { one in (0..<300).map { Shapes.calm(one.0, wall, turn: Float($0) * 0.2, loud: 1, hop: 1) } }
    for shape in figures + solids {
        precondition(shape.count == flat.count && shape.allSatisfy { abs($0.x) < 890 && abs($0.y) < 530 })
        precondition(zip(shape, shape.dropFirst()).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 8 })
        precondition(Sketch.mix(flat, shape, 0) == flat)
    }
    // The solids of a calm track are closed, in their shape and in the sound on them, and do not leave the line's lane.
    precondition(solids.allSatisfy { hypot($0[0].x - $0.last!.x, $0[0].y - $0.last!.y) < 0.1 && $0.allSatisfy { abs($0.y) < 457 } })
    var sound = (0..<800).map { SIMD2<Float>(repeating: sin(Float($0) * 0.37)) }, tones = (0..<800).map { UInt8($0 / 4) }
    let open = sound
    Sketch.close(&sound, &tones, 1)
    precondition(abs(sound[799].x - sound[0].x) < 0.001 && tones[799] == tones[0] && sound[..<700] == open[..<700])
    // The formulas work with the tone that sounds, their numbers are right, and each has its room.
    let chord = (0..<Formula.span).map { (i: Int) -> Float in let t = 2 * Float.pi * Float(i) / 48000; return 0.5 * sin(55 * t) + 0.2 * sin(95 * t) }
    let tone = Formula.strongest(Formula.spectrum(chord), 48000, 40, 250)
    precondition(abs(tone.hertz - 55) < 0.6 && abs(tone.high - 0.5) < 0.03)
    let courses = Formula.courses(.init(high: 0.5, hertz: 55)), printed = courses.joined().joined(separator: " ")
    precondition(printed.contains("T≈18.2") && printed.contains("λ≈6.24"))
    for text in (courses + Formula.courses(.init(high: 9.99, hertz: 4987))).joined() {
        let set = Formula.set(text)
        precondition(set.wide <= Formula.widest + 1 && set.up + set.down < 115 && set.signs.allSatisfy { !$0.shape.isEmpty && $0.wide > 0 && $0.high > 0 }, text)
    }
    precondition(Typeset("ωπαβλ∞√≈-·12AfhT", 38).signs.count == 16 && Typeset("\\frac{1}{[f]}", 38).signs.map(\.name) == ["1", "bar", "f", "frame"])
    // The wound line's middle leaves the centre at the tone, the columns come to the area 2, the butterfly stays in sight, and the figure is the one in the formula.
    precondition(hypot(Plot.weight(3).x, Plot.weight(3).y) > 0.24 && hypot(Plot.weight(2).x, Plot.weight(2).y) < 0.02 && Plot.flight.allSatisfy { abs($0.x) < 25 && abs($0.y) < 32 && $0.z > 0 && $0.z < 55 })
    precondition(Plot.columns(2).count == 4 && Plot.columns(2.5).count == 8 && abs(Plot.columns(6).reduce(0, +) * .pi / 64 - 2) < 0.001 && courses.count == 11)
    precondition((0..<Plot.pendulums).allSatisfy { Plot.swing($0, 0) == 1 && abs(Plot.swing($0, Plot.meeting) - 1) < 0.001 } && abs(Plot.swing(0, Plot.meeting / 4)) < 0.01 && Plot.swing(1, Plot.meeting / 4) > 0.99)
    // Wound sound shows the other tones too; the second color is not the first one's neighbour.
    let mates = Formula.mates(Formula.spectrum(chord), 48000, .init(high: 0.2, hertz: 95)), blend = (0..<256).map { SIMD3<Float>(Float($0), 40, 255 - Float($0)) }
    precondition(mates.count == 2 && abs(mates[0].x * 95 - 55) < 1.5 && mates[0].y == 1 && Formula.mates(Formula.spectrum(chord), 48000, .init(high: 0.5, hertz: 41)).isEmpty)
    precondition(hypot(Plot.weight(2.25, [[0.75, 1]]).x, Plot.weight(2.25, [[0.75, 1]]).y) > 0.1 && Formula.mate(blend, of: blend[230], last: 230) == 90 && Formula.mate(blend, of: blend[100], last: 240) == 240)
    precondition(Plot.knot(440) == (3, 2) && Plot.knot(55) == (3, 2) && Plot.knot(466.2) == (4, 3) && printed.contains("\\sin(3t)"))
    precondition(Formula.pace(0) == 1 && Formula.pace(120) == 1 && Formula.pace(174) > 1.5 && Formula.pace(80) < 0.7 && Formula.pace(400) == 2)
    precondition(Typeset.kept(["T", "=", "1", "bar", "f", "frame"], ["T", "=", "1", "bar", "5", "5"]).map(\.new) == [0, 1, 2, 3])
    // All effects ask one palette: two questions in a frame get the same answer, a new heat comes in gently, and after a pause nobody is late.
    let dye = Dye(), faded = dye.now(nil, nil, at: 10) { Heat(0) }
    precondition(dye.now(nil, nil, at: 10.001) { Heat(1) } == faded)
    let soft = dye.now(nil, nil, at: 10.02) { Heat(1) }, blazing = FrameLayers.burn(FrameLayers.tones(of: nil), Heat(1))
    precondition(soft != faded && soft != blazing && zip(dye.now(nil, nil, at: 20, { Heat(1) }), blazing).allSatisfy { ($0 - $1).max() < 3 && ($1 - $0).max() < 3 })
    precondition((0...10).allSatisfy { Dye.near(blazing, Float($0) / 10, 1).max() > 250 && Dye.near(blazing, Float($0) / 10, 0).max() >= 89 })
    // The change of tracks begins and ends with the line as it was, has the dot between, and nothing in it jumps.
    var before = Sketch.roll(0.8, 0)
    precondition(before == (0.8, 1) && abs(Sketch.roll(1, Sketch.turn - 0.01).x) < 0.001 && abs(Sketch.roll(1, Sketch.rolled).high - 1) < 0.01 && Sketch.roll(1, Sketch.rolled).x == 1)
    for i in 1...1700 { let now = Sketch.roll(0.8, Float(i) / 1000); precondition(abs(now.x - before.x) < 0.02 && abs(now.high - before.high) < 0.02 && now.high < 1.3); before = now }
    precondition(!Sketch.due(19, every: 20, nil, beat: 0.4) && Sketch.due(21, every: 20, nil, beat: 0.4) && !Sketch.due(21, every: 20, 3, beat: 0.4) && Sketch.due(21, every: 20, 6.3, beat: 0.4) && Sketch.due(31, every: 20, 3, beat: 0.4) && Sketch.chosen("", after: ["eye"]) == nil && Sketch.chosen("eye,skull", after: ["skull"]) == "eye" && Sketch.chosen("breath", of: Shapes.calms, after: ["breath"]) == "breath")
    // A figure comes again only after eight others, and all of them come.
    let everyFigure = Shapes.all.map(\.0).joined(separator: ","), seenFigures = (0..<200).reduce(into: [String]()) { past, _ in past = past + [Sketch.chosen(everyFigure, after: past.suffix(21))!] }
    precondition(Set(seenFigures).count == Shapes.all.count && (0..<190).allSatisfy { Set(seenFigures[$0..<$0 + Shapes.all.count - 2]).count == Shapes.all.count - 2 })
    // Every effect that the settings name has its film.
    let filmed = Toy.allCases.map { "toy." + $0.rawValue } + FrameLook.allCases.map { "frame." + $0.rawValue } + EdgeLook.allCases.map { "glow." + $0.rawValue } + Breach.walls.map { "wall." + $0.0 } + ["glow.smooth", "strip", "edges", "formulas", "seal", "warp", "break"]
    precondition(filmed.allSatisfy { Preview.films($0).count == 1 } && Preview.films("frame.all").count == FrameLook.allCases.count)
    precondition(Tube.Screen.dimmed(0xFF80FF40, 0.5) == 0xFF407F20 && Tube.Screen.dimmed(0x12345678, 1) == 0x12345678)
    // The string is taken by a pointer that touches it, not by one beside it, slips off when it is pulled too far, rings and comes to rest.
    var string = Pluck()
    string.step(0.016, wide: 1710, hand: [780, 90]) { true }
    string.step(0.016, wide: 1710, hand: [800, 90]) { true }
    precondition(!string.held && string.still)
    string.step(0.016, wide: 1710, hand: [800, 30]) { false }
    precondition(!string.held)
    for i in 0..<60 { string.step(0.016, wide: 1710, hand: [600 + Float(i) * 3, 30]) { true } }
    precondition(string.held && string.at(777) > 25) // also by one that runs along it
    for _ in 0..<60 { string.step(0.016, wide: 1710, hand: [800, -120]) { true } }
    precondition(string.held && abs(string.at(800) + 120) < 2 && string.at(700) < -30 && abs(string.at(100)) < 12)
    string.tear()
    precondition(!string.held)
    string = Pluck()
    for y in [Float(60), 30, -120] { string.step(0.016, wide: 1710, hand: [800, y]) { true } }
    string.tear()
    precondition(string.held)
    for _ in 0..<20 { string.step(0.016, wide: 1710, hand: [800, -120]) { true } }
    string.step(0.016, wide: 1710, hand: [800, -200]) { true }
    precondition(!string.held)
    var flick = Pluck()
    for y in stride(from: Float(450), through: -450, by: -300) { flick.step(0.016, wide: 1710, hand: [800, y]) { true } }
    for _ in 0..<8 { flick.step(0.016, wide: 1710, hand: [800, -460]) { true } }
    precondition(!flick.held && !flick.still) // a quick stroke makes it ring
    flick = Pluck()
    for x in [Float(800), 810] { flick.step(0.016, wide: 1710, hand: [x, 10]) { true } }
    precondition(flick.held)
    for _ in 0..<120 { flick.step(0.016, wide: 1710, hand: [810, 10]) { true } }
    precondition(!flick.held)
    var top: Float = 0
    for _ in 0..<30 { string.step(0.033, wide: 1710, hand: nil) { true }; top = max(top, string.at(800)) }
    precondition(top > 20 && top < 200)
    for _ in 0..<600 { string.step(0.016, wide: 1710, hand: nil) { true } }
    precondition(string.still)

    // The drop falls on the nearest window, rides on it, and goes on falling when another one covers its edge.
    var jelly = Jelly()
    let room = Plate(low: [0, 33], high: [1710, 1107]), low = Plate(id: 7, low: [600, 500], high: [1200, 900]), lid = Plate(id: 8, low: [700, 400], high: [1000, 600])
    func live(_ seconds: Float, _ plates: [Plate], _ hand: SIMD2<Float>? = nil) { for _ in 0..<Int(seconds * 240) { jelly.step(1 / 240, room: room, plates: plates, exit: [855, 33], hand: hand, bass: 0.5) } }
    jelly.appear(at: 855)
    live(1.2, [low])
    precondition(jelly.state == .growing)
    jelly.beat(1, kick: true)
    jelly.beat(0.3, kick: false)
    precondition(jelly.state == .growing) // born on one kick, it hangs through the next
    jelly.beat(1, kick: true)
    live(1.5, [low])
    precondition(jelly.hold == Jelly.Hold(id: 7, normal: [0, -1], along: 255) && abs(jelly.place.y - 481.4) < 0.5)
    jelly.carry(on: Plate(id: 7, low: [650, 520], high: [1250, 920]), 0.016)
    live(1, [low])
    precondition(abs(jelly.place.x - 905) < 0.5 && abs(jelly.place.y - 501.4) < 0.5)
    precondition(!Jelly.fits(jelly.hold!, low, room: room, before: [lid]) && Jelly.fits(jelly.hold!, low, room: room, before: []))
    jelly.carry(on: nil, 0.016)
    live(1.5, [])
    precondition(jelly.hold?.id == 0 && jelly.hold?.normal == [0, -1])
    // Torn off and thrown to the left it sticks to the edge of the screen; a window right under the menu bar has no room for it.
    live(0.1, [], jelly.place)
    live(0.4, [], [200, 600])
    live(0.05, [], [60, 560])
    live(0.6, [])
    precondition(jelly.hold?.normal == [1, 0] && jelly.stretch.isFinite && jelly.lean.isFinite)
    precondition(Jelly.contact(from: [855, 20], to: [855, 60], room: room, plates: [Plate(id: 9, low: [0, 33], high: [1710, 1107])]) == nil)
    jelly.shove(-5000, on: room)
    precondition(jelly.hold!.along == Jelly.size * 0.9) // pushed no further than the end of its edge
    // On the corner of a window its rim lies along the rounding and goes down the side.
    var corner = Jelly()
    corner.appear(at: 610)
    for i in 0..<1200 { if i == 200 || i == 300 { corner.beat(1, kick: true) }; corner.step(1 / 240, room: room, plates: [Plate(id: 7, low: [600, 500], high: [1200, 900], round: 20)], exit: [610, 33], hand: nil, bass: 0) }
    let tip = corner.bend([-0.785, -0.62]), foot = corner.bend([-0.34, -0.94])
    precondition(corner.hold?.id == 7 && abs(tip.x - 600) < 4 && tip.y > 515 && abs(hypot(foot.x - 620, foot.y - 520) - 20) < 0.6)
    precondition((0..<72).allSatisfy { let a = Float($0) / 72 * 2 * .pi, p = jelly.bend([cos(a), sin(a)]); return p.x > -0.1 && p.y > 32.9 }) // in the corner of the screen nothing goes into the walls
    var burst = jelly
    burst.pop()
    for _ in 0..<200 { burst.step(1 / 240, room: room, plates: [], exit: [855, 33], hand: nil, bass: 0) }
    precondition(burst.state == .hidden)
    // Thrown up it hangs on the strip.
    let strip = Plate(id: -1, low: [500, -400], high: [1200, 110], round: 16)
    precondition(Jelly.contact(from: [900, 300], to: [900, 100], room: room, plates: [strip]) == Jelly.Hold(id: -1, normal: [0, 1], along: 400))
    jelly.leave()
    live(0.6, [])
    precondition(jelly.state == .hidden && (MetersView.gpu == nil || DropView.Pond.ready))

    // The toys: which look is on, which edges can be seen, the way around a window and a string that dies down.
    precondition(Toy.chosen("cubes") == [.cubes] && Toy.chosen("cubes,sand") == [.sand, .cubes] && Toy.chosen("cubes,sand", turns: true, track: 3) == [.cubes] && Toy.chosen("wave").isEmpty && Toy.chosen("", turns: true, track: 3).isEmpty && (MetersView.gpu == nil || Stage.ready))
    let front = Plate(id: 2, low: [400, 130], high: [700, 600]), back = Plate(id: 1, low: [100, 300], high: [900, 800]), bar = Plate(id: -1, low: [500, -400], high: [1200, 60])
    let edges = Ledge.all([front, back], room: room, island: bar)
    precondition(edges.map { [$0.left, $0.right] } == [[400, 500], [500, 700], [100, 400], [700, 900]] && edges.map(\.head) == [90, 70, 90, 90] && edges.map(\.id) == [2, 2, 1, 1])
    let covered = Ledge.all([Plate(id: 3, low: [0, 33], high: [1710, 1000])], room: room, island: bar)
    precondition(covered.count == 1 && covered[0].id == 0 && covered[0].plate.low.y == room.high.y && Ledge.crowded(covered, [Plate(id: 3, low: [0, 33], high: [1710, 1000])], room: room))
    // A zoomed window leaves nothing, half of the screen leaves the floor beside it, and an empty desktop all of it.
    let zoomed = Plate(id: 3, low: [0, 34], high: [1710, 1107]), half = Plate(id: 4, low: [0, 34], high: [855, 1107])
    let beside = Ledge.all([half], room: room, island: bar)
    precondition(Ledge.all([zoomed], room: room, island: bar).isEmpty && Ledge.crowded([], [zoomed], room: room) && beside.map(\.left) == [855] && !Ledge.crowded(edges, [front, back], room: room) && !Ledge.crowded(Ledge.all([], room: room, island: bar), [], room: room))
    let lap = Stage.length(front)
    for i in 0..<400 {
        let here = Stage.around(front, lap * Float(i) / 400), next = Stage.around(front, lap * Float(i + 1) / 400 - 0.001)
        precondition(abs(hypot(here.normal.x, here.normal.y) - 1) < 0.001 && hypot(here.place.x - next.place.x, here.place.y - next.place.y) < lap / 400 + 0.01)
    }
    let bolt = Stage.jag(0.1, 5)
    precondition(bolt.count == 33 && bolt[0] == 0 && bolt[32] == 0 && bolt.allSatisfy { abs($0) < 0.25 } && Toy.allCases.filter(\.under) == [.seismograph])
    var cord = Stage.Cord(slot: 0, id: 1, x: 0)
    cord.swing = [20, 10, 5]
    for _ in 0..<400 { cord.step(0.05, pitch: 6); precondition(abs(cord.swing.x) < 21) }
    precondition(abs(cord.swing.x) < 0.01)

    // The strip stays between the menus and the icons; menus that jumped over the camera leave no room on that side.
    let free = MenuBar.room(around: [10...44, 403...477, 1215...1253, 1572...1712], notch: 187, width: 1710)
    precondition(free.left == 855 - 93.5 - 477 - 12 && free.right == 1215 - 855 - 93.5 - 12)
    precondition(MenuBar.room(around: [10...700, 950...1000, 1300...1340], notch: 187, width: 1710).right == 0)
    let verse = Chant.pieces("Louder than the dark, tonight we fly!", from: 10, to: 14)
    precondition(verse.map(\.text).joined(separator: " ") == "LOUDER THAN THE DARK TONIGHT WE FLY" && verse[0].at == 10 && verse.allSatisfy { $0.lasts > 0.27 } && verse.last!.at + verse.last!.lasts < 14)
    precondition(zip(verse, verse.dropFirst()).allSatisfy { abs($0.at + $0.lasts - $1.at) < 1e-6 } && Chant.pieces("♪ ...", from: 0, to: 9).isEmpty && Chant.pieces("a b c d e f g h", from: 0, to: 0.5).count == 1)
    for count in 1...14 { // beside the seal and its ring, inside the screen
        for (place, wide) in zip(Chant.places(.init(repeating: 4, count: count)), repeatElement(Float(4), count: count)) {
            let half = SIMD2(wide, 1) * place.size / 2, near = SIMD2(max(abs(place.spot.x) - half.x, 0), max(abs(place.spot.y) - half.y, 0))
            precondition(abs(place.spot.x) + half.x < 0.77 && abs(place.spot.y) + half.y < 0.55 && (near.x * near.x + near.y * near.y).squareRoot() > 0.36)
        }
    }
    let chant = Chant(), sheet = [LyricLine(time: 1, text: "one two three"), LyricLine(time: 4, text: "four five"), LyricLine(time: 7, text: "")]
    var flew: [String] = []
    for i in 0..<360 { // each word flies once, each line in its own way; in the calm the last line gathers, and only the drop smashes it
        let now = Double(i) / 60, before = chant.shown.count
        chant.step(1 / 60, at: now, sheet, ways: [.towards, .walls], flies: true, calm: false, left: 3, drop: false, kick: i % 30 == 24)
        if chant.shown.count > before || i % 60 == 0, let last = chant.shown.last, flew.last != last.text { flew.append(last.text); precondition(last.way == (now < 3.8 ? .towards : .walls)) }
    }
    precondition(flew == ["ONE", "TWO", "THREE", "FOUR", "FIVE"])
    for i in 0..<120 { chant.step(1 / 60, at: 7 + Double(i) / 60, sheet, ways: [.towards], flies: false, calm: true, left: 3, drop: false, kick: false) }
    precondition(chant.shown.map(\.text) == ["FOUR", "FIVE"] && chant.shown.allSatisfy { $0.way == .phrase && !$0.broken } && chant.holds > 0.9)
    chant.step(1 / 60, at: 9, sheet, ways: [.towards], flies: true, calm: true, left: 3, drop: true, kick: true)
    precondition(chant.shown.count == 2 && chant.shown.allSatisfy(\.broken))
    for i in 1..<90 { chant.step(1 / 60, at: 9 + Double(i) / 60, sheet, ways: [.towards], flies: true, calm: i < 6, left: 3, drop: false, kick: false) }
    precondition(chant.shown.isEmpty && chant.holds < 0.1)
    precondition(Chant.halves("LOUDER", .gate) == ["LOU", "DER"] && Chant.halves("DARK TONIGHT", .gate) == ["DARK", "TONIGHT"] && Chant.halves("I", .gate) == ["I", "I"] && Chant.halves("LOUDER", .bolt) == ["LOUDER"])
    let flights = Chant.flights.compactMap { Chant.Way(rawValue: $0.0) }, five = (0..<5).map { LyricLine(time: Double($0) * 2, text: "louder") }
    var flown: Set<Chant.Way> = [] // a gate shows two halves at once
    for i in 0..<600 { chant.step(1 / 60, at: Double(i) / 60, five, ways: flights, flies: true, calm: false, left: 3, drop: false, kick: false); flown.formUnion(chant.shown.map(\.way)) }
    precondition(flown == Set(flights) && flights.count == 4) // each line in the next way
    chant.clear() // a long line before a near drop: only its end that is still sung in time, and the rest once that is over
    let long = [LyricLine(time: 0, text: "one two three four five six seven eight nine ten eleven twelve")]
    chant.step(1 / 60, at: 3, long, ways: [], flies: false, calm: true, left: 1, drop: false, kick: false)
    let end = chant.shown.map(\.text), all = Chant.pieces(long[0].text, from: 0, to: 5)
    precondition(end.count <= 6 && !end.isEmpty && end.last == all.last { $0.at < 4 }?.text && end.last != all.last?.text)
    for i in 0..<120 { chant.step(1 / 60, at: 3 + Double(i) / 60, long, ways: [], flies: false, calm: true, left: 1, drop: false, kick: false) }
    precondition(chant.shown.last?.text == all.last?.text && !chant.shown.contains { $0.text == end.last })
    let flying = Island()
    (flying.track, flying.sounding, flying.folded) = (track, true, true)
    if flying.showsMeters { // in flight an alert only widens the notch
        precondition(flying.size == flying.notch && flying.shift == 0)
        flying.alert = .volume(0.5)
        precondition(flying.size == CGSize(width: flying.notch.width + 200, height: flying.notch.height) && flying.shift == 0)
    }
    let listener = Island()
    let looks = ["a", "a", "b", "", "c", "d"].map { title in // a pause, then a gap between two tracks
        track.title = title
        listener.update(track)
        return FrameLook.chosen("all", track: listener.tracks)
    }
    precondition(looks == [.spectrum, .spectrum, .heat, .heat, .level, .clash] && FrameLook.chosen("level", track: 1) == .level && FrameLook.chosen(nil, track: 1) == .wave)
    func cover(_ colors: [NSColor]) -> NSImage {
        NSImage(size: NSSize(width: 60, height: 60), flipped: false) { _ in
            for (i, color) in colors.enumerated() { color.setFill(); NSRect(x: 60 * i / colors.count, y: 0, width: 60, height: 60).fill() }
            return true
        }
    }
    let duo = FrameLayers.tones(of: cover([.init(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1), .init(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)]))
    precondition(duo[60].z > duo[60].x * 2 && duo[153].x > duo[153].z * 2 && duo[0] == .zero) // the darker blue below, red above it
    for tones in [duo, FrameLayers.tones(of: cover([.gray])), FrameLayers.tones(of: cover([.black])), FrameLayers.tones(of: nil)] {
        precondition(tones.count == 256 && zip(tones, tones.dropFirst()).allSatisfy { FrameLayers.light($0) <= FrameLayers.light($1) + 0.01 } && tones[255].min() > 150)
    }
    let air = CGSize(width: 1710, height: 1107)
    precondition(MenuBar.reachesEdge(CGRect(x: 0, y: 34, width: 1710, height: 978), of: air) && MenuBar.reachesEdge(CGRect(x: 300, y: 900, width: 400, height: 500), of: air))
    precondition(!MenuBar.reachesEdge(CGRect(x: 14, y: 34, width: 1682, height: 900), of: air) && !MenuBar.reachesEdge(CGRect(x: -900, y: 50, width: 800, height: 600), of: air)) // the second one is on another screen
    for left in stride(from: CGFloat(0), to: 900, by: 7) {
        for right in stride(from: CGFloat(0), to: 900, by: 41) {
            for (form, height) in [(MetersView.Form.full, CGFloat(110)), (.slim, 34), (.open(beside: 106.5, height: 158), 158)] {
                let reach = MetersView.reach(left: left, right: right, form), boxes = MetersView.boxes(reach: reach, form, notch: CGSize(width: 187, height: 34))
                precondition(reach.left <= left && reach.right <= right)
                for (kind, box) in boxes {
                    precondition(box.minX >= -93.5 - reach.left && box.maxX <= 93.5 + reach.right && box.width >= 56 && box.maxY <= height)
                    precondition(height < 158 || box.maxX <= -200 || box.minX >= 200) // beside the player
                    precondition(![.wave, .spectrogram].contains(kind) || box.width * 2 < CGFloat(SoundMeters.columns - 10)) // no wider than the history
                    precondition(kind == .stereo && form == .full || box.maxX <= -93.5 || box.minX >= 93.5)
                    precondition(boxes.allSatisfy { $0.key == kind || !$0.value.intersects(box) })
                }
            }
        }
    }

    func beats(per second: Float) -> Int { // in 5 seconds of a held bass note, with kicks over it
        var meter = BeatMeter(), count = 0
        for block in 0..<470 {
            let samples = (0..<1024).map { index -> Float in
                let time = Float(block * 512 + index / 2) / 48000, kick = second > 0 ? time.truncatingRemainder(dividingBy: 1 / second) : 9
                return 0.15 * sin(2 * .pi * 110 * time) + 0.6 * exp(-kick * 14) * sin(2 * .pi * 60 * kick)
            }
            samples.withUnsafeBufferPointer { meter.feed($0, channels: 2, rate: 48000) { _ in count += 1 } }
        }
        return count
    }
    // Bass between the kicks, 167 a minute: neither a slower pulse that takes both in turns nor one on the bass.
    var steady = BeatMeter()
    for block in 0..<470 {
        let samples = (0..<1024).map { index -> Float in
            let time = Float(block * 512 + index / 2) / 48000, kick = time.truncatingRemainder(dividingBy: 1 / 2.78), late = max(kick - 0.18, 0)
            return 0.15 * sin(2 * .pi * 110 * time) + 0.6 * exp(-kick * 14) * sin(2 * .pi * 60 * kick) + 0.1 * exp(-kick * 60) * sin(2 * .pi * 1500 * kick) + 0.5 * exp(-late * 6) * sin(2 * .pi * 55 * late)
        }
        samples.withUnsafeBufferPointer { steady.feed($0, channels: 2, rate: 48000) { _ in } }
    }
    let turns = steady.pulse!.phase * 2.78
    precondition(abs(1 / steady.pulse!.period - 2.78) < 0.03 && abs(turns - turns.rounded()) < 0.08)
    // The pictures wait for headphones, but only as long as the sound needs beyond their own time.
    precondition(LiveWave.delay(0.04, shift: 0) == 0 && abs(LiveWave.delay(0.2, shift: 0.03) - 0.185) < 1e-6 && LiveWave.delay(5, shift: 0) == 1 && LiveWave.delay(0.1, shift: -0.2) == 0)
    precondition(abs(LiveWave.lead(0.013, shift: 0) - 0.032) < 1e-6 && LiveWave.lead(0.2, shift: 0) == 0 && LiveWave.lead(0, shift: -1) == 0.08)
    // Kicks twice a second for eight seconds, then only the bass: each is foreseen shortly before it comes, and one at most in vain.
    var seer = BeatMeter(), soon: [Double] = []
    for block in 0..<2400 {
        let samples = (0..<256).map { index -> Float in
            let time = Float(block * 256 + index) / 48000, kick = time < 8.2 ? time.truncatingRemainder(dividingBy: 0.5) : 9
            return 0.15 * sin(2 * .pi * 110 * time) + 0.6 * exp(-kick * 14) * sin(2 * .pi * 60 * kick)
        }
        samples.withUnsafeBufferPointer { seer.feed($0, channels: 1, rate: 48000) { _ in } }
        if seer.foresees(0.032) != nil { soon.append(Double(block + 1) * 256 / 48000) }
    }
    precondition(soon.count > 6 && soon.filter { $0 > 8.2 }.count <= 1 && soon.allSatisfy { let early = (($0 * 2).rounded(.up) - $0 * 2) / 2; return early > 0.005 && early < 0.045 }, "\(soon)")
    // A broken beat over two bars, 110 a minute, one of them left out: after ten seconds nearly all of it is foreseen, and hardly anything else.
    let step = 60.0 / 110, places = [0, 1, 2.5, 3, 4, 5, 5.5, 6.5, 7].map { $0 * step }
    var breaks = BeatMeter(), noticed: [Double] = [], foretold: [Double] = []
    for block in 0..<4500 {
        let now = Double(block) * 256 / 48000
        let samples = (0..<256).map { index -> Float in
            let time = (now + Double(index) / 48000).truncatingRemainder(dividingBy: 8 * step), kick = Float(time - places.last { $0 <= time }!)
            return 0.6 * exp(-kick * 14) * sin(2 * .pi * 60 * kick) + 0.2 * exp(-kick * 70) * sin(2 * .pi * 1500 * kick)
        }
        samples.withUnsafeBufferPointer { breaks.feed($0, channels: 1, rate: 48000) { _ in if now > 10 { noticed.append(now) } } }
        if breaks.foresees(0.032) != nil, now > 10 { foretold.append(now) }
    }
    let ready = noticed.filter { beat in foretold.contains { beat - $0 > -0.011 && beat - $0 < 0.08 } }.count
    precondition(noticed.count > 14 && ready * 10 >= noticed.count * 8 && foretold.count - ready <= 4, "\(ready) of \(noticed.count), told \(foretold.count)")
    precondition(abs(beats(per: 2) - 10) <= 1 && abs(beats(per: 2.9) - 14) <= 1 && abs(beats(per: 3.7) - 18) <= 1 && beats(per: 0) <= 1)

    let forecast = #"{"current":{"temperature_2m":-3.6,"weather_code":73},"hourly":{"precipitation_probability":[10,null,55]}}"#
    precondition(try! Weather.parse(Data(forecast.utf8), place: "X") == Weather(place: "X", temperature: -4, symbol: "cloud.snow.fill", rainChance: 55))

    precondition(Welcome.isDue(nil) && Welcome.isDue(["NSWindow Frame": 1]) && !Welcome.isDue(["welcomed": true]) && !Welcome.isDue(["toy": "sand"]) && Welcome.isDue(["welcomed": false, "toy": "sand"]))
    let words = LyricLine.parse("[ar: X]\n[00:12.50] one\n[01:02.00][00:20.00]two\r\n[00:30.00]\nno time")
    precondition(words == [.init(time: 12.5, text: "one"), .init(time: 20, text: "two"), .init(time: 30, text: ""), .init(time: 62, text: "two")])
    func timed(_ shift: Double) -> [LyricLine] { (0..<9).map { LyricLine(time: Double($0) * 3 + shift, text: "line \(["a", "b", "c"][$0 % 3])\(["x", "y", "z"][$0 / 3])") } }
    precondition(LyricLine.agreed([timed(-0.7), timed(0), timed(0.1), timed(0.1), timed(3)]) == timed(0.1) && LyricLine.agreed([]).isEmpty && LyricLine.agreed([timed(0), [LyricLine(time: 5, text: "another")]]) == timed(0))
    // The time of each word: syllables join, a pause makes an empty line, and such a version is taken before a nearer one without them.
    let yaml = "version: '1.0'\nlines:\n- text: \"Two sum\\\"mers \"\n  start_ms: 1000\n  end_ms: 2500\n  words:\n  - text: 'Two '\n    start_ms: 1050\n  - text: sum\n    start_ms: 1500\n  - text: 'mers '\n    start_ms: 1700\n- text: it''s 夜に\n  start_ms: 9000\n  end_ms: 9900\n  words:\n  - text: 'it''s '\n    start_ms: 9000\n  - text: 夜\n    start_ms: 9400\n  - text: に\n    start_ms: 9700\n"
    let timedWords = LyricLine.parse(file: yaml)
    precondition(timedWords.map(\.time) == [1, 2.5, 9] && timedWords[0].text == "Two sum\"mers" && timedWords[1].text.isEmpty)
    precondition(timedWords[0].words == [.init(time: 1.05, text: "Two"), .init(time: 1.5, text: "summers")] && timedWords[2].words.map(\.text) == ["it's", "夜", "に"] && LyricLine.parse(file: "lines:\n- text: |\n").isEmpty)
    precondition(Chant.pieces("", from: 1, to: 2.5, sung: timedWords[0].words) .map { "\($0.text) \($0.at) \(($0.lasts * 100).rounded())" } == ["TWO 1.05 45.0", "SUMMERS 1.5 100.0"])
    let found = try! JSONSerialization.data(withJSONObject: [["duration": 180, "syncedLyrics": "[00:01.40]Two summers\n[00:09.40]it's"], ["duration": 181, "syncedLyrics": "[00:01.40]Two summers\n[00:09.40]it's", "lyricsfile": yaml], ["duration": 186, "lyricsfile": yaml.replacing("1000", with: "3000")]])
    precondition(try! LyricLine.pick(found, duration: 180) == timedWords && LyricLine.pick(found, duration: 175) == timedWords)
    let holed = LyricLine(time: 5, text: "late one", words: [.init(time: 5, text: "late"), .init(time: 21, text: "one")]), after = LyricLine(time: 29, text: "next", words: [.init(time: 29, text: "next")])
    precondition(LyricLine.mended([holed, after], by: [[.init(time: 5, text: "Late one")], [.init(time: 25.5, text: "Late one!"), .init(time: 60, text: "late one")]]) == [.init(time: 25.5, text: "late one"), after])
    precondition(LyricLine.mended([holed, after], by: [[.init(time: 5.1, text: "late one"), .init(time: 60, text: "late one")]]) == [holed, after])
    let blended = Data(#"[{"duration":212,"syncedLyrics":"[00:01.00]other"},{"duration":220,"syncedLyrics":"[00:03.00]it"},{"duration":219.97,"syncedLyrics":"[00:03.00]it"}]"#.utf8) // a player that blends says 214.97 of 219.97
    precondition(try! LyricLine.pick(blended, duration: 214.97).first?.text == "it" && LyricLine.pick(blended, duration: 212.4).first?.text == "other")
    // The same line in a slow song and in a fast one with long pauses.
    let slow = Chant.pace((0..<9).map { LyricLine(time: Double($0) * 6, text: "nothing but the morning sun") }), fast = Chant.pace((0..<9).map { LyricLine(time: Double($0 / 2) * 6 + Double($0 % 2) * 1.2, text: "nothing but the morning sun") })
    precondition(Chant.pieces("a \u{43E}\u{434}\u{438}\u{43D}\u{43E}\u{43A}\u{43E} \u{5B}", from: 0, to: 9).map(\.lasts).reduce(0, +) > 0.8 && slow > 0.2 && fast < 0.06 && Chant.pieces("nothing but the morning sun", from: 0, to: 6, pace: fast).map(\.lasts).reduce(0, +) < 1.3)
    precondition(LyricLine.names("Song (feat. B)", "A, B") == [["Song (feat. B)", "A, B"], ["Song", "A, B"], ["Song", "A"]] && LyricLine.names("Song", "A") == [["Song", "A"]])
    let songs = Data(#"[{"duration":200,"syncedLyrics":"[00:01.00]long"},{"duration":181.5,"syncedLyrics":"[00:01.00]near"},{"duration":180,"syncedLyrics":null}]"#.utf8)
    precondition(LyricLine.names("A - Song (Official Video)", "Label", web: true) == [["Song (Official Video)", "A"], ["Song", "A"], ["A - Song (Official Video)", "Label"]] && LyricLine.names("Song", "A - Topic", web: true) == [["Song", "A"]])
    precondition(LyricsFeed.isBrowser("com.google.Chrome.app.x", among: ["com.google.Chrome"]) && LyricsFeed.isBrowser("com.apple.WebKit.GPU", among: []) && !LyricsFeed.isBrowser("com.spotify.client", among: ["com.google.Chrome"]))
    precondition(try! LyricLine.pick(songs, duration: 180).first?.text == "near" && LyricLine.pick(songs, duration: 190).isEmpty)
    precondition(LyricLine.plain("Song - Remastered 2011") == "Song" && LyricLine.plain("Song (feat. X)") == "Song" && LyricLine.plain("(I) Song") == "(I) Song")
    let song = Track(title: "T", artist: "A", duration: 100, elapsed: 0, rate: 0, timestamp: 0)
    func sung(_ at: Double) -> [String] { var song = song; song.elapsed = at; return Tube.words(song, words, at: .now) }
    precondition(sung(1) == ["T - A", "one"] && sung(13) == ["one", "two"] && sung(31) == ["...", "two"] && sung(70) == ["two", ""] && Tube.words(song, [], at: .now) == ["T - A", ""])

    let report = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Buds":{"device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%"}},{"Mouse":{"device_batteryLevelMain":"9%"}},{"Old":{}}]}]}"#.utf8)
    let block = Stage.outline(NSCursor(image: NSImage(size: NSSize(width: 20, height: 12), flipped: true) { _ in NSColor.black.setFill(); NSRect(x: 4, y: 0, width: 10, height: 12).fill(); return true }, hotSpot: NSPoint(x: 4, y: 0)))
    precondition(block.count > 20 && block.allSatisfy { p in let out: Float = max(max(-p.x, p.x - 10), max(-p.y, p.y - 12)); return out > 0 && out < 2.2 })
    precondition(OutputDevice.charge(of: "Buds", in: report) == 75 && OutputDevice.charge(of: "Mouse", in: report) == 9)
    precondition(OutputDevice.charge(of: "Old", in: report) == nil && OutputDevice.charge(of: "None", in: Data()) == nil)
    print("ok")
}

if CommandLine.arguments.contains("--self-test") { selfTest(); exit(0) }

signal(SIGPIPE, SIG_IGN) // writing to a dead helper must not kill the app
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
