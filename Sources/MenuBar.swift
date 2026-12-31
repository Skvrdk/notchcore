import AppKit

/// Finds the free space in the menu bar on both sides of the camera: between the front app's menus and the icons on the right.
/// Also sees whether a window lies right under it.
final class MenuBar {
    /// Called on the main queue with the free points to the left and to the right of the notch, whether a window is under them,
    /// and whether one reaches the edge of the screen.
    var onChange: (CGFloat, CGFloat, Bool, Bool) -> Void = { _, _, _, _ in }
    private let queue = DispatchQueue(label: "local.notchcore.menubar", qos: .userInitiated)
    private var timer: Timer?
    private var screen = CGRect.zero, notch: CGFloat = 0
    /// Used only on `queue`: kept while an app is too busy to tell where its menus are.
    private var menus: [ClosedRange<CGFloat>]?

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            // The menus change a moment after the app does.
            for delay in [0, 0.1, 0.3] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if self?.timer != nil { self?.measure() } } }
        }
    }

    /// macOS does not tell when icons come and go, so this looks twice a second while the strip needs it.
    func watch(_ on: Bool, screen: CGRect, notch: CGFloat) {
        (self.screen, self.notch) = (screen, notch)
        guard on != (timer != nil) else { return }
        timer?.invalidate()
        timer = on ? Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.measure() } : nil
        if on { measure() }
    }

    private func measure() {
        let app = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier, screens = NSScreen.screens.map(\.frame), screen = screen, notch = notch
        queue.async { [weak self] in
            guard let self else { return }
            if let app, let found = Self.menus(of: app, on: screens) { menus = found }
            // Without the Accessibility permission the menus are unknown, so nothing is risked on their side.
            let taken = menus ?? [0...(screen.width - notch) / 2]
            let windows = Self.windows(on: screen), room = Self.room(around: taken + windows.icons, notch: notch, width: screen.width)
            let middle = screen.width / 2, left = min(room.left, MetersView.limit), right = min(room.right, MetersView.limit)
            // From just under the menu bar to the end of the full strip.
            let under = CGRect(x: middle - notch / 2 - left, y: 40, width: left + notch + right, height: MetersView.height - 40)
            let covered = windows.normal.contains { $0.intersects(under) }
            let edged = windows.normal.contains { Self.reachesEdge($0, of: screen.size) }
            DispatchQueue.main.async { self.onChange(room.left, room.right, covered, edged) }
        }
    }

    /// Would the deep frame around the screen lie over this window?
    static func reachesEdge(_ window: CGRect, of screen: CGSize) -> Bool {
        let all = CGRect(origin: .zero, size: screen), seen = window.intersection(all)
        return !seen.isEmpty && (seen.minX < FrameLayers.deep || seen.maxX > all.maxX - FrameLayers.deep || seen.maxY > all.maxY - FrameLayers.deep)
    }

    /// Everything here is counted from the left edge of its screen.
    static func room(around taken: [ClosedRange<CGFloat>], notch: CGFloat, width: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let middle = width / 2, gap: CGFloat = 12 // the island flares out by 6
        let left = taken.filter { ($0.lowerBound + $0.upperBound) / 2 < middle }.map(\.upperBound).max() ?? 0
        let right = taken.filter { ($0.lowerBound + $0.upperBound) / 2 >= middle }.map(\.lowerBound).min() ?? width
        return (max(middle - notch / 2 - left - gap, 0), max(right - middle - notch / 2 - gap, 0))
    }

    private static func menus(of app: pid_t, on screens: [CGRect]) -> [ClosedRange<CGFloat>]? {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.3)
        func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let bar = value(kAXMenuBarAttribute, of: element), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let items = value(kAXChildrenAttribute, of: bar as! AXUIElement) as? [AXUIElement], !items.isEmpty else { return nil }
        return items.compactMap { item in
            guard let at = value(kAXPositionAttribute, of: item), let size = value(kAXSizeAttribute, of: item) else { return nil }
            var point = CGPoint.zero, box = CGSize.zero
            guard AXValueGetValue(at as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &box), box.width > 0 else { return nil }
            // The menu bar in use may be on another display; ours shows the same menus.
            let x = point.x - (screens.first { $0.minX <= point.x && point.x < $0.maxX }?.minX ?? 0)
            return x...x + box.width
        }
    }

    /// The menu bar's icons and the apps' windows, counted from the screen's top left corner.
    private static func windows(on screen: CGRect) -> (icons: [ClosedRange<CGFloat>], normal: [CGRect]) {
        let top = (NSScreen.screens.first?.frame.maxY ?? screen.maxY) - screen.maxY, icon = Int(CGWindowLevelForKey(.statusWindow))
        var icons: [ClosedRange<CGFloat>] = [], normal: [CGRect] = []
        for window in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let box = window[kCGWindowBounds as String] as? NSDictionary, let global = CGRect(dictionaryRepresentation: box) else { continue }
            let frame = global.offsetBy(dx: -screen.minX, dy: -top), layer = window[kCGWindowLayer as String] as? Int
            if layer == icon, frame.height < 60, frame.minX >= 0, frame.minX < screen.width {
                icons.append(frame.minX...frame.maxX)
            } else if layer == 0, frame.width > 60, frame.height > 40, window[kCGWindowAlpha as String] as? Double ?? 1 > 0.05 {
                normal.append(frame)
            }
        }
        return (icons, normal)
    }
}
