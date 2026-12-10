import ArgumentParser
import Foundation

struct MachineCommands: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "machine",
        abstract: "See the machines this machine's server has added. Add Machine in ZenTerm adds and removes them.",
        subcommands: [List.self])

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "ls",
            abstract: "Print the machines this machine's server has added, with each one's state, as JSON.")

        @OptionGroup var connection: ConnectionOptions

        func run() async throws {
            let reply = try await ServerPaneVerbs.showing(connection).server.call { try await $0.machineList() }
            print(try Self.text(reply))
        }

        static func text(_ reply: Data) throws -> String {
            let object = try JSONSerialization.jsonObject(with: reply)
            let data = try JSONSerialization.data(
                withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }
    }
}
