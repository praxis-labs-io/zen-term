import AppKit
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
func sendKeys(_ keys: [TypedKey], to controller: WindowController) throws {
    let interceptor = KeyInterceptor()
    interceptor.onKeyToFocus = { [unowned controller] in
        controller.keyReachedFocus($0)
        return false
    }
    for key in keys {
        if let routed = interceptor.route(try key.event(in: controller.window)) {
            controller.window.sendEvent(routed)
        }
    }
}

@MainActor
func sendKeys(typing text: String, to controller: WindowController) throws {
    try sendKeys(text.map { .character(String($0)) }, to: controller)
}
