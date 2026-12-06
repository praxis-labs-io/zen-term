import AppKit
import ZenTermTestSupport

@testable import ZenTerm

// Keys go through `KeyInterceptor` and then the window, the path they take before the responder chain.
@MainActor
func sendKeys(_ keys: [TypedKey], to controller: WindowController) throws {
    let interceptor = KeyInterceptor()
    interceptor.onKeyToFocus = { [unowned controller] in controller.keyReachedFocus($0) }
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

@MainActor
func pressChord(
    _ characters: String, _ flags: NSEvent.ModifierFlags, keyCode: UInt16, in controller: WindowController
) throws {
    let interceptor = KeyInterceptor()
    interceptor.setKeymap(GeneralConfig.current.keymap)
    interceptor.passThroughGuard = { [unowned controller] chord, action in
        controller.passesThrough(chord, as: action, firstResponder: controller.window.firstResponder)
    }
    interceptor.onReservedChord = { [unowned controller] in controller.handle($0) }
    interceptor.onKeyToFocus = { [unowned controller] in controller.keyReachedFocus($0) }
    let event = try TypedKey.chord(characters, flags, keyCode: keyCode).event(in: controller.window)
    if let routed = interceptor.route(event) { controller.window.sendEvent(routed) }
}
