import Foundation

/// Everything ZenTerm runs, in the order and words the bridge chose.
struct RunningList: Decodable, Sendable {
    let serverConnected: Bool
    let theme: String
    let rows: [Row]
    private let waiting: [String]
    /// All machines together, then each one when there is more than one.
    let places: [Place]

    /// The agents that need the person, the longest wait first.
    var needingYou: [Row] { waiting.compactMap(row) }

    func row(_ address: String) -> Row? { rows.first { $0.address == address } }
}

/// A machine, or all of them, with what runs there in both views.
struct Place: Decodable, Identifiable, Equatable, Sendable {
    let key: String
    let name: String
    let icon: String
    let mark: String?
    let word: String
    /// How many agents need the person, are done and are at work, in words.
    let counts: String
    let away: Away?
    let priority: [RunningSection]
    let workspaces: [RunningSection]

    var id: String { key }

    /// Why nothing new comes from a machine.
    struct Away: Decodable, Equatable, Sendable {
        let title: String
        let message: String
    }
}

struct RunningSection: Decodable, Identifiable, Equatable, Sendable {
    let key: String
    let title: String
    /// The state of everything in it, when it has one.
    let mark: String?
    let icon: String?
    /// The system's symbol for the machine it is on, when it is among those of others.
    let symbol: String?
    let place: String
    let rows: [Entry]
    let rest: Rest?

    var id: String { key }

    /// Where a section shows a row, `depth` levels under the agent it works for.
    struct Entry: Decodable, Identifiable, Equatable, Sendable {
        let address: String
        let depth: Int
        let place: String
        /// Its state, unless the section already says it.
        let mark: String?

        var id: String { address }
    }

    /// What runs beside the agents, and all the rows to show once it is opened.
    struct Rest: Decodable, Equatable, Sendable {
        let label: String
        let hasFailed: Bool
        let icons: [ProgramMark]
        let rows: [Entry]
    }
}

struct Row: Decodable, Identifiable, Equatable, Sendable {
    enum Kind: String, Decodable { case agent, process, shell }

    let address: String
    let kind: Kind
    let name: String
    let icon: ProgramMark
    let machineName: String
    let workspace: String?
    let mark: String?
    let word: String
    let note: String
    /// What an agent last said or did.
    let latest: String
    let since: Double?
    let offline: Bool
    let actions: Actions
    let endWarning: String
    let refusal: String

    /// What the bridge would take for this row now. `text` names the action that sends text, when one would.
    struct Actions: Decodable, Equatable, Sendable {
        let key: Bool
        let text: String?
        let picture: Bool
        let stop: Bool
        let end: Bool
    }

    var id: String { address }
    var began: Date? { since.map { Date(timeIntervalSince1970: $0 / 1000) } }
    var home: String { [machineName, workspace].compactMap(\.self).joined(separator: " · ") }
}

/// Which icon a program has, with its brand's colors when it has them.
struct ProgramMark: Decodable, Equatable, Sendable {
    let mark: String
    let fill: String?
    let glyph: String?
}
