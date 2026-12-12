import AppKit

// Who asked ZenTerm to quit: a person at the keyboard, mouse or Dock, or code, a script, an updater or a logout.
enum QuitOrigin: Equatable {
    case person
    case code

    // A posted event carries its poster's pid, so a synthesized Cmd-Q runs the Quit action like a real one but is no
    // person's. The window server stamps a hardware event with this pid.
    static let hardwareSourcePID: Int64 = 0

    static let dockBundleIdentifier = "com.apple.dock"

    init(of event: NSEvent?) {
        guard let event, Self.personalTypes.contains(event.type), let cgEvent = event.cgEvent,
            cgEvent.getIntegerValueField(.eventSourceUnixProcessID) == Self.hardwareSourcePID
        else {
            self = .code
            return
        }
        self = .person
    }

    init(of appleEvent: NSAppleEventDescriptor?) {
        guard let appleEvent, appleEvent.eventClass == kCoreEventClass, appleEvent.eventID == kAEQuitApplication else {
            self = .code
            return
        }
        self.init(quitSentBy: appleEvent.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value)
    }

    // A quit Apple event comes from AppleScript, an updater, a logout or the Dock, and only the Dock's is a person's.
    init(
        quitSentBy sender: pid_t?,
        bundleIdentifierOf: (pid_t) -> String? = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
    ) {
        guard let sender, bundleIdentifierOf(sender) == Self.dockBundleIdentifier else {
            self = .code
            return
        }
        self = .person
    }

    private static let personalTypes: Set<NSEvent.EventType> = [
        .keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
    ]
}
