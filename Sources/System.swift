import AppKit
import AudioToolbox
import IOKit.ps

// MARK: - Now playing

struct Track: Decodable, Equatable {
    var title: String, artist: String
    var duration: Double, elapsed: Double, rate: Double, timestamp: Double
    var art: String?
    var app: String?
    var podcast: Bool?
    var shuffle: Int?
    var repeats: Int?

    var isPlaying: Bool { rate > 0 }

    func position(at now: Date) -> Double {
        let live = elapsed + max(0, now.timeIntervalSince1970 - timestamp) * rate
        return duration > 0 ? min(max(live, 0), duration) : max(live, 0)
    }
}

final class NowPlaying {
    enum Command: Int { case toggle = 2, next = 4, previous = 5, shuffle = 6, repeats = 7 }

    private let input = Pipe()
    private let process = Process()
    private var buffer = Data()

    init(onChange: @escaping (Track) -> Void) {
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [
            "-MDynaLoader", "-e",
            #"my $h=DynaLoader::dl_load_file($ARGV[0]) or die DynaLoader::dl_error(); DynaLoader::dl_install_xsub("main::go",DynaLoader::dl_find_symbol($h,"notchcore_main")); go()"#,
            Bundle.main.bundlePath + "/Contents/Frameworks/nowplaying.dylib",
        ]
        process.standardInput = input
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.buffer.append(data)
                while let end = self.buffer.firstIndex(of: 10) {
                    let line = self.buffer[..<end]
                    if let track = try? JSONDecoder().decode(Track.self, from: line) { onChange(track) }
                    self.buffer = Data(self.buffer[(end + 1)...])
                }
            }
        }
        do { try process.run() } catch { NSLog("Notchcore: now playing helper failed: \(error)") }
    }

    func send(_ command: Command) { write("\(command.rawValue)") }
    func seek(to seconds: Double) { write("s\(Int(seconds))") }

    private func write(_ line: String) {
        guard process.isRunning else { return }
        try? input.fileHandleForWriting.write(contentsOf: Data("\(line)\n".utf8))
    }
}

// MARK: - Battery

struct Battery: Equatable {
    var percent: Int
    var pluggedIn: Bool

    static func current() -> Battery? {
        let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef]
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let percent = info[kIOPSCurrentCapacityKey] as? Int else { continue }
            return Battery(percent: percent, pluggedIn: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    var symbol: String { pluggedIn ? "battery.100percent.bolt" : "battery.\((percent + 12) / 25 * 25)percent" }

    /// Worth interrupting the user: the charger changed, the battery filled up, or the charge just fell to 20 or 10 percent.
    static func shouldAlert(from old: Battery, to new: Battery) -> Bool {
        if old.pluggedIn != new.pluggedIn || (new.pluggedIn && old.percent < 100 && new.percent == 100) { return true }
        return !new.pluggedIn && [20, 10].contains { old.percent > $0 && new.percent <= $0 }
    }

    static func observe(_ onChange: @escaping () -> Void) {
        batteryChanged = onChange
        let source = IOPSNotificationCreateRunLoopSource({ _ in batteryChanged() }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }
}
private var batteryChanged: () -> Void = {} // a C callback cannot capture

// MARK: - Sound output

struct OutputDevice: Identifiable, Equatable {
    var id: AudioObjectID
    var name: String
    var wireless: Bool

    /// The charge of a connected Bluetooth device, or the lower of its two earbuds.
    static func charge(of name: String, in report: Data) -> Int? {
        let root = try? JSONSerialization.jsonObject(with: report) as? [String: Any]
        let devices = (root?["SPBluetoothDataType"] as? [[String: Any]])?.first?["device_connected"] as? [[String: [String: Any]]]
        guard let device = devices?.compactMap({ $0[name] }).first else { return nil }
        func percent(_ key: String) -> Int? { (device["device_batteryLevel" + key] as? String).flatMap { Int($0.prefix { $0.isNumber }) } }
        return percent("Main") ?? [percent("Left"), percent("Right")].compactMap { $0 }.min()
    }

    func readCharge(_ done: @escaping (Int?) -> Void) {
        let name = name
        DispatchQueue.global(qos: .utility).async {
            let profiler = Process(), output = Pipe()
            profiler.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            profiler.arguments = ["SPBluetoothDataType", "-json"]
            profiler.standardOutput = output
            profiler.standardError = FileHandle.nullDevice
            guard (try? profiler.run()) != nil else { return }
            let charge = Self.charge(of: name, in: output.fileHandleForReading.readDataToEndOfFile())
            DispatchQueue.main.async { done(charge) }
        }
    }
}

final class SoundOutput {
    private var device = AudioObjectID(0)
    private var observed: Set<AudioObjectID> = []
    private let onVolume: (Float) -> Void
    private let onDevice: (OutputDevice) -> Void

    init(onVolume: @escaping (Float) -> Void, onDevice: @escaping (OutputDevice) -> Void) {
        self.onVolume = onVolume
        self.onDevice = onDevice
        listen(AudioObjectID(kAudioObjectSystemObject), Self.defaultDevice) { [weak self] in self?.switchDevice(announce: true) }
        switchDevice(announce: false)
    }

    private static let defaultDevice = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    private static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let mute = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
    private static let name = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func listen(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress, _ block: @escaping () -> Void) {
        var property = property
        AudioObjectAddPropertyListenerBlock(object, &property, .main) { _, _ in block() }
    }

    private func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var property = property, value = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func write<T: BitwiseCopyable>(_ property: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var property = property, value = value
        return AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private func describe(_ id: AudioObjectID) -> OutputDevice? {
        guard let name = read(id, Self.name, Unmanaged<CFString>?.none) ?? nil else { return nil }
        let transport = read(id, Self.address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal), UInt32(0))
        let wireless = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport)
        return OutputDevice(id: id, name: name.takeRetainedValue() as String, wireless: wireless)
    }

    var current: AudioObjectID { device }

    /// Devices the user can pick, without the hidden ones that apps create for themselves.
    func outputs() -> [OutputDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = Self.address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids) == noErr else { return [] }
        let usable = Self.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioDevicePropertyScopeOutput)
        let hidden = Self.address(kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal)
        return ids.filter { (read($0, usable, UInt32(0)) ?? 0) != 0 && (read($0, hidden, UInt32(0)) ?? 0) == 0 }.compactMap(describe)
    }

    func select(_ id: AudioObjectID) {
        var property = Self.defaultDevice, id = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &id)
    }

    /// Returns the new level, or nil when the device has no volume control (HDMI, some interfaces).
    func step(up: Bool, steps: Float) -> Float? {
        guard let level = read(device, Self.volume, Float(0)) else { return nil }
        let new = stepped(level, up: up, steps: steps)
        guard write(Self.volume, new) else { return nil }
        _ = write(Self.mute, UInt32(0))
        return new
    }

    /// Returns the level now heard, or nil when the device cannot be muted.
    func toggleMute() -> Float? {
        guard let muted = read(device, Self.mute, UInt32(0)), write(Self.mute, UInt32(muted == 0 ? 1 : 0)) else { return nil }
        return muted == 0 ? 0 : read(device, Self.volume, Float(0))
    }

    private func switchDevice(announce: Bool) {
        guard let new = read(AudioObjectID(kAudioObjectSystemObject), Self.defaultDevice, AudioObjectID(0)), new != 0, new != device else { return }
        device = new
        // Swift cannot remove a listener block, so each device is observed once and events from the others are ignored.
        if observed.insert(new).inserted {
            for property in [Self.volume, Self.mute] {
                listen(new, property) { [weak self] in
                    guard let self, self.device == new else { return }
                    let muted = (self.read(new, Self.mute, UInt32(0)) ?? 0) != 0
                    if let level = self.read(new, Self.volume, Float(0)) { self.onVolume(muted ? 0 : level) }
                }
            }
        }
        if announce, let output = describe(new) { onDevice(output) }
    }
}
