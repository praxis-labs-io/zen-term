import ArgumentParser
import Foundation
import ServerKit

struct AwakeCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "awake",
        abstract: "Hold the machine this pane runs on awake, never the display.",
        discussion:
            "That machine's ZenTerm Server holds it, so no app has to run there. Only a Mac takes a hold. The hold ends "
            + "on zen awake off, when its time runs out, when this pane closes, when the battery falls below that "
            + "machine's Keep Awake stop, or when the person turns Keep Awake off on that machine. A pane run with --keep "
            + "stays open after its program exits, so it holds until off. Each prints the panes that hold the machine "
            + "awake, as JSON.",
        subcommands: [Hold.self, Release.self, Status.self])

    static let longestHold = 7 * 24 * 60 * 60

    struct Hold: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "on",
            abstract: "Hold this pane's machine awake until zen awake off or this pane closes. Again replaces the hold."
        )

        @Option(
            name: .customLong("for"),
            help: ArgumentHelp(
                "End the hold after this long, like 90s, 45m, 2h or 1h30m. Each number needs its unit. "
                    + "A week at most."))
        var duration: AwakeDuration?

        func validate() throws {
            if let duration, duration.seconds > AwakeCommands.longestHold {
                throw ValidationError("--for holds a week at most.")
            }
        }

        func run() async throws {
            let caller = try AwakeCommands.pane()
            print(try await AwakeCommands.answer(caller) { try await $0.holdAwake(caller, for: duration?.seconds) })
        }
    }

    struct Release: AsyncParsableCommand {
        static let configuration = CommandConfiguration(commandName: "off", abstract: "End this pane's hold.")

        func run() async throws {
            let caller = try AwakeCommands.pane()
            print(try await AwakeCommands.answer(caller) { try await $0.endAwake(caller) })
        }
    }

    struct Status: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the panes that hold this machine awake.")

        func run() async throws {
            let caller = MachineServer.resolve().caller
            print(try await AwakeCommands.answer(caller) { try await $0.awake(on: nil) })
        }
    }

    static func pane(environment: [String: String] = ProcessInfo.processInfo.environment) throws(ZenFailure) -> String {
        guard let caller = MachineServer.resolve(environment: environment).caller else {
            throw .app("zen awake holds for the pane it runs in. Run it in a pane.")
        }
        return caller
    }

    private static func answer(
        _ caller: String?, _ call: (ServerConnection) async throws -> ServerAwake
    ) async throws(ZenFailure) -> String {
        let awake = try await MachineServer.resolve().call(call)
        do {
            return try JSONOutput.text(AwakeAnswer(awake, caller: caller))
        } catch {
            throw .app(error.localizedDescription)
        }
    }
}

struct AwakeAnswer: Encodable, Equatable {
    struct Hold: Encodable, Equatable {
        let pane: String
        let name: String?
        let remaining: Int?
    }

    let on: Bool
    let pane: Hold?
    let panes: [Hold]
    let batteryStop: Int?

    init(_ awake: ServerAwake, caller: String?) {
        panes = awake.holds.map { Hold(pane: $0.terminal, name: $0.name, remaining: $0.remaining) }
        on = !panes.isEmpty
        pane = panes.first { $0.pane == caller }
        batteryStop = awake.batteryStop
    }
}

struct AwakeDuration: ExpressibleByArgument, Equatable {
    let seconds: Int

    init?(argument: String) {
        var total = 0
        var digits = ""
        var lastUnit = Int.max
        for character in argument {
            if character.isASCII, character.isNumber {
                digits.append(character)
                continue
            }
            let units: [Character: Int] = ["h": 60 * 60, "m": 60, "s": 1]
            guard let unit = units[character], unit < lastUnit, digits.count <= 6, let count = Int(digits) else {
                return nil
            }
            total += count * unit
            lastUnit = unit
            digits = ""
        }
        guard digits.isEmpty, total > 0 else { return nil }
        seconds = total
    }
}
