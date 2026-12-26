enum TutorialStep: String {
    case welcome, permissions, calibration, apply, recovery

    var number: Int {
        switch self {
        case .welcome: 1
        case .permissions: 2
        case .calibration: 3
        case .apply: 4
        case .recovery: 5
        }
    }

    var previous: Self? {
        switch self {
        case .permissions: .welcome
        case .calibration: .permissions
        case .apply: .calibration
        case .welcome, .recovery: nil
        }
    }

    var title: String {
        switch self {
        case .welcome: "Welcome to DeadPixel"
        case .permissions: "Grant permissions"
        case .calibration: "Calibrate your display"
        case .apply: "Try the smaller desktop"
        case .recovery: "Restore or quit anytime"
        }
    }

    var instructions: String {
        switch self {
        case .welcome:
            "DeadPixel fits your desktop, menu bar, and Dock into the working part of your screen. You’ll grant permissions, mark the working area, then preview the smaller desktop."
        case .permissions:
            "Screen Recording displays the live desktop in the working area. Accessibility helps fit windows and keep the pointer inside. The permission guide opens the right pane in System Settings and resumes if you restart."
        case .calibration:
            "Press L, R, T, or B to choose an edge. Move it with the arrow keys. Hold Shift for fine adjustment or press 0 to reset.\n\nPress Return to preview, then Return again to save. Escape cancels."
        case .apply:
            "Click Keep Working Area within 20 seconds of seeing the smaller desktop. If you can’t see the confirmation, wait for the original desktop to return or press Option–Shift–Command–D."
        case .recovery:
            "Restore the original desktop with Option–Shift–Command–D or choose Restore Desktop from the DeadPixel menu-bar icon.\n\nChoose Quit DeadPixel or press Command–Q while DeadPixel is active to restore the desktop and close the app. Open Preferences from the menu bar to change your setup."
        }
    }

    var buttonTitle: String {
        switch self {
        case .welcome: "Get Started"
        case .permissions: "Set Up Permissions"
        case .calibration: "Start Calibration"
        case .apply: "Apply Working Area"
        case .recovery: "Done"
        }
    }
}
