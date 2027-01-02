import AppKit
import TerminalKit
import ZenTermCore

struct MachineStepEntry: Equatable {
    enum Word: Equatable {
        case state(TerminalKit.Machine.State)
        case adding

        var text: String {
            switch self {
            case .state(let state): state.word
            case .adding: "Connecting…"
            }
        }

        func ink(in chrome: ChromeTheme) -> NSColor {
            switch self {
            case .state(let state): state.ink(in: chrome)
            case .adding: chrome.ink(.muted)
            }
        }
    }

    enum Action: Equatable {
        case add(target: String)
        case edit(MachineAdd)
        case enterAddress
        case copy(command: String)

        var title: String {
            switch self {
            case .add: "Add"
            case .edit: "Edit…"
            case .enterAddress: "Add…"
            case .copy: "Copy Command"
            }
        }

        var connects: Bool {
            if case .copy = self { return false }
            return true
        }
    }

    struct Note: Equatable {
        let text: String
        let tone: FormErrorLabel.Tone
    }

    static let byAddress = MachineStepEntry(
        id: "", title: "Add a machine", detail: "Connect to it by address", detailFace: .text, icon: .newWorkspace,
        action: .enterAddress)

    let id: String
    let title: String
    let detail: String
    let detailFace: ChromeType.Face
    let icon: ProcessIcon
    private(set) var word: Word?
    private(set) var action: Action?
    private(set) var isEnabled = true
    private(set) var note: Note?
    private(set) var details: String?

    private init(
        id: String, title: String, detail: String, detailFace: ChromeType.Face = .mono, icon: ProcessIcon = .host,
        word: Word? = nil, action: Action? = nil, note: Note? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.detailFace = detailFace
        self.icon = icon
        self.word = word
        self.action = action
        self.note = note
    }

    init(host: String) {
        self.init(
            id: MachineAdd.storedTarget(host), title: host, detail: "ssh \(host)", action: .add(target: host))
    }

    init(_ machine: TerminalKit.Machine) {
        let reason =
            machine.state.isOffline
            ? MachineConnection.of(machine, bundledBuild: nil, activity: .resting).line : nil
        self.init(
            id: machine.entryID, title: MachineAppearance.title(of: machine),
            detail: machine.target.isEmpty || machine.target.contains(" ") ? machine.target : "ssh \(machine.target)",
            word: .state(machine.state), note: reason.map { Note(text: $0, tone: .warning) })
    }

    // Once the server lists the machine, its state says more than how the add ended.
    init?(_ add: MachineSetup, machine: TerminalKit.Machine?) {
        guard case .add(let target, let name) = add.job else { return nil }
        let display = MachineSetupDisplay.of(add.state, job: add.job)
        let listed = machine.map { MachineStepEntry($0) }
        self =
            listed
            ?? MachineStepEntry(id: MachineAdd.storedTarget(target), title: name ?? target, detail: "ssh \(target)")
        switch add.state {
        case .running, .asking, .offeringInstall:
            word = .adding
            note = nil
        case .done:
            word = word ?? .state(.connected)
            guard note == nil, let needs = display.needs else { break }
            note = Note(text: needs, tone: .muted)
            action = display.lingerCommand.map { .copy(command: $0) }
        case .failed(let reason) where listed == nil:
            note = Note(text: Self.connectionProblem(reason), tone: .warning)
            details = reason
            action = .edit(MachineAdd(target: target, name: name))
        case .idle where listed == nil:
            note = Note(text: "Cancelled", tone: .muted)
            action = .edit(MachineAdd(target: target, name: name))
        case .failed, .idle: break
        }
    }

    static func connectionProblem(_ reason: String) -> String {
        let error = reason.lowercased()
        if ["could not resolve", "unknown host", "nodename nor servname", "name or service not known"]
            .contains(where: { error.contains($0) })
        {
            return "Couldn't find this host. Check the address."
        }
        if error.contains("connection refused") { return "Connection refused. Check the port." }
        if error.contains("timed out") || error.contains("timeout") {
            return "Connection timed out. Check your network."
        }
        if error.contains("permission denied") || error.contains("authentication failed") {
            return "Login failed. Check your username or SSH key."
        }
        return "Couldn't add this machine. Show details to see why."
    }

    func withoutServer(because reason: String?) -> MachineStepEntry {
        guard action?.connects == true else { return self }
        var entry = self
        entry.isEnabled = false
        if let reason { entry.note = Note(text: reason, tone: .warning) }
        return entry
    }
}

extension TerminalKit.Machine {
    // A host is this machine when their targets match. A machine with no target still needs a row of its own.
    var entryID: String { target.isEmpty ? id : MachineAdd.storedTarget(target) }
}
