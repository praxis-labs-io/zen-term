import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
struct MachinesScreenTests {
    private struct Left {
        weak var view: NSView?
    }

    private final class Server {
        var machines: [TerminalKit.Machine]?
        var connects = 0
    }

    private let server = Server()
    private let clock = ManualClock()
    private let adds: MachineAdds
    private let screen: MachinesScreen

    init() {
        adds = MachineAdds(
            access: MachineAdds.Access(
                machines: { [server] in server.machines },
                makeSetup: { [server] in
                    { job in
                        server.connects += 1
                        return .neverRuns(job)
                    }
                },
                hosts: { ["box", "air"] }),
            session: MachineAdds.Session(
                host: MachineSetups.Host(present: { _, _ in false }, close: {}), report: { _, _ in true }))
        screen = MachinesScreen(adds: adds)
    }

    private func mountAndReadHosts(_ lifetime: ShowcaseLifetime) async -> OnboardingStepPiece {
        var piece: OnboardingStepPiece?
        await withCheckedContinuation { read in
            screen.onChange = { [weak screen] in
                screen?.onChange = {}
                read.resume()
            }
            piece = screen.mount(OnboardingStepContext(lifetime: lifetime, direction: .forward))
        }
        return piece!
    }

    @Test func leavingTheStep_freesItsRows_andStopsListening() async {
        server.machines = [Machine(id: "m", name: "mini", state: .connected, target: "mini")]
        for _ in 1...2 {
            let lifetime = ShowcaseLifetime(clock: clock)
            var piece: OnboardingStepPiece? = await mountAndReadHosts(lifetime)
            let left = autoreleasepool {
                let views = [piece!.view] + piece!.focusStops()
                piece = nil
                lifetime.cancel()
                return views.map { Left(view: $0) }
            }
            #expect(left.count == 4)
            #expect(left.allSatisfy { $0.view == nil })
            #expect(adds.onChange == nil)
            #expect(!clock.hasPendingWork)
        }
        #expect(server.connects == 0, "opening the step connects to nothing")
    }

    @Test func aSlowServer_turnsAddOff_andOnlyALateOneIsCalledGone() async {
        let lifetime = ShowcaseLifetime(clock: clock)
        let piece = await mountAndReadHosts(lifetime)
        func hosts() -> [MachineStepEntry] { screen.sections().flatMap(\.entries) }
        #expect(hosts().map(\.isEnabled) == [false, false])
        #expect(hosts().allSatisfy { $0.note == nil })

        clock.advance(by: AppDelegate.layoutLoadSeconds)
        #expect(hosts().map(\.note?.text).allSatisfy { $0 == "ZenTerm Server isn't running on this Mac." })

        server.machines = [Machine(id: "a", name: "air", state: .unreachable, target: "air")]
        adds.machinesChanged()
        let sections = screen.sections()
        #expect(sections.map(\.caption) == ["Your machines", "From your SSH config"])
        #expect(sections.flatMap(\.entries).map(\.title) == ["air", "box"])
        #expect(sections.last?.entries.map(\.isEnabled) == [true])
        withExtendedLifetime(piece) {}
        lifetime.cancel()
    }
}
