import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct UpdateEntryPointTests {
    private func release(isCritical: Bool = false) -> AppUpdate.Release {
        AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: isCritical)
    }

    @Test func itHoldsStill_fromTheOfferToTheRelaunch() {
        let release = release()
        let offered = UpdateEntryPoint(.available(release))

        #expect(offered?.title == "ZenTerm 9.9.9 Available")
        #expect(offered?.action == "What's New")
        let later: [AppUpdate.Status] = [
            .downloading(release, fraction: 0.4), .preparing(release, fraction: nil), .ready(release),
            .failed(release), .retrying(release),
        ]
        for status in later { #expect(UpdateEntryPoint(status) == offered) }
    }

    @Test func anUnknownRelease_namesNoVersion() {
        let entry = UpdateEntryPoint(.downloading(nil, fraction: 0.4))

        #expect(entry?.title == "Update Available")
        #expect(entry?.action == "View Update")
    }

    @Test func aSecurityUpdate_isSpoken_andStaysCriticalThroughReady() {
        for status in [AppUpdate.Status.available(release(isCritical: true)), .ready(release(isCritical: true))] {
            let entry = UpdateEntryPoint(status)
            #expect(entry?.isCritical == true)
            #expect(entry?.title == "ZenTerm 9.9.9 Available", "the card itself says nothing more")
            #expect(entry?.accessibilityLabel == "Security Update, ZenTerm 9.9.9 Available, What's New")
        }
        #expect(UpdateEntryPoint(.ready(release()))?.accessibilityLabel == "ZenTerm 9.9.9 Available, What's New")
    }
}
