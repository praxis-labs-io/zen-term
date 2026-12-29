import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct ControlEndpointTests {
    @Test func linuxTakesTheZenTermFolderUnderTheRuntimeDirectory() {
        let directory = ControlEndpoint.linuxDirectory(environment: ["XDG_RUNTIME_DIR": "/run/user/1000"], uid: 1000)
        #expect(directory.path == "/run/user/1000/zen-term")
    }

    @Test func linuxFallsBackToTmpWhenTheRuntimeDirectoryIsUnsetEmptyOrRelative() {
        let environments: [[String: String]] = [[:], ["XDG_RUNTIME_DIR": ""], ["XDG_RUNTIME_DIR": "run/user/501"]]
        for environment in environments {
            let directory = ControlEndpoint.linuxDirectory(environment: environment, uid: 501)
            #expect(directory.path == "/tmp/zen-term-501", "\(environment)")
        }
    }

    @Test func linuxSocketNamesStayDiscoverable() {
        let directory = ControlEndpoint.linuxDirectory(environment: ["XDG_RUNTIME_DIR": "/run/user/1000"], uid: 1000)
        let socket = directory.appendingPathComponent(
            ControlEndpoint.fileNamePrefix + "app" + ControlEndpoint.fileNameSuffix)
        #expect(socket.path == "/run/user/1000/zen-term/control.app.sock")
        #expect(ControlEndpoint.isSocketFileName(socket.lastPathComponent))
    }

    #if os(macOS)
        @Test func macOSKeepsApplicationSupport() {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            #expect(ControlEndpoint.directory == support.appendingPathComponent("ZenTerm", isDirectory: true))
            #expect(ControlEndpoint.directory.path.hasSuffix("/Library/Application Support/ZenTerm"))
        }
    #endif
}
