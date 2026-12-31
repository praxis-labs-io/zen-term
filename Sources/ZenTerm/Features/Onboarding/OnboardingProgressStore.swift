import Foundation

// Completion has a key of its own, so a copy of the app still open on a step can never write over it.
final class OnboardingProgressStore {
    private typealias Screen = OnboardingNavigation.Screen
    private static let stepKey = "Onboarding.step"
    private static let completeKey = "Onboarding.complete"
    // The first onboarding saved its step's position as a number, and -1 once finished or skipped.
    private static let firstVersionKey = "Onboarding.v1"
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }

    var isComplete: Bool { defaults.bool(forKey: Self.completeKey) || firstVersionStep < 0 }

    var screen: OnboardingNavigation.Screen {
        get {
            if let saved = defaults.string(forKey: Self.stepKey) { return Screen(rawValue: saved) ?? .welcome }
            return firstVersionStep > 0 ? Screen.welcome.next ?? .welcome : .welcome
        }
        set { defaults.set(newValue.rawValue, forKey: Self.stepKey) }
    }

    var folders: [URL] {
        get { (defaults.stringArray(forKey: "Onboarding.folders") ?? []).map { URL(fileURLWithPath: $0) } }
        set { defaults.set(newValue.map(\.path), forKey: "Onboarding.folders") }
    }

    func complete() {
        defaults.set(true, forKey: Self.completeKey)
        defaults.removeObject(forKey: "Onboarding.folders")
    }

    private var firstVersionStep: Int { defaults.integer(forKey: Self.firstVersionKey) }
}
