import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ClaudeSetupOfferCopyTests {
    @Test func theOffersCopyFitsTheToast() {
        let messages = [
            AgentSetupToasts.claudeSetupOfferMessage(in: "~/.claude"), AgentSetupToasts.claudeUpdateOfferMessage,
        ]
        for line in messages.flatMap({ $0.split(separator: "\n") }) {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
        let titles = [
            AgentSetupToasts.claudeSetupOffer(in: "~/.claude").title, AgentSetupToasts.claudeUpdateOffer.title,
            AgentSetupToasts.claudeUpdatedToast.title, AgentSetupToasts.claudeUpdateFailedTitle,
        ]
        for title in titles {
            let width = (title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            #expect(width <= ToastView.titleMaxWidth, "truncates: \(title)")
        }
    }
}
