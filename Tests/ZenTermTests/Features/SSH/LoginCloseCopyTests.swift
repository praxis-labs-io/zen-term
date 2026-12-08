import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct LoginCloseCopyTests {
    private func height(_ text: String) -> CGFloat {
        (text as NSString).boundingRect(
            with: NSSize(width: ToastView.messageMaxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin], attributes: [.font: ToastView.messageFont]
        ).height
    }

    @Test(arguments: ["pane", "drawer", "tab"])
    func theLoginCloseCopyFitsTwoLinesOfTheToast(closing: String) throws {
        let target = try #require(CloseWarning.LoginTarget(rawValue: closing))
        let message = CloseWarning.message(closing: .login(host: "devbox", closing: target), naming: [])

        #expect(height(message) <= height("One\nTwo"), "\(message)")
    }
}
