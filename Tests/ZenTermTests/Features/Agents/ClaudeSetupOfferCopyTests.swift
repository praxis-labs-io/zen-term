import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ClaudeSetupOfferCopyTests {
    @Test func theOffersCopyFitsTheToast() {
        let messages = [
            WindowController.claudeSetupOfferMessage(in: "~/.claude"), WindowController.claudeUpdateOfferMessage,
        ]
        for line in messages.flatMap({ $0.split(separator: "\n") }) {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
        let titles = [
            WindowController.claudeSetupOffer(in: "~/.claude").title, WindowController.claudeUpdateOffer.title,
            WindowController.claudeUpdatedToast.title, WindowController.claudeUpdateFailedTitle,
        ]
        for title in titles {
            let width = (title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            #expect(width <= ToastView.titleMaxWidth, "truncates: \(title)")
        }
    }
}
