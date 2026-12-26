import AppKit
import ApplicationServices
import CoreGraphics

final class CalibrationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class CalibrationView: NSView {
    private let testArea = CALayer()
    private let banners = (0..<4).map { _ in NSTextField(wrappingLabelWithString: "") }
    private var area: WorkingArea
    private var edge = WorkingArea.Edge.right
    private var deadline: Date?
    private var timer: Timer?
    private let finish: (WorkingArea?) -> Void

    init(size: CGSize, area: WorkingArea, finish: @escaping (WorkingArea?) -> Void) {
        self.area = area
        self.finish = finish
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        testArea.backgroundColor = NSColor.white.cgColor
        testArea.borderWidth = 3
        layer?.addSublayer(testArea)
        for (index, banner) in banners.enumerated() {
            banner.font = .systemFont(ofSize: 13, weight: .medium)
            banner.textColor = .black
            banner.alignment = index.isMultiple(of: 2) ? .left : .right
            banner.setAccessibilityElement(index == 0)
            addSubview(banner)
        }
        refresh()
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    deinit { timer?.invalidate() }

    override func layout() {
        super.layout()
        let usable = area.rect(in: bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        testArea.frame = usable
        CATransaction.commit()
        let width = (usable.width - 36) / 2
        let height = min(98, (usable.height - 36) / 2)
        for (index, banner) in banners.enumerated() {
            let left = index.isMultiple(of: 2)
            let top = index < 2
            let x = left ? usable.minX + 12 : usable.maxX - width - 12
            let y = top ? usable.maxY - height - 12 : usable.minY + 12
            banner.frame = CGRect(x: x, y: y, width: width, height: height)
        }
    }

    override func keyDown(with event: NSEvent) {
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 53 {
            stopPreview()
            finish(nil)
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            guard !event.isARepeat else { return }
            if deadline != nil {
                stopPreview()
                finish(area)
            } else {
                startPreview()
            }
            return
        }
        guard deadline == nil else { return }
        switch key {
        case "l": edge = .left
        case "r": edge = .right
        case "t": edge = .top
        case "b": edge = .bottom
        case "0": area = WorkingArea()
        default:
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 2 : 24
            switch (edge, event.keyCode) {
            case (.left, 124), (.right, 123), (.top, 125), (.bottom, 126):
                area.adjust(edge, by: step, in: bounds)
            case (.left, 123), (.right, 124), (.top, 126), (.bottom, 125):
                area.adjust(edge, by: -step, in: bounds)
            default: super.keyDown(with: event); return
            }
        }
        refresh()
    }

    private func startPreview() {
        deadline = Date().addingTimeInterval(15)
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, let deadline = self.deadline else { return }
            if deadline <= Date() { self.stopPreview() }
            self.refresh()
        }
        refresh()
    }

    private func stopPreview() {
        timer?.invalidate()
        timer = nil
        deadline = nil
    }

    private func refresh() {
        let rect = area.rect(in: bounds)
        let size = "\(Int(rect.width)) × \(Int(rect.height)) pt"
        let message: String
        if let deadline {
            let seconds = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
            message = "Test area · \(size)\nReturn to save (\(seconds)s)\nEsc to cancel"
        } else {
            message = "\(edge.rawValue.capitalized) edge · \(size)\nL / R / T / B select edge\nArrows adjust · Shift fine\n0 reset · Return preview\nEsc cancel"
        }
        for banner in banners { banner.stringValue = message }
        testArea.borderColor = (deadline == nil ? NSColor.systemBlue : NSColor.systemGreen).cgColor
        needsLayout = true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var calibration: NSWindow?
    private var displayObserver: NSObjectProtocol?
    private var desktop: DesktopSession?
    private var permissionGuide: PermissionGuide?
    private let guidePendingKey = "PermissionGuidePending"
    private let inputRequiredKey = "PermissionGuideNeedsInputMonitoring"
    private let menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let appMenu = NSMenu()
    private let status = NSTextField(wrappingLabelWithString: "Setup opens on the display containing this window.")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let title = NSTextField(labelWithString: "DeadPixel")
        title.font = .systemFont(ofSize: 28, weight: .bold)
        let description = NSTextField(wrappingLabelWithString:
            "Find a usable rectangle on a damaged display. Select an edge with L, R, T, or B, then use the arrow keys to move it past the damage.")
        let button = NSButton(title: "Calibrate Display", target: self, action: #selector(begin))
        button.keyEquivalent = "\r"
        let apply = NSButton(title: "Apply Saved Area", target: self, action: #selector(applySavedArea))
        let permissions = NSButton(title: "Set Up Permissions…", target: self, action: #selector(showPermissions))
        permissions.bezelStyle = .inline
        let buttons = NSStackView(views: [button, apply])
        let stack = NSStackView(views: [title, description, buttons, permissions, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        let content = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            description.widthAnchor.constraint(equalTo: stack.widthAnchor),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 275),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "DeadPixel"
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        let icon = NSImage(named: "DeadPixel")
        icon?.size = CGSize(width: 21, height: 21)
        icon?.isTemplate = true
        icon?.accessibilityDescription = "DeadPixel"
        menuItem.button?.image = icon
        menuItem.button?.toolTip = "DeadPixel"
        let root = NSMenuItem()
        appMenu.addItem(root)
        NSApp.mainMenu = appMenu
        updateMenu()
        NSApp.activate(ignoringOtherApps: true)
        if UserDefaults.standard.bool(forKey: guidePendingKey) { showPermissions() }
    }

    func applicationWillTerminate(_ notification: Notification) { desktop?.stop() }
    func applicationDidBecomeActive(_ notification: Notification) { permissionGuide?.refresh() }

    private func updateMenu() {
        let menu = NSMenu()
        let entries: [(String, Selector)] = desktop == nil
            ? [("Open DeadPixel", #selector(showWindow)), ("Apply Saved Area", #selector(applySavedArea)),
               ("Set Up Permissions…", #selector(showPermissions))]
            : [("Restore Desktop    ⌥⇧⌘D", #selector(restoreDesktop))]
        for (title, action) in entries {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit DeadPixel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menuItem.menu = menu
        if let root = appMenu.items.first {
            let submenu = NSMenu()
            if desktop != nil {
                submenu.addItem(withTitle: "Restore Desktop", action: #selector(restoreDesktop), keyEquivalent: "").target = self
                submenu.addItem(.separator())
            }
            submenu.addItem(withTitle: "Quit DeadPixel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            root.submenu = submenu
        }
    }

    @objc private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func restoreDesktop() { desktop?.stop() }

    @objc private func showPermissions() {
        guard desktop == nil, calibration == nil, permissionGuide == nil else { return }
        showWindow()
        let preferences = UserDefaults.standard
        preferences.set(true, forKey: guidePendingKey)
        let guide = PermissionGuide(needsInput: preferences.bool(forKey: inputRequiredKey)) { [weak self] proceed in
            guard let self, let sheet = self.permissionGuide?.window else { return }
            preferences.removeObject(forKey: self.guidePendingKey)
            self.window.endSheet(sheet)
            self.permissionGuide = nil
            if proceed { self.applySavedArea() }
        }
        permissionGuide = guide
        if let sheet = guide.window { window.beginSheet(sheet) }
    }

    private func savedAreaKey(for screen: NSScreen) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue(),
              let name = CFUUIDCreateString(nil, uuid) else { return nil }
        return "WorkingArea.\(name).\(Int(screen.frame.width))x\(Int(screen.frame.height))"
    }

    private func savedArea(for key: String) -> WorkingArea? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(WorkingArea.self, from: $0) }
    }

    @objc private func applySavedArea() {
        guard desktop == nil, calibration == nil, permissionGuide == nil else { return }
        guard NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
              CGDisplayIsInMirrorSet(screen.displayID) == 0 else {
            status.stringValue = "This test build requires one active display. Disconnect extra displays and turn off mirroring."
            showWindow()
            return
        }
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        guard let key = savedAreaKey(for: screen), let area = savedArea(for: key), area.fits(bounds) else {
            status.stringValue = "Calibrate this display before applying a working area."
            showWindow()
            return
        }
        if !DesktopPermission.screenRecording.isGranted || !DesktopPermission.accessibility.isGranted
            || (UserDefaults.standard.bool(forKey: inputRequiredKey) && !DesktopPermission.inputMonitoring.isGranted) {
            showPermissions()
            return
        }
        status.stringValue = "Starting the live desktop. Press ⌥⇧⌘D to restore."
        window.orderOut(nil)
        let session = DesktopSession(screen: screen, rect: area.rect(in: bounds)) { [weak self] message, permission in
            guard let self else { return }
            self.desktop = nil
            self.status.stringValue = message
            self.updateMenu()
            self.showWindow()
            if permission == .inputMonitoring {
                UserDefaults.standard.set(true, forKey: self.inputRequiredKey)
                self.showPermissions()
            }
        }
        desktop = session
        updateMenu()
        Task { await session.start() }
    }

    @objc private func begin() {
        guard desktop == nil, calibration == nil, permissionGuide == nil, let screen = window.screen,
              let key = savedAreaKey(for: screen) else { return }
        let size = screen.frame.size
        let saved = savedArea(for: key)
        let bounds = CGRect(origin: .zero, size: size)
        let initial = saved.flatMap { $0.fits(bounds) ? $0 : nil } ?? WorkingArea()
        let panel = CalibrationPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let view = CalibrationView(size: size, area: initial) { [weak self] area in
            guard let self else { return }
            if let area, let data = try? JSONEncoder().encode(area) {
                UserDefaults.standard.set(data, forKey: key)
                let rect = area.rect(in: bounds)
                self.status.stringValue = "Saved \(Int(rect.width)) × \(Int(rect.height)) pt for this display."
            } else {
                self.status.stringValue = "Calibration canceled."
            }
            self.endCalibration()
        }
        panel.contentView = view
        panel.setFrame(screen.frame, display: true)
        calibration = panel
        displayObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.status.stringValue = "Display layout changed. Start calibration again."
            self?.endCalibration()
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    private func endCalibration() {
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
        calibration?.close()
        calibration = nil
        window.makeKeyAndOrderFront(nil)
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--test-display") {
    let arguments = CommandLine.arguments.dropFirst(flag + 1)
    let width = arguments.first.flatMap(UInt32.init) ?? 800
    let height = arguments.dropFirst().first.flatMap(UInt32.init) ?? 600
    let physical = CGMainDisplayID()
    let original = CGDisplayBounds(physical)
    precondition(NSScreen.screens.count == 1)
    do {
        var virtual: CGDirectDisplayID = 0
        guard let holder = DPCreateDisplay(width, height, 2, &virtual) else {
            throw DesktopError("Couldn’t create the test display.")
        }
        try withExtendedLifetime(holder) {
            let expected = CGSize(width: Int(width), height: Int(height))
            let deadline = Date().addingTimeInterval(5)
            var requestedMode = false
            while CGDisplayBounds(virtual).size != expected, Date() < deadline {
                if !requestedMode { requestedMode = try selectDesktopMode(for: virtual, size: expected) }
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            guard CGDisplayBounds(virtual).size == expected else {
                throw DesktopError("The test display didn’t reach \(width) × \(height).")
            }
            try arrangeDisplays(main: virtual, secondary: physical, width: Int32(width))
            precondition(CGDisplayBounds(physical).size == original.size)
            try arrangeDisplays(main: physical, secondary: virtual)
        }
        precondition(CGMainDisplayID() == physical && CGDisplayBounds(physical) == original)
        print("Virtual desktop \(width) × \(height) and original display restoration passed.")
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else if CommandLine.arguments.contains("--self-test") {
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
    var area = WorkingArea()
    area.adjust(.right, by: 600, in: bounds)
    area.adjust(.left, by: 48, in: bounds)
    area.adjust(.top, by: 100, in: bounds)
    area.adjust(.bottom, by: 80, in: bounds)
    precondition(area.rect(in: bounds) == CGRect(x: 48, y: 80, width: 552, height: 620))
    area.adjust(.right, by: 10_000, in: bounds)
    area.adjust(.bottom, by: 10_000, in: bounds)
    precondition(area.rect(in: bounds).size == CGSize(width: 320, height: 240))
    area.adjust(.left, by: -10_000, in: bounds)
    precondition(area.left == 0 && area.fits(bounds))
    let restored = try JSONDecoder().decode(WorkingArea.self, from: JSONEncoder().encode(area))
    precondition(restored.rect(in: bounds) == area.rect(in: bounds))
    print("Calibration geometry passed.")
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
