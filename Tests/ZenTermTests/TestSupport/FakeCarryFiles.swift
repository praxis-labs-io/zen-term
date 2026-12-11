import Foundation
import WorktreeKit
import ZenTermTestSupport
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
        var copyRunFailure: Error?
        var factsFail = false
        var appearing: Set<String> = []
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

    func failCopyRuns(_ error: Error) {
        state.withLock { $0.copyRunFailure = error }
    }

    func failFacts() {
        state.withLock { $0.factsFail = true }
    }

    func appearsAfterTheCheck(_ url: URL) {
        state.withLock { _ = $0.appearing.insert(url.standardizedFileURL.path) }
    }

    private func add(_ url: URL, _ kind: CarryScript.Facts.Kind, resolved: URL?) {
        let path = url.standardizedFileURL.path
        state.withLock {
            $0.entries[path] = CarryScript.Facts(kind: kind, resolved: resolved?.standardizedFileURL.path ?? path)
        }
    }

    private func facts(of paths: [String]) -> Result<Subprocess.Output, Error> {
        let (entries, fails) = state.withLock { ($0.entries, $0.factsFail) }
        guard !fails else { return .success(Subprocess.Output(status: 1, stdout: "", stderr: "")) }
        let fields = paths.flatMap { path -> [String] in
            if let known = entries[path] { return [code(known.kind), known.resolved] }
            var ancestor = (path as NSString).deletingLastPathComponent
            while entries[ancestor] == nil, ancestor != "/" {
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            return ["-", entries[ancestor]?.resolved ?? "/"]
        }
        return .success(Subprocess.Output(status: 0, stdout: fields.map { $0 + "\0" }.joined(), stderr: ""))
    }

    private func copy(_ args: [String]) -> Result<Subprocess.Output, Error> {
        let pairs = stride(from: 0, to: args.count - 1, by: 2).map { Copy(from: args[$0], to: args[$0 + 1]) }
        let (failure, runFailure, appearing) = state.withLock { state in
            state.copies.append(pairs)
            return (state.copyFailure, state.copyRunFailure, state.appearing)
        }
        if let runFailure { return .failure(runFailure) }
        let found = pairs.map(\.to).filter(appearing.contains).map { $0 + "\0" }.joined()
        return .success(Subprocess.Output(status: failure == nil ? 0 : 1, stdout: found, stderr: failure ?? ""))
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
