import AppKit

final class SettingsGeneralSection: SettingsFormSection {
    override var landing: SettingsLanding { .general }

    override func populate() {
        addGroup("Notifications") {
            self.addSegmentedRow(
                key: "attention-toast", caption: "Notice for a tab that needs you",
                blurb: nil,
                options: Self.dismissalTitles,
                read: { Self.dismissalIndex($0.attentionToast) },
                token: { LayoutFormat.toastDismissalToken(Self.dismissals[$0]) })
            self.addSegmentedRow(
                key: "completion-toast", caption: "Notice for something that finished",
                blurb: nil,
                options: Self.dismissalTitles,
                read: { Self.dismissalIndex($0.completionToast) },
                token: { LayoutFormat.toastDismissalToken(Self.dismissals[$0]) })
            self.addStepperRow(
                key: "toast-duration", caption: "How long an Auto notice stays up",
                blurb: nil, range: 1...60, step: 1, unit: "s",
                read: { $0.toastDuration })
        }
        addGroup("Keep Awake") {
            self.addToggleRow(
                key: "keep-awake-display", caption: "Keep the display on too",
                blurb: "Agents do not need the screen", read: { $0.keepAwakeDisplay })
            self.addSegmentedRow(
                key: "keep-awake-battery-stop", caption: "Stop below battery level",
                blurb: "Ends the hold on battery only",
                options: Self.batteryStopTitles,
                read: { Self.batteryStopIndex($0.keepAwakeBatteryStop) },
                token: { LayoutFormat.batteryStopToken(GeneralConfig.keepAwakeBatteryStops[$0]) })
            self.addStepperRow(
                key: "keep-awake-grace", caption: "Wait after agents finish",
                blurb: nil, range: 0...600, step: 1, unit: "s",
                read: { $0.keepAwakeGrace }, integer: true)
        }
        addGroup("Menu Bar") {
            self.addToggleRow(
                key: "menu-bar-with-windows", caption: "Show in the menu bar with a window open",
                blurb: "It shows there with no window open", read: { $0.menuBarWithWindows })
        }
        addGroup("Updates") {
            self.addToggleRow(
                key: "automatic-update-checks", caption: "Check for updates in the background",
                blurb: nil, read: { $0.automaticUpdateChecks })
        }
    }

    private static let batteryStopTitles = ["Never", "5%", "10%", "20%"]
    private static func batteryStopIndex(_ stop: Int?) -> Int {
        GeneralConfig.keepAwakeBatteryStops.firstIndex(of: stop) ?? 0
    }

    private static let dismissals: [GeneralConfig.ToastDismissal] = [.off, .sticky, .auto]
    private static let dismissalTitles = ["Off", "Sticky", "Auto"]
    private static func dismissalIndex(_ dismissal: GeneralConfig.ToastDismissal) -> Int {
        dismissals.firstIndex(of: dismissal) ?? 0
    }
}
