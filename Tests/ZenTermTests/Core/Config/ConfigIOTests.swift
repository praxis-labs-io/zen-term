import Foundation
import Testing
import WorktreeKit
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
struct ConfigIOTests {
    @Test func workspaceReadsAndWritesRunInSubmissionOrder() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = Workspace(title: "First", path: root, tabs: [], env: [:])
        let second = Workspace(title: "Second", path: root, tabs: [], env: [:])
        var snapshots: [[String]] = []

        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            ConfigLoader.loadWorkspaces(configRoot: root) { snapshots.append($0.map(\.title)) }
            for workspace in [first, second] {
                ConfigLoader.write(
                    configRoot: root,
                    {
                        #expect(!Thread.isMainThread)
                        #expect(String(cString: __dispatch_queue_get_label(nil)) == "com.zenterm.config-load")
                        try WorkspacesWriter.append(workspace, configRoot: $0)
                    }
                ) { result in
                    #expect(throws: Never.self) { try result.get() }
                }
                ConfigLoader.loadWorkspaces(configRoot: root) {
                    snapshots.append($0.map(\.title))
                    if workspace == second { finished.resume() }
                }
            }
        }

        #expect(snapshots == [[], ["First"], ["First", "Second"]])
    }

    @Test func generalConfigWritesOffMainAndReloadsBeforeTheNextWrite() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        ConfigLoader.defaultRootOverrideForTesting = root

        let result = await withCheckedContinuation { finished in
            AppConfig.write({
                #expect(!Thread.isMainThread)
                #expect(String(cString: __dispatch_queue_get_label(nil)) == "com.zenterm.config-load")
                try ConfigWriter.apply(scalars: ["font-size": "15"], configRoot: $0)
            }) { result in
                #expect(throws: Never.self) { try result.get() }
                #expect(Thread.isMainThread)
                #expect(GeneralConfig.current.fontSize == 15)
            }
            AppConfig.write(preparing: {
                #expect(Thread.isMainThread)
                let size = GeneralConfig.current.fontSize + 2
                return { try ConfigWriter.apply(scalars: ["font-size": String(Double(size))], configRoot: $0) }
            }) { result in finished.resume(returning: result) }
        }

        try result.get()
        #expect(GeneralConfig.current.fontSize == 17)
    }

    @Test func failedWriteReturnsAsynchronouslyOnMain() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let invalidRoot = root.appendingPathComponent("file")
        try Data().write(to: invalidRoot)
        var returned = false

        let result = await withCheckedContinuation { finished in
            ConfigLoader.write(
                configRoot: invalidRoot, { try ConfigWriter.apply(removals: ["font-size"], configRoot: $0) }
            ) {
                result in
                #expect(returned)
                #expect(Thread.isMainThread)
                finished.resume(returning: result)
            }
            returned = true
        }

        #expect(throws: (any Error).self) { try result.get() }
    }

    @Test func folderCheckRunsOffMainAndDeliversTheResultOnMain() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file")
        try Data().write(to: file)
        let validation = DirectoryValidation { url in
            #expect(!Thread.isMainThread)
            #expect(String(cString: __dispatch_queue_get_label(nil)) == "com.zenterm.config-validate")
            return DirectoryValidation.isDirectory(url)
        }

        for (url, exists) in [(root, true), (file, false)] {
            let actual = await withCheckedContinuation { finished in
                validation.check {
                    url
                } completion: { _, exists in
                    #expect(Thread.isMainThread)
                    finished.resume(returning: exists)
                }
            }
            #expect(actual == exists)
        }
    }

    @Test func replacingAFolderCheckDiscardsItsInFlightResult() async {
        let first = URL(fileURLWithPath: "/first", isDirectory: true)
        let second = URL(fileURLWithPath: "/second", isDirectory: true)
        let releaseFirst = DispatchSemaphore(value: 0)
        let checkStarted = AsyncStream<Void>.makeStream()
        let validation = DirectoryValidation { url in
            if url == first {
                checkStarted.continuation.yield(())
                releaseFirst.wait()
            }
            return url == second
        }

        var staleResultDelivered = false
        validation.check {
            first
        } completion: { _, _ in
            staleResultDelivered = true
        }
        var started = checkStarted.stream.makeAsyncIterator()
        _ = await started.next()

        let current = await withCheckedContinuation { finished in
            validation.check {
                second
            } completion: { _, exists in
                finished.resume(returning: exists)
            }
            releaseFirst.signal()
        }

        await withCheckedContinuation { (drained: CheckedContinuation<Void, Never>) in
            ConfigLoader.validationQueue.async(flags: .barrier) {
                DispatchQueue.main.async { drained.resume() }
            }
        }
        #expect(current)
        #expect(!staleResultDelivered)
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
