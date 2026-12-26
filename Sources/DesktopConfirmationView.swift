import AppKit

final class DesktopConfirmationView: NSView {
    private let countdown = NSTextField(labelWithString: "")

    init(size: CGSize, target: AnyObject?, restore: Selector?, keep: Selector?) {
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let title = NSTextField(labelWithString: "Keep this working area?")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        let description = NSTextField(wrappingLabelWithString: "If you can see and use the desktop, keep it. Press ⌥⇧⌘D to restore anytime.")
        description.textColor = .secondaryLabelColor
        countdown.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        countdown.textColor = .secondaryLabelColor
        update(seconds: 20)

        let restore = NSButton(title: "Restore Desktop", target: target, action: restore)
        restore.keyEquivalent = "\u{1B}"
        let keep = NSButton(title: "Keep Working Area", target: target, action: keep)
        keep.bezelColor = .controlAccentColor
        let buttons = NSStackView(views: [restore, keep])
        buttons.spacing = 10
        let stack = NSStackView(views: [title, description, countdown, buttons])
        stack.spacing = 10
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            description.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(seconds: Int) {
        countdown.stringValue = "Restoring in \(seconds)s"
    }
}
