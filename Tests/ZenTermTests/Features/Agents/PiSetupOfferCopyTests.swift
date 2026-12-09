import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PiSetupOfferCopyTests {
    @Test func theOffersCopyFitsTheToast() {
        let messages = [AgentSetupToasts.piSetupOfferMessage(in: "~/.pi/agent"), AgentSetupToasts.piUpdateOfferMessage]
        for line in messages.flatMap({ $0.split(separator: "\n") }) {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
        let titles = [
            AgentSetupToasts.piSetupOffer(in: "~/.pi/agent").title, AgentSetupToasts.piUpdateOffer.title,
            AgentSetupToasts.piUpdatedToast.title, AgentSetupToasts.piUpdateFailedTitle,
        ]
        for title in titles {
            let width = (title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            #expect(width <= ToastView.titleMaxWidth, "truncates: \(title)")
        }
    }
}
