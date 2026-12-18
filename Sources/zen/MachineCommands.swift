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
            let server = try ServerPaneVerbs.showing(connection).server
            let (reply, here) = try await server.call { (try await $0.machineList(), $0.machineName) }
            print(try Self.text(reply, here: here))
        }

        static func text(_ reply: Data, here: String?) throws -> String {
            guard var object = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
                throw ValidationError("The server returned an invalid machine list.")
            }
            object["here"] = here
            let data = try JSONSerialization.data(
                withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }
    }
}
