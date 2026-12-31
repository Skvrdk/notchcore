import AppKit

/// Handles the volume and brightness keys itself, so macOS never shows its own overlay for them.
/// Any key it cannot act on is passed through and works as usual.
final class MediaKeys {
    enum Key: Int { case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 } // NX_KEYTYPE_*

    private let sound: SoundOutput
    private let show: (IslandAlert) -> Void
    private var tap: CFMachPort?
    private var swallowed: Set<Key> = []

    init(sound: SoundOutput, show: @escaping (IslandAlert) -> Void) {
        self.sound = sound
        self.show = show
    }

    /// Asks for Accessibility access if it is missing, then waits for the user to grant it.
    func start() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt), install() { return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            if AXIsProcessTrusted(), self.install() { timer.invalidate() }
        }
    }

    private func install() -> Bool {
        // Only system-defined events (media keys) are requested: ordinary typing never reaches the app.
        let mask = CGEventMask(1 << NSEvent.EventType.systemDefined.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            let keys = Unmanaged<MediaKeys>.fromOpaque(context!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = keys.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if let event = NSEvent(cgEvent: event), keys.handle(event) {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    /// Returns true when the key was handled and macOS must not see it.
    func handle(_ event: NSEvent) -> Bool {
        guard event.type == .systemDefined, event.subtype.rawValue == 8, let key = Key(rawValue: event.data1 >> 16 & 0xFFFF) else { return false }
        guard event.data1 >> 8 & 0xFF == 0xA else { return swallowed.remove(key) != nil } // key up follows its key down
        let option = event.modifierFlags.contains(.option), shift = event.modifierFlags.contains(.shift)
        if option && !shift { return false } // opens System Settings
        guard setting(key == .brightnessUp || key == .brightnessDown ? "hudBrightness" : "hudVolume") else { return false }
        guard let alert = perform(key, steps: option && shift ? 64 : 16) else { return false }
        swallowed.insert(key)
        show(alert)
        return true
    }

    private func perform(_ key: Key, steps: Float) -> IslandAlert? {
        switch key {
        case .volumeUp, .volumeDown: sound.step(up: key == .volumeUp, steps: steps).map(IslandAlert.volume)
        case .mute: sound.toggleMute().map(IslandAlert.volume)
        case .brightnessUp, .brightnessDown: Brightness.step(up: key == .brightnessUp, steps: steps).map(IslandAlert.brightness)
        }
    }
}

/// The next mark on a scale of `steps` divisions, as the system keys do it.
func stepped(_ level: Float, up: Bool, steps: Float) -> Float {
    min(max(((level * steps).rounded() + (up ? 1 : -1)) / steps, 0), 1)
}

/// Built-in display only. macOS has no public API for this.
enum Brightness {
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let get = dlsym(library, "DisplayServicesGetBrightness")
        .map { unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self) }
    private static let set = dlsym(library, "DisplayServicesSetBrightness")
        .map { unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self) }

    static func step(up: Bool, steps: Float) -> Float? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16), count = UInt32(0), level = Float(0)
        guard let get, let set, CGGetActiveDisplayList(16, &displays, &count) == .success,
              let display = displays.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              get(display, &level) == 0 else { return nil }
        level = stepped(level, up: up, steps: steps)
        return set(display, level) == 0 ? level : nil
    }
}
