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

private enum PermissionDestination: String {
    case preferences, calibration, apply
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var calibration: NSWindow?
    private var displayObserver: NSObjectProtocol?
    private var desktop: DesktopSession?
    private var permissionGuide: PermissionGuide?
    private var tutorialStep: TutorialStep?
    private var quitting = false
    private let preferences = UserDefaults.standard
    private let tutorialKey = "OnboardingStep"
    private let guidePendingKey = "PermissionGuideDestination"
    private let inputRequiredKey = "PermissionGuideNeedsInputMonitoring"
    private let menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let appMenu = NSMenu()
    private let status = NSTextField(wrappingLabelWithString: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 410),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.center()

        let icon = NSImage(named: "DeadPixel")?.copy() as? NSImage
        icon?.size = CGSize(width: 21, height: 21)
        icon?.isTemplate = true
        icon?.accessibilityDescription = "DeadPixel"
        menuItem.button?.image = icon
        menuItem.button?.toolTip = "DeadPixel"
        appMenu.addItem(NSMenuItem())
        NSApp.mainMenu = appMenu

        if preferences.string(forKey: tutorialKey) != "finished" {
            tutorialStep = savedTutorialStep
        }
        renderWindow()
        updateMenu()
        showWindow()
        if let raw = preferences.string(forKey: guidePendingKey), let destination = PermissionDestination(rawValue: raw) {
            openPermissions(then: destination)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        quitting = true
        desktop?.stop()
    }

    func applicationDidBecomeActive(_ notification: Notification) { permissionGuide?.refresh() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openPreferences() }
        return false
    }

    private var savedTutorialStep: TutorialStep {
        preferences.string(forKey: tutorialKey).flatMap(TutorialStep.init(rawValue:)) ?? .welcome
    }

    private func updateMenu() {
        let menu = NSMenu()
        let preferencesItem = menu.addItem(withTitle: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        preferencesItem.target = self
        if desktop != nil {
            menu.addItem(withTitle: "Restore Desktop    ⌥⇧⌘D", action: #selector(restoreDesktop), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit DeadPixel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menuItem.menu = menu

        let submenu = NSMenu()
        submenu.addItem(withTitle: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",").target = self
        if desktop != nil {
            submenu.addItem(withTitle: "Restore Desktop", action: #selector(restoreDesktop), keyEquivalent: "").target = self
        }
        submenu.addItem(.separator())
        submenu.addItem(withTitle: "Quit DeadPixel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenu.items.first?.submenu = submenu
    }

    private func renderWindow() {
        let title = NSTextField(wrappingLabelWithString: tutorialStep?.title ?? "DeadPixel Preferences")
        title.font = .systemFont(ofSize: 25, weight: .bold)
        let steps: [NSView]
        var footer: NSStackView?
        if let step = tutorialStep {
            window.title = "DeadPixel Setup"
            let progress = NSTextField(labelWithString: "Step \(step.number) of 5")
            progress.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            progress.textColor = .secondaryLabelColor
            let mark = NSImageView(image: NSImage(named: "DeadPixel") ?? NSImage())
            mark.imageScaling = .scaleProportionallyUpOrDown
            mark.setAccessibilityElement(false)
            mark.widthAnchor.constraint(equalToConstant: 42).isActive = true
            mark.heightAnchor.constraint(equalToConstant: 42).isActive = true
            let heading = NSStackView(views: [mark, NSView(), progress])
            heading.alignment = .centerY
            let instructions = NSTextField(wrappingLabelWithString: step.instructions)
            instructions.font = .systemFont(ofSize: 14)
            instructions.textColor = .secondaryLabelColor
            var content: [NSView] = [heading, title, instructions]
            if let screenshot = tutorialScreenshot(for: step) { content.append(screenshot) }
            steps = content

            let next = NSButton(title: step.buttonTitle, target: self, action: #selector(advanceTutorial))
            next.keyEquivalent = "\r"
            var buttons: [NSView] = []
            if step.previous != nil {
                buttons.append(NSButton(title: "Back", target: self, action: #selector(previousTutorialStep)))
            }
            if step != .recovery {
                let later = NSButton(title: "Set Up Later", target: self, action: #selector(finishTutorial))
                later.bezelStyle = .inline
                buttons.append(later)
            }
            buttons += [NSView(), next]
            footer = NSStackView(views: buttons)
        } else {
            window.title = "DeadPixel Preferences"
            let description = NSTextField(wrappingLabelWithString: desktop == nil
                ? "Calibrate your display, apply a saved working area, or check access in System Settings. To close the app, choose Quit DeadPixel from the menu-bar icon."
                : "Working area active. Restore the desktop before changing calibration or permissions. You can also choose Quit DeadPixel from the menu-bar icon.")
            if desktop != nil {
                let restore = NSButton(title: "Restore Desktop", target: self, action: #selector(restoreDesktop))
                steps = [title, description, restore]
            } else {
                let calibrate = NSButton(title: "Calibrate Display", target: self, action: #selector(begin))
                let apply = NSButton(title: "Apply Saved Area", target: self, action: #selector(applySavedArea))
                let permissions = NSButton(title: "Set Up Permissions…", target: self, action: #selector(showPermissions))
                let tutorial = NSButton(title: "Open Tutorial…", target: self, action: #selector(openTutorial))
                steps = [title, description, NSStackView(views: [calibrate, apply]), NSStackView(views: [permissions, tutorial])]
            }
        }

        let stack = NSStackView(views: steps + [status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        status.textColor = .secondaryLabelColor
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = document
        if let footer {
            let separator = NSBox()
            separator.boxType = .separator
            let content = NSStackView(views: [scroll, separator, footer])
            content.orientation = .vertical
            content.alignment = .centerX
            content.spacing = 0
            content.setCustomSpacing(12, after: separator)
            content.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 14, right: 0)
            window.contentView = content
            NSLayoutConstraint.activate([
                scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
                separator.widthAnchor.constraint(equalTo: content.widthAnchor),
                footer.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40),
            ])
        } else {
            window.contentView = scroll
        }
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
        ] + stack.arrangedSubviews.compactMap { view in
            guard view is NSTextField || view is NSImageView || (tutorialStep != nil && view === stack.arrangedSubviews.first) else { return nil }
            return view.widthAnchor.constraint(equalTo: stack.widthAnchor)
        })
    }

    private func tutorialScreenshot(for step: TutorialStep) -> NSImageView? {
        let asset: String
        let description: String
        switch step {
        case .calibration:
            asset = "OnboardingCalibration"
            description = "Example calibration screen with the excluded right edge shaded."
        case .apply:
            asset = "OnboardingConfirmation"
            description = "Example desktop confirmation with Restore Desktop, Keep Working Area, and the time remaining."
        default: return nil
        }
        guard let image = NSImage(named: asset) else { return nil }
        let screenshot = NSImageView(image: image)
        screenshot.imageScaling = .scaleProportionallyUpOrDown
        screenshot.heightAnchor.constraint(equalToConstant: step == .calibration ? 165 : 143).isActive = true
        screenshot.setAccessibilityElement(true)
        screenshot.setAccessibilityLabel(description)
        return screenshot
    }

    private func showWindow() {
        if desktop?.isConfirmed == true, let screen = NSScreen.screens.first(where: { $0.displayID == CGMainDisplayID() }) {
            let frame = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let width = min(520, frame.width)
            let height = min(438, frame.height)
            window.setFrame(CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openPreferences() {
        guard calibration == nil, desktop == nil || desktop?.isConfirmed == true else { return }
        if permissionGuide == nil {
            tutorialStep = nil
            renderWindow()
        }
        showWindow()
    }

    @objc private func openTutorial() {
        guard desktop == nil, calibration == nil, permissionGuide == nil else { return }
        setTutorialStep(savedTutorialStep)
        showWindow()
    }

    private func setTutorialStep(_ step: TutorialStep) {
        tutorialStep = step
        preferences.set(step.rawValue, forKey: tutorialKey)
        status.stringValue = ""
        renderWindow()
    }

    @objc private func advanceTutorial() {
        switch tutorialStep {
        case .welcome: setTutorialStep(.permissions)
        case .permissions: openPermissions(then: .calibration)
        case .calibration: begin()
        case .apply: applySavedArea()
        case .recovery: finishTutorial()
        case nil: break
        }
    }

    @objc private func previousTutorialStep() {
        if let step = tutorialStep?.previous { setTutorialStep(step) }
    }

    @objc private func finishTutorial() {
        let wasRecovery = tutorialStep == .recovery
        preferences.set("finished", forKey: tutorialKey)
        tutorialStep = nil
        status.stringValue = ""
        renderWindow()
        if wasRecovery, desktop != nil { window.orderOut(nil) }
    }

    @objc private func restoreDesktop() { desktop?.stop() }
    @objc private func showPermissions() { openPermissions(then: .preferences) }

    private func openPermissions(then destination: PermissionDestination) {
        guard desktop == nil, calibration == nil, permissionGuide == nil else { return }
        showWindow()
        preferences.set(destination.rawValue, forKey: guidePendingKey)
        let readyTitle: String
        switch destination {
        case .preferences: readyTitle = "Done"
        case .calibration: readyTitle = "Continue"
        case .apply: readyTitle = "Apply Working Area"
        }
        let guide = PermissionGuide(needsInput: preferences.bool(forKey: inputRequiredKey), readyTitle: readyTitle) { [weak self] proceed in
            guard let self, let sheet = self.permissionGuide?.window else { return }
            self.preferences.removeObject(forKey: self.guidePendingKey)
            self.window.endSheet(sheet)
            self.permissionGuide = nil
            guard proceed else { return }
            switch destination {
            case .preferences: self.status.stringValue = "Permissions ready."
            case .calibration: self.setTutorialStep(.calibration)
            case .apply: self.applySavedArea()
            }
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
            if tutorialStep == .apply { setTutorialStep(.calibration) }
            status.stringValue = "Calibrate this display before applying a working area."
            showWindow()
            return
        }
        if !DesktopPermission.screenRecording.isGranted || !DesktopPermission.accessibility.isGranted
            || (UserDefaults.standard.bool(forKey: inputRequiredKey) && !DesktopPermission.inputMonitoring.isGranted) {
            openPermissions(then: .apply)
            return
        }
        status.stringValue = "Starting the live desktop. Press ⌥⇧⌘D to restore."
        window.orderOut(nil)
        let session = DesktopSession(screen: screen, rect: area.rect(in: bounds), onKeep: { [weak self] in
            guard let self, self.tutorialStep == .apply else { return }
            self.setTutorialStep(.recovery)
            self.showWindow()
        }, onEnd: { [weak self] message, permission in
            guard let self else { return }
            self.desktop = nil
            guard !self.quitting else { return }
            self.window.setContentSize(NSSize(width: 520, height: 410))
            self.window.center()
            self.status.stringValue = message
            self.renderWindow()
            self.updateMenu()
            self.showWindow()
            if permission == .inputMonitoring {
                self.preferences.set(true, forKey: self.inputRequiredKey)
                self.openPermissions(then: .apply)
            }
        })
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
                if self.tutorialStep == .calibration { self.setTutorialStep(.apply) }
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

if CommandLine.arguments.contains("--export-onboarding-screens") {
    _ = NSApplication.shared
    let samples: [(String, NSView)] = [
        ("OnboardingCalibration", CalibrationView(size: CGSize(width: 720, height: 315), area: WorkingArea(right: 200)) { _ in }),
        ("OnboardingConfirmation", DesktopConfirmationView(size: CGSize(width: 390, height: 170), target: nil, restore: nil, keep: nil))
    ]
    for (name, view) in samples {
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
        try png.write(to: URL(fileURLWithPath: "assets/\(name).png"))
    }
} else if let flag = CommandLine.arguments.firstIndex(of: "--test-display") {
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
