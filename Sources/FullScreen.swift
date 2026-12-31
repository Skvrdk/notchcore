import AppKit

/// macOS has no public way to ask whether a full-screen space is showing, so this asks the window server.
/// Comparing window sizes instead would mistake a merely zoomed window for full screen.
enum FullScreen {
    private static let spaces: (() -> [[String: Any]])? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let connection = dlsym(library, "SLSMainConnectionID"), let copy = dlsym(library, "SLSCopyManagedDisplaySpaces") else { return nil }
        let id = unsafeBitCast(connection, to: (@convention(c) () -> Int32).self)()
        let list = unsafeBitCast(copy, to: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)
        return { list(id)?.takeRetainedValue() as? [[String: Any]] ?? [] }
    }()

    static func isShowing(on screen: NSScreen) -> Bool {
        let number = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
        let id = CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        return isShowing(in: spaces?() ?? [], display: id)
    }

    /// Displays that share their spaces are listed once, under the name "Main".
    static func isShowing(in displays: [[String: Any]], display id: String?) -> Bool {
        let display = displays.first { $0["Display Identifier"] as? String == id } ?? displays.first
        return (display?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }
}
