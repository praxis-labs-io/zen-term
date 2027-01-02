import AgentSetup
import ArgumentParser
import Foundation

struct LessonCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "lesson",
        abstract: "Start an agent on the ZenTerm lesson in this pane. ZenTerm runs it for onboarding.",
        shouldDisplay: false)

    @Argument(help: "The agent that gives the lesson.")
    var agent: ManagedAgent

    // The address goes in written out, because `/zen-start` takes it as proof that this pane is the lesson's.
    func agentArguments(environment: [String: String]) throws(ZenFailure) -> [String] {
        guard let address = environment[MachineServer.callerKey], Self.isTerminal(address) else {
            throw .app("Run zen lesson inside a ZenTerm pane.")
        }
        return (agent == .agy ? ["-i"] : []) + ["/zen-start --pane \(address)"]
    }

    func run() throws {
        let environment = ProcessInfo.processInfo.environment
        let arguments = try agentArguments(environment: environment)
        guard agent != .agy else { return try AgyCommand.parse(arguments).run() }
        try AgentLauncher.exec(
            agent.rawValue, displayName: agent.displayName, arguments: arguments, environment: environment)
    }

    private static func isTerminal(_ address: String) -> Bool {
        let number = address.dropFirst()
        return address.first == "t" && !number.isEmpty && number.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }
}

extension ManagedAgent: ExpressibleByArgument {}
