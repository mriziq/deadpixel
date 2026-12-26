import AppKit
import ApplicationServices

enum DesktopPermission: String, Error {
    case screenRecording = "Privacy_ScreenCapture"
    case accessibility = "Privacy_Accessibility"
    case inputMonitoring = "Privacy_ListenEvent"

    var title: String {
        switch self {
        case .screenRecording: "Screen & System Audio Recording"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var purpose: String {
        switch self {
        case .screenRecording: "Shows the live desktop inside the working area. DeadPixel captures the screen image locally."
        case .accessibility: "Moves app windows onto the smaller desktop and keeps the pointer inside it."
        case .inputMonitoring: "Lets DeadPixel detect when the pointer reaches the edge of the working area."
        }
    }

    var isGranted: Bool {
        switch self {
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        case .inputMonitoring: CGPreflightListenEventAccess()
        }
    }

    func request() {
        switch self {
        case .screenRecording: CGRequestScreenCaptureAccess()
        case .accessibility: AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .inputMonitoring: CGRequestListenEventAccess()
        }
    }
}

final class PermissionGuide: NSWindowController {
    private let header = NSTextField(labelWithString: "Set Up Permissions")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let feedback = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton()
    private let settings = NSButton()
    private let restart = NSButton()
    private let needsInput: Bool
    private let readyTitle: String
    private var requested = Set<DesktopPermission>()
    private var missing: DesktopPermission?
    private let finish: (Bool) -> Void

    init(needsInput: Bool, readyTitle: String, finish: @escaping (Bool) -> Void) {
        self.needsInput = needsInput
        self.readyTitle = readyTitle
        self.finish = finish
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 495, height: 255),
                            styleMask: [.titled], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "DeadPixel Permissions"
        header.font = .systemFont(ofSize: 22, weight: .semibold)
        feedback.textColor = .secondaryLabelColor
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelGuide))
        cancel.keyEquivalent = "\u{1B}"
        primary.target = self
        primary.action = #selector(advance)
        primary.keyEquivalent = "\r"
        settings.title = "Open System Settings"
        settings.target = self
        settings.action = #selector(openSettings)
        restart.title = "Restart DeadPixel"
        restart.target = self
        restart.action = #selector(relaunch)
        let actions = NSStackView(views: [cancel, primary])
        let links = NSStackView(views: [settings, restart])
        let stack = NSStackView(views: [header, detail, links, feedback, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            detail.widthAnchor.constraint(equalTo: stack.widthAnchor),
            feedback.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        panel.contentView = content
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        let permissions: [DesktopPermission] = needsInput
            ? [.screenRecording, .accessibility, .inputMonitoring] : [.screenRecording, .accessibility]
        let previous = missing
        missing = permissions.first { !$0.isGranted }
        if previous != missing { feedback.stringValue = "" }
        guard let missing else {
            header.stringValue = "Permissions Ready"
            detail.stringValue = "DeadPixel has the access it needs to show and control the working-area desktop."
            primary.title = readyTitle
            settings.isHidden = true
            restart.isHidden = true
            return
        }
        let step = (permissions.firstIndex(of: missing) ?? 0) + 1
        header.stringValue = "\(step) of \(permissions.count) · \(missing.title)"
        let restartHint = missing == .accessibility ? "Return here to continue." : "If the change isn’t detected, restart DeadPixel."
        detail.stringValue = "\(missing.purpose)\n\nIn Privacy & Security → \(missing.title), turn on DeadPixel. Use Request Access first if it isn’t listed. \(restartHint)"
        primary.title = requested.contains(missing) ? "Check Again" : "Request Access"
        settings.isHidden = false
        restart.isHidden = missing == .accessibility
    }

    @objc private func advance() {
        let previous = missing
        refresh()
        guard let missing else {
            finish(true)
            return
        }
        guard missing == previous else { return }
        if requested.insert(missing).inserted {
            missing.request()
            refresh()
        }
        if self.missing == missing {
            feedback.stringValue = "Waiting for \(missing.title) access."
        }
    }

    @objc private func openSettings() {
        guard let missing,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(missing.rawValue)") else { return }
        if !NSWorkspace.shared.open(url) {
            feedback.stringValue = "Open System Settings → Privacy & Security → \(missing.title)."
        }
    }

    @objc private func relaunch() {
        restart.isEnabled = false
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] _, error in
            DispatchQueue.main.async { [weak self] in
                if let error {
                    self?.feedback.stringValue = "Quit and reopen DeadPixel. \(error.localizedDescription)"
                    self?.restart.isEnabled = true
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    @objc private func cancelGuide() { finish(false) }
}
