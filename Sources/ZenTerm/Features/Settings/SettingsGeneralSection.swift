import AppKit
import ZenTermCore

final class SettingsGeneralSection: SettingsFormSection {
    override var landing: SettingsLanding { .general }
    override var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions: [SettingsRowDescription] = [
        .init(
            name: "Notice for a tab that needs you", group: "Notifications", settingKey: "attention-toast",
            focusKey: "attention-toast"),
        .init(
            name: "Notice for something that finished", group: "Notifications", settingKey: "completion-toast",
            focusKey: "completion-toast"),
        .init(
            name: "How long an Auto notice stays up", group: "Notifications", settingKey: "toast-duration",
            focusKey: "toast-duration"),
        .init(
            name: "Keep the display on too", description: "Agents do not need the screen", group: "Keep Awake",
            settingKey: "keep-awake-display", focusKey: "keep-awake-display"),
        .init(
            name: "Stop below battery level", description: "Ends the hold on battery only", group: "Keep Awake",
            settingKey: "keep-awake-battery-stop", focusKey: "keep-awake-battery-stop"),
        .init(
            name: "Wait after agents finish", group: "Keep Awake", settingKey: "keep-awake-grace",
            focusKey: "keep-awake-grace"),
        .init(
            name: "Show in the menu bar with a window open", description: "It shows there with no window open",
            group: "Menu Bar", settingKey: "menu-bar-with-windows", focusKey: "menu-bar-with-windows"),
        .init(
            name: "Check for updates in the background", group: "Updates", settingKey: "automatic-update-checks",
            focusKey: "automatic-update-checks"),
    ]

    override func populate() {
        addGroup("Notifications") {
            self.addSegmentedRow(
                key: "attention-toast", caption: "Notice for a tab that needs you",
                blurb: nil,
                options: ToastDismissal.allCases.map(\.displayName),
                read: { Self.dismissalIndex($0.attentionToast) },
                token: { ToastDismissal.allCases[$0].token() })
            self.addSegmentedRow(
                key: "completion-toast", caption: "Notice for something that finished",
                blurb: nil,
                options: ToastDismissal.allCases.map(\.displayName),
                read: { Self.dismissalIndex($0.completionToast) },
                token: { ToastDismissal.allCases[$0].token() })
            self.addStepperRow(
                key: "toast-duration", caption: "How long an Auto notice stays up",
                blurb: nil, step: 1, unit: .seconds,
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
                token: { LayoutFormat.batteryStopToken(Self.batteryStops[$0]) })
            self.addStepperRow(
                key: "keep-awake-grace", caption: "Wait after agents finish",
                blurb: nil, step: 1, unit: .seconds,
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

    private static let batteryStops = keepAwakeBatteryStops()
    private static let batteryStopTitles = batteryStops.map { stop in stop.map { "\($0)%" } ?? "Never" }
    private static func batteryStopIndex(_ stop: UInt8?) -> Int { batteryStops.firstIndex(of: stop) ?? 0 }

    private static func dismissalIndex(_ dismissal: ToastDismissal) -> Int {
        ToastDismissal.allCases.firstIndex(of: dismissal) ?? 0
    }
}
