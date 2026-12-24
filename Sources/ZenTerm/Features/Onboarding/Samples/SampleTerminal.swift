import Foundation

// What one example pane shows at one moment. Its cursor is always in one place: the composer if there is one,
// else the shell's prompt, else the line a running program prints next.
struct SampleTerminal: Equatable {
    typealias Line = SampleText.Line

    // What Claude Code prints when it starts.
    struct Banner: Equatable {
        let version: String
        let model: String
        let path: String
    }

    enum Block: Equatable {
        case banner(Banner)
        case request(String)
        case reply(String)
        // An agent at work. The next thing it prints takes this one's place.
        case working(String)
        case output([Line])
    }

    // An agent's prompt between its rules, and the lines under it.
    struct Composer: Equatable {
        var placeholder = ""
        let status: Line
        var trailing: Line = []
        var mode: Line = []
    }

    var blocks: [Block] = []
    var composer: Composer?
    // What is typed so far, or nil while a program holds the shell.
    var input: String? = ""

    static func command(_ text: String) -> Line { [.init(text: "❯ ", tone: .prompt), .init(text: text)] }

    mutating func submit() {
        guard let text = input else { return }
        if composer == nil {
            write([Self.command(text)])
            input = nil
        } else {
            add(.request(text))
            composer?.placeholder = ""
            input = ""
        }
    }

    mutating func add(_ block: Block) {
        if case .working = blocks.last { blocks.removeLast() }
        blocks.append(block)
    }

    mutating func write(_ lines: [Line]) {
        guard case .output(let printed) = blocks.last else { return add(.output(lines)) }
        blocks[blocks.count - 1] = .output(printed + lines)
    }
}
