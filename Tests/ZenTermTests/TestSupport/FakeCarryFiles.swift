import Foundation
import os

@testable import ZenTerm

// Answers CarryScript's two runs from a map of paths and records each copy, so a carry test starts no shell.
nonisolated final class FakeCarryFiles: Sendable {
    struct Copy: Equatable {
        let from: String
        let to: String
    }

    private struct State {
        var entries: [String: CarryScript.Facts] = [:]
        var copies: [[Copy]] = []
        var copyFailure: String?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    static func install(on runner: FakeRunner) -> FakeCarryFiles {
        let files = FakeCarryFiles()
        runner.answerScript(CarryScript.factsScript) { files.facts(of: $0) }
        runner.answerScript(CarryScript.copyScript) { files.copy($0) }
        return files
    }

    var copies: [[Copy]] { state.withLock { $0.copies } }

    func directory(_ url: URL, resolved: URL? = nil) {
        add(url, .directory, resolved: resolved)
    }

    func file(_ url: URL, resolved: URL? = nil) {
        add(url, .file, resolved: resolved)
    }

    func danglingLink(_ url: URL) {
        add(url, .danglingLink, resolved: nil)
    }

    func failCopies(_ stderr: String) {
        state.withLock { $0.copyFailure = stderr }
    }

    private func add(_ url: URL, _ kind: CarryScript.Facts.Kind, resolved: URL?) {
        let path = url.standardizedFileURL.path
        state.withLock {
            $0.entries[path] = CarryScript.Facts(kind: kind, resolved: resolved?.standardizedFileURL.path ?? path)
        }
    }

    private func facts(of paths: [String]) -> Subprocess.Output {
        let entries = state.withLock { $0.entries }
        let fields = paths.flatMap { path -> [String] in
            if let known = entries[path] { return [code(known.kind), known.resolved] }
            var ancestor = (path as NSString).deletingLastPathComponent
            while entries[ancestor] == nil, ancestor != "/" {
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            return ["-", entries[ancestor]?.resolved ?? "/"]
        }
        return Subprocess.Output(status: 0, stdout: fields.map { $0 + "\0" }.joined(), stderr: "")
    }

    private func copy(_ args: [String]) -> Subprocess.Output {
        let pairs = stride(from: 0, to: args.count - 1, by: 2).map { Copy(from: args[$0], to: args[$0 + 1]) }
        let failure = state.withLock { state -> String? in
            state.copies.append(pairs)
            return state.copyFailure
        }
        return Subprocess.Output(status: failure == nil ? 0 : 1, stdout: "", stderr: failure ?? "")
    }

    private func code(_ kind: CarryScript.Facts.Kind) -> String {
        switch kind {
        case .missing: return "-"
        case .file: return "f"
        case .directory: return "d"
        case .danglingLink: return "l"
        }
    }
}
