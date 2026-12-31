import Foundation
import TerminalKit
import ZenTermCore

// What runs in a pane: the chip its header, its tab and a picker draw, and the name zenterm-core gives it.
struct RunningProgram: Equatable {
    var process: ProcessIcon
    var name: String
}

extension RunningProgram {
    // An agent by its own name, since some run under a runtime (`gemini` is `node`); anything else by its program.
    init(in surface: TerminalSurface, agent: String? = nil) {
        process = agent.map { ProcessIcon.forAgent($0) } ?? ProcessIcon.running(in: surface)
        name = paneProgram(agent: agent, foreground: surface.foreground.map { ForegroundFacts($0) })
    }
}

extension PaneHeader.Content {
    init(named name: String?, running: RunningProgram, on surface: TerminalSurface, directory: URL?) {
        let facts = TerminalFacts(
            title: surface.title, directory: directory, foreground: surface.foreground, agent: nil)
        let text = paneHeader(given: name, running: running.name, facts: facts, home: HomeFolder.path)
        self.init(process: running.process, name: text.name, path: text.path)
    }
}

extension TerminalSurface {
    var programInFront: String? {
        foreground.flatMap { runningProgram(foreground: ForegroundFacts($0)) }
    }
}
