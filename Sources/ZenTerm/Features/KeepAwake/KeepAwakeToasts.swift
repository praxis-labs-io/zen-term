import Foundation

// Keep Awake's toast copy, built here so the Component Gallery shows what the app shows.
enum KeepAwakeToasts {
    // Below the battery stop this Mac's server ends the panes' holds too.
    static func ended(_ release: KeepAwake.Release, panesHolding: Int = 0) -> ToastContent {
        let after: String
        switch panesHolding {
        case 0: after = "Your Mac can sleep again."
        case 1: after = "A pane still holds your Mac awake."
        default: after = "\(panesHolding) panes still hold your Mac awake."
        }
        switch release {
        case .agentsFinished:
            return ToastContent(variant: .info, title: "Keep Awake Ended", message: "Agents finished.\n\(after)")
        case .timeUp(let duration):
            return ToastContent(
                variant: .info, title: "Keep Awake Ended", message: "\(timeUpPhrase(duration))\n\(after)")
        case .battery(let percent):
            return ToastContent(
                variant: .warning, title: "Keep Awake Ended",
                message: "Battery is at \(percent)%.\nYour Mac can sleep again.")
        }
    }

    static func endFailed(machine: String?) -> ToastContent {
        let message = machine.map { "The panes on \($0) still hold it awake." } ?? "Panes still hold this Mac awake."
        return ToastContent(variant: .warning, title: "Keep Awake Didn't End", message: message)
    }

    static func refused(_ refusal: KeepAwake.Refusal) -> ToastContent {
        switch refusal {
        case .nothingWorking:
            return ToastContent(variant: .info, title: "Keep Awake Didn't Start", message: "No agents are working.")
        case .battery(let percent, let stop):
            return ToastContent(
                variant: .warning, title: "Keep Awake Didn't Start",
                message: "Battery is at \(percent)%, below the \(stop)% stop.")
        }
    }

    private static func timeUpPhrase(_ duration: TimeInterval) -> String {
        let minutes = Int(duration / 60)
        if minutes == 1 { return "The minute is up." }
        guard minutes % 60 == 0 else { return "The \(minutes) minutes are up." }
        let hours = minutes / 60
        return hours == 1 ? "The hour is up." : "The \(hours) hours are up."
    }
}
