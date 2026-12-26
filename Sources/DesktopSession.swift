import AppKit
import CoreVideo
import ScreenCaptureKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

struct DesktopError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func selectDesktopMode(for display: CGDirectDisplayID, size: CGSize) throws -> Bool {
    if CGDisplayBounds(display).size == size { return true }
    guard let modes = CGDisplayCopyAllDisplayModes(display, nil) as? [CGDisplayMode],
          let mode = modes.first(where: { $0.width == Int(size.width) && $0.height == Int(size.height) }) else { return false }
    let result = CGDisplaySetDisplayMode(display, mode, nil)
    guard result == .success else { throw DesktopError("macOS rejected the virtual display mode (\(result.rawValue)).") }
    return true
}

func arrangeDisplays(main: CGDirectDisplayID, secondary: CGDirectDisplayID, width: Int32? = nil) throws {
    var configuration: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&configuration) == .success, let configuration else {
        throw DesktopError("Couldn’t start the display arrangement.")
    }
    let secondaryResult = CGConfigureDisplayOrigin(configuration, secondary, width ?? Int32(CGDisplayBounds(main).width), 0)
    let mainResult = CGConfigureDisplayOrigin(configuration, main, 0, 0)
    guard secondaryResult == .success, mainResult == .success else {
        CGCancelDisplayConfiguration(configuration)
        throw DesktopError("macOS rejected the display arrangement (\(secondaryResult.rawValue), \(mainResult.rawValue)).")
    }
    guard CGCompleteDisplayConfiguration(configuration, .forAppOnly) == .success,
          CGMainDisplayID() == main else {
        throw DesktopError("macOS couldn’t switch the main desktop.")
    }
}

// Session state is confined to the main queue, including screen samples and input callbacks.
final class DesktopSession: NSObject, SCStreamDelegate, SCStreamOutput, @unchecked Sendable {
    private let physicalID: CGDirectDisplayID
    private let rect: CGRect
    private let physicalSize: CGSize
    private let scale: UInt32
    private let onEnd: (String, DesktopPermission?) -> Void
    private var virtualDisplay: NSObject?
    private var virtualID: CGDirectDisplayID = 0
    private var input: DesktopInput?
    private var stream: SCStream?
    private var window: NSWindow?
    private var videoLayer: CALayer?
    private var timeout: Timer?
    private var confirmation: CalibrationPanel?
    private var observer: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var windowTimer: Timer?
    private var windowScan: WindowScan?
    private var stopped = false
    private var receivedFrame = false
    private var changedArrangement = false

    init(screen: NSScreen, rect: CGRect, onEnd: @escaping (String, DesktopPermission?) -> Void) {
        physicalID = screen.displayID
        physicalSize = screen.frame.size
        self.rect = rect
        scale = screen.backingScaleFactor >= 2 ? 2 : 1
        self.onEnd = onEnd
    }

    @MainActor func start() async {
        guard !stopped else { return }
        timeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            self?.stop("The live desktop didn’t start in time.")
        }
        let input = DesktopInput { [weak self] message in
            if let message { self?.stop(message) } else { self?.stop() }
        }
        guard input.registerShortcut() else {
            stop("Couldn’t register the restore shortcut ⌥⇧⌘D. Close any other copy of DeadPixel and try again.")
            return
        }
        self.input = input

        do {
            let width = UInt32(rect.width.rounded(.down))
            let height = UInt32(rect.height.rounded(.down))
            virtualDisplay = DPCreateDisplay(width, height, scale, &virtualID)
            guard virtualDisplay != nil, virtualID != 0 else {
                throw DesktopError("This Mac couldn’t create the virtual display.")
            }

            let expected = CGSize(width: Int(width), height: Int(height))
            var displayReady = false
            var requestedMode = false
            for _ in 0..<30 {
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard !stopped else { return }
                if shareable.displays.contains(where: { $0.displayID == virtualID && $0.frame.size == expected }) {
                    displayReady = true
                    break
                }
                if !requestedMode { requestedMode = try selectDesktopMode(for: virtualID, size: expected) }
                try await Task.sleep(nanoseconds: 100_000_000)
                guard !stopped else { return }
            }
            guard displayReady else { throw DesktopError("The virtual display didn’t reach the requested \(width) × \(height) size.") }
            changedArrangement = true
            try arrangeDisplays(main: virtualID, secondary: physicalID, width: Int32(width))

            var source: SCDisplay?
            for _ in 0..<15 {
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard !stopped else { return }
                source = shareable.displays.first { $0.displayID == virtualID && $0.frame.size == expected && $0.frame.origin == .zero }
                if source != nil { break }
                try await Task.sleep(nanoseconds: 150_000_000)
                guard !stopped else { return }
            }
            guard let source else { throw DesktopError("The virtual display didn’t become available.") }
            NSLog("DeadPixel screen: Quartz %@, capture %@", NSStringFromRect(CGDisplayBounds(virtualID)), NSStringFromRect(source.frame))
            try input.startConfinement(display: virtualID, bounds: source.frame)
            orderOverlay()
            observeDisplayChanges()

            let configuration = SCStreamConfiguration()
            configuration.width = Int(width * scale)
            configuration.height = Int(height * scale)
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            configuration.queueDepth = 3
            configuration.showsCursor = true
            let stream = SCStream(filter: SCContentFilter(display: source, excludingWindows: []),
                                  configuration: configuration, delegate: self)
            self.stream = stream
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
            try await stream.startCapture()
        } catch let permission as DesktopPermission {
            stop("Pointer setup needs Input Monitoring.", permission: permission)
        } catch {
            stop(error.localizedDescription)
        }
    }

    private func orderOverlay() {
        let view = NSView(frame: CGRect(origin: .zero, size: physicalSize))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        let video = CALayer()
        video.contentsGravity = .resize
        video.frame = rect
        view.layer?.addSublayer(video)
        videoLayer = video

        let overlay = NSWindow(contentRect: physicalFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        overlay.isReleasedWhenClosed = false
        overlay.level = .screenSaver
        overlay.ignoresMouseEvents = true
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlay.contentView = view
        window = overlay
    }

    private var physicalFrame: CGRect {
        let frame = CGDisplayBounds(physicalID)
        return CGRect(x: frame.minX, y: CGDisplayBounds(virtualID).height - frame.maxY,
                      width: frame.width, height: frame.height)
    }

    private func observeDisplayChanges() {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                           object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.stopped else { return }
            if CGMainDisplayID() != self.virtualID || CGDisplayBounds(self.physicalID).size != self.physicalSize
                || NSScreen.screens.count != 2 || CGDisplayBounds(self.virtualID).size != self.rect.size {
                self.stop("The display layout changed. Apply the working area again.")
            } else {
                self.window?.setFrame(self.physicalFrame, display: true)
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.stop("The display was restored when the Mac session paused.")
            })
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopped, stream === self.stream, type == .screen,
              let frames = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let status = frames.first?[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
              let buffer = sampleBuffer.imageBuffer, let surface = CVPixelBufferGetIOSurface(buffer) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer?.contents = surface.takeUnretainedValue() as Any
        CATransaction.commit()

        if !receivedFrame {
            receivedFrame = true
            window?.setFrame(physicalFrame, display: false)
            window?.orderFrontRegardless()
            beginTrial()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.stop("The desktop stream stopped. \(error.localizedDescription)")
        }
    }

    private func beginTrial() {
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            self?.stop("The test timed out. The original desktop was restored.")
        }
        let screen = CGDisplayBounds(virtualID)
        let size = CGSize(width: min(360, screen.width - 24), height: 150)
        let panel = CalibrationPanel(contentRect: CGRect(x: (screen.width - size.width) / 2,
                                                         y: (screen.height - size.height) / 2,
                                                         width: size.width, height: size.height),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "Keep this desktop?"
        panel.level = .floating
        let message = NSTextField(wrappingLabelWithString:
            "The desktop restores in 20 seconds unless you keep it. Press ⌥⇧⌘D anytime to stop.")
        let restore = NSButton(title: "Restore Desktop", target: self, action: #selector(restoreDesktop))
        restore.keyEquivalent = "\u{1B}"
        let keep = NSButton(title: "Keep Working Area", target: self, action: #selector(keepWorkingArea))
        let buttons = NSStackView(views: [restore, keep])
        let stack = NSStackView(views: [message, buttons])
        stack.spacing = 14
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            message.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        panel.contentView = content
        confirmation = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func restoreDesktop() { stop() }

    @objc private func keepWorkingArea() {
        timeout?.invalidate()
        timeout = nil
        confirmation?.close()
        confirmation = nil
        moveWindows()
        windowTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.moveWindows() }
    }

    private func moveWindows() {
        guard windowScan == nil, !CGEventSource.buttonState(.combinedSessionState, button: .left),
              let screen = NSScreen.screens.first(where: { $0.displayID == virtualID }) else { return }
        let frame = CGDisplayBounds(virtualID)
        let visible = screen.visibleFrame
        let workArea = CGRect(x: visible.minX, y: frame.height - visible.maxY,
                              width: visible.width, height: visible.height)
        let scan = WindowScan()
        windowScan = scan
        Self.windowQueue.async { [weak self] in
            fitDesktopWindows(in: frame, workArea: workArea, cancelled: { scan.isCancelled })
            DispatchQueue.main.async { [weak self] in self?.windowScan = nil }
        }
    }

    private static let windowQueue = DispatchQueue(label: "DeadPixel window placement")

    func stop(_ message: String = "Original desktop restored.", permission: DesktopPermission? = nil) {
        guard !stopped else { return }
        stopped = true
        NSLog("DeadPixel desktop: %@", message)
        timeout?.invalidate()
        windowTimer?.invalidate()
        windowScan?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        input?.deactivate()
        input = nil
        confirmation?.close()
        window?.close()
        if let stream {
            try? stream.removeStreamOutput(self, type: .screen)
            stream.stopCapture { _ in }
        }
        stream = nil
        if changedArrangement, CGDisplayIsActive(physicalID) != 0, CGDisplayIsActive(virtualID) != 0 {
            try? arrangeDisplays(main: physicalID, secondary: virtualID)
        }
        virtualDisplay = nil
        if changedArrangement, CGDisplayIsActive(physicalID) != 0 {
            let bounds = CGDisplayBounds(physicalID)
            CGWarpMouseCursorPosition(CGPoint(x: bounds.minX + rect.midX,
                                             y: bounds.maxY - rect.midY))
        }
        onEnd(message, permission)
    }
}
