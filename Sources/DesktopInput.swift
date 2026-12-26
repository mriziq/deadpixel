import AppKit
import Carbon
import CoreGraphics

final class DesktopInput {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var confinement: CGRect?
    private let stop: (String?) -> Void

    init(stop: @escaping (String?) -> Void) { self.stop = stop }

    func registerShortcut() -> Bool {
        let context = Unmanaged.passUnretained(self).toOpaque()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<DesktopInput>.fromOpaque(context).takeUnretainedValue().stop(nil)
            return noErr
        }, 1, &type, context, &handler)
        return result == noErr && RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(cmdKey | optionKey | shiftKey),
                                                      EventHotKeyID(signature: 0x4450584C, id: 1),
                                                      GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    func startConfinement(display: CGDirectDisplayID, bounds: CGRect) throws {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let mouseEvents: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                         .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                         .leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel]
        let events = mouseEvents.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: events, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let input = Unmanaged<DesktopInput>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { [weak input] in
                    guard let input, let tap = input.tap else { return }
                    CGEvent.tapEnable(tap: tap, enable: true)
                    if !CGEvent.tapIsEnabled(tap: tap) { input.stop("macOS stopped pointer confinement.") }
                }
                return Unmanaged.passUnretained(event)
            }
            if let bounds = input.confinement, !bounds.contains(event.location) {
                let position = CGPoint(x: min(max(event.location.x, bounds.minX), bounds.maxX - 1),
                                       y: min(max(event.location.y, bounds.minY), bounds.maxY - 1))
                event.location = position
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: context), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            if !CGPreflightListenEventAccess() { throw DesktopPermission.inputMonitoring }
            throw DesktopError("macOS couldn’t create the pointer boundary.")
        }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { throw DesktopError("macOS couldn’t enable the pointer boundary.") }
        confinement = bounds
        let moved = CGDisplayMoveCursorToPoint(display, CGPoint(x: bounds.width / 2, y: bounds.height / 2))
        guard moved == .success || CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY)) == .success else {
            throw DesktopError("macOS couldn’t move the pointer onto the virtual display (\(moved.rawValue)).")
        }
    }

    func deactivate() {
        confinement = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        source = nil
        tap = nil
        hotKey = nil
        handler = nil
    }

    deinit { deactivate() }
}
