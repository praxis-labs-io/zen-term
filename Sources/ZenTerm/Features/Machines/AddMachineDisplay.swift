import TerminalKit

// What the Add Machine card shows while its setup run is in each state.
struct AddMachineDisplay: Equatable {
    enum Line: Equatable {
        case none
        case progress(String)
        case message(String, FormErrorLabel.Tone)
    }

    enum Primary: Equatable {
        case add, trust, proceed, answer, done

        var title: String {
            switch self {
            case .add: "Add"
            case .trust: "Trust"
            case .proceed, .answer: "Continue"
            case .done: "Done"
            }
        }
    }

    static let retry = "That didn't work. Try again."

    var line = Line.none
    var fingerprint: String?
    var asksSecret = false
    var primary = Primary.add
    var primaryEnabled = false
    var editsFields = false
    var offersCancel = true
    var lingerNote: String?
    var lingerCommand: String?
    var folderNote: String?
    // An added machine that needs nothing more closes the card, since there is nothing left to say.
    var closes = false

    static func of(_ state: MachineSetup.State, target: String) -> AddMachineDisplay {
        var display = AddMachineDisplay()
        switch state {
        case .idle:
            display.primaryEnabled = !target.isEmpty
            display.editsFields = true
        case .running(let step):
            display.line = .progress(progress(of: step, target: target))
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
        case .offeringInstall:
            break
        case .done(let outcome):
            guard case .added(let machine) = outcome else { break }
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
        case .failed(let reason):
            display.line = .message("Couldn't add \(target): \(reason)", .destructive)
            display.primaryEnabled = !target.isEmpty
            display.editsFields = true
        }
        return display
    }

    private static func progress(of step: MachineSetup.Step, target: String) -> String {
        switch step {
        case .logIn: "Reaching \(target)…"
        case .install: "Installing ZenTerm Server on \(target)…"
        case .update: "Updating \(target). Its programs keep running."
        }
    }
}
