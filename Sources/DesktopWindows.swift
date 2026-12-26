import AppKit
import ApplicationServices

final class WindowScan {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

// shortcut: scans standard windows periodically, replace with AX observers if polling proves costly.
func fitDesktopWindows(in frame: CGRect, workArea: CGRect, cancelled: () -> Bool) {
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
        guard !cancelled() else { return }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.1)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else { continue }
        for window in windows {
            guard !cancelled() else { return }
            var minimized: CFTypeRef?
            var fullScreen: CFTypeRef?
            var subrole: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
            AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullScreen)
            AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole)
            guard (minimized as? Bool) != true, (fullScreen as? Bool) != true,
                  (subrole as? String) == kAXStandardWindowSubrole else { continue }

            var point = CGPoint.zero
            var size = CGSize.zero
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXValueGetTypeID(),
                  AXValueGetValue(value as! AXValue, .cgPoint, &point) else { continue }
            var dimensions: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &dimensions) == .success,
                  let dimensions, CFGetTypeID(dimensions) == AXValueGetTypeID(),
                  AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { continue }

            guard !frame.contains(CGRect(origin: point, size: size)) else { continue }
            guard !cancelled() else { return }
            var resized = CGSize(width: min(size.width, workArea.width), height: min(size.height, workArea.height))
            if resized != size, let value = AXValueCreate(.cgSize, &resized) {
                AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
            }
            var fitted = CGPoint(x: min(max(point.x, workArea.minX), workArea.maxX - resized.width),
                                 y: min(max(point.y, workArea.minY), workArea.maxY - resized.height))
            if point != fitted, !cancelled(), let value = AXValueCreate(.cgPoint, &fitted) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
            }
        }
    }
}
