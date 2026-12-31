import TerminalKit

// What the machine setup card shows while its run of Add Machine, Log In or Update is in each state.
struct MachineSetupDisplay: Equatable {
    enum Line: Equatable {
        case none
        case progress(String)
        case message(String, FormErrorLabel.Tone)
    }

    enum Primary: Equatable {
        case start(String)
        case trust, proceed, answer, install, done

        var title: String {
            switch self {
            case .start(let title): title
            case .trust: "Trust"
            case .proceed, .answer: "Continue"
            case .install: "Install"
            case .done: "Done"
            }
        }

        // Return never says yes to ssh: Trust and Continue take a click, or Tab then Return.
        var takesReturn: Bool { self != .trust && self != .proceed && self != .install }
    }

    static let retry = "That didn't work. Try again."

    var line = Line.none
    var fingerprint: String?
    var asksSecret = false
    var primary = Primary.start("Add")
    var primaryEnabled = false
    var editsFields = false
    var offersCancel = true
    var cancelEnabled = true
    var lingerNote: String?
    var lingerCommand: String?
    var folderNote: String?
    // A run that leaves nothing more to say closes the card.
    var closes = false

    static func of(_ state: MachineSetup.State, job: MachineSetup.Job, inline: Bool = false) -> MachineSetupDisplay {
        var display = MachineSetupDisplay()
        display.primary = .start(startTitle(of: job))
        switch state {
        case .idle:
            display.primaryEnabled = !subject(of: job).isEmpty
            display.editsFields = true
        case .running(let step):
            display.line = .progress(progress(of: step, job: job))
            display.cancelEnabled = step == .logIn
        case .asking(let question, _):
            display.line = .message(question.prompt.headline, .muted)
            display.primaryEnabled = true
            switch question.prompt {
            case .hostKey(_, let fingerprint):
                display.primary = .trust
                display.fingerprint = fingerprint.map { MachineLoginPrompt.fingerprintLines($0) }
            case .confirm:
                display.primary = .proceed
            case .secret:
                display.primary = .answer
                display.asksSecret = true
                if question.isRetry { display.line = .message(retry, .destructive) }
            }
        case .offeringInstall(let refused):
            if inline {
                let prompt = MachineSetup.installPrompt(for: refused, target: subject(of: job))
                if case .message(let text) = prompt.body { display.line = .message(text, .muted) }
                display.primary = .install
                display.primaryEnabled = true
            }
        case .done(.added(let machine)):
            display.line = .message("Added \(machine.name).", .muted)
            display.primary = .done
            display.primaryEnabled = true
            display.offersCancel = false
            display.lingerCommand = machine.lingerCommand
            display.lingerNote = machine.lingerCommand.map { _ in
                "\(machine.name) stops its programs when you log out. To keep them running, run this on it:"
            }
            display.folderNote =
                machine.asksBeforeReadingFolders
                ? "macOS asks on \(machine.name)'s own screen before a program there reads Desktop, Documents or "
                    + "Downloads."
                : nil
            display.closes = display.lingerCommand == nil && display.folderNote == nil
        case .done:
            display.closes = true
        case .failed(let reason):
            display.line = .message(failed(job, because: reason), .destructive)
            display.primaryEnabled = !subject(of: job).isEmpty
            display.editsFields = true
        }
        return display
    }

    // A card with no Target field names the target, since ssh's own question may not.
    static func title(of job: MachineSetup.Job, namingTarget: Bool = false) -> String {
        switch job {
        case .add(let target, _): namingTarget ? "Add \(target)" : MachineAction.addName
        case .logIn(let machine): MachineAction.logIn(machine: machine).title
        case .update(let machine): MachineAction.update(machine: machine).title
        }
    }

    private static func subject(of job: MachineSetup.Job) -> String {
        switch job {
        case .add(let target, _): target
        case .logIn(let machine), .update(let machine): machine
        }
    }

    private static func startTitle(of job: MachineSetup.Job) -> String {
        switch job {
        case .add: "Add"
        case .logIn: "Log In"
        case .update: "Update"
        }
    }

    private static func progress(of step: MachineSetup.Step, job: MachineSetup.Job) -> String {
        let subject = subject(of: job)
        switch (step, job) {
        case (.logIn, .add): return "Reaching \(subject)…"
        case (.logIn, _): return "Logging in to \(subject)…"
        case (.install, _): return "Installing ZenTerm Server on \(subject)…"
        case (.update, _): return "Updating \(subject). Its programs keep running."
        }
    }

    private static func failed(_ job: MachineSetup.Job, because reason: String) -> String {
        switch job {
        case .add(let target, _): "Couldn't add \(target): \(reason)"
        case .logIn(let machine): "Couldn't log in to \(machine): \(reason)"
        case .update(let machine): "Couldn't update \(machine): \(reason)"
        }
    }
}
