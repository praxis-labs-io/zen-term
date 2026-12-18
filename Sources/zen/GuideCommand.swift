import AgentSetup
import ArgumentParser

struct GuideCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "guide",
        abstract: "Print how to do one kind of work with zen, for an agent to read before it starts.",
        discussion: "Topics:\n" + topics)

    static let topics = ZenGuide.allCases
        .map { "  " + $0.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0) + $0.summary }
        .joined(separator: "\n")

    @Argument(help: "The topic to print. Without one, zen lists the topics.")
    var topic: ZenGuide?

    func run() throws {
        print(try output { $0.text() }, terminator: "")
    }

    func output(read: (ZenGuide) -> String?) throws(ZenFailure) -> String {
        guard let topic else { return Self.topics + "\n" }
        guard let text = read(topic) else {
            throw .app(
                "zen can't find the guides it ships with. Run the zen inside ZenTerm, at "
                    + "ZenTerm.app/Contents/MacOS/zen.")
        }
        return text
    }
}

extension ZenGuide: ExpressibleByArgument {}
