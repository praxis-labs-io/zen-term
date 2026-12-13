import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ClaudeSetupOfferCopyTests {
    @Test func theOffersCopyFitsTheToast() {
        let messages = [
            AgentSetupToasts.setupPrompt(for: .claude, in: "~/.claude").message,
            AgentSetupToasts.updatePrompt(for: .claude).message,
        ]
        for line in messages.flatMap({ $0.split(separator: "\n") }) {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
        let titles = [
            AgentSetupToasts.setupPrompt(for: .claude, in: "~/.claude").title,
            AgentSetupToasts.updatePrompt(for: .claude).title,
            AgentSetupToasts.updatedToast(for: .claude).title, AgentSetupToasts.updateFailedTitle(for: .claude),
        ]
        for title in titles {
            let width = (title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            #expect(width <= ToastView.titleMaxWidth, "truncates: \(title)")
        }
    }
}
