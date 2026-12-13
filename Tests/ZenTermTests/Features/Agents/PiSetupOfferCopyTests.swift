import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PiSetupOfferCopyTests {
    @Test func theOffersCopyFitsTheToast() {
        let messages = [
            AgentSetupToasts.setupPrompt(for: .pi, in: "~/.pi/agent").message,
            AgentSetupToasts.updatePrompt(for: .pi).message,
        ]
        for line in messages.flatMap({ $0.split(separator: "\n") }) {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth, "wraps: \(line)")
        }
        let titles = [
            AgentSetupToasts.setupPrompt(for: .pi, in: "~/.pi/agent").title,
            AgentSetupToasts.updatePrompt(for: .pi).title,
            AgentSetupToasts.updatedToast(for: .pi).title, AgentSetupToasts.updateFailedTitle(for: .pi),
        ]
        for title in titles {
            let width = (title as NSString).size(withAttributes: [.font: ToastView.titleFont]).width
            #expect(width <= ToastView.titleMaxWidth, "truncates: \(title)")
        }
    }
}
