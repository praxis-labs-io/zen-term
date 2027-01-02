import AppKit

@testable import ZenTerm

extension KeyInterceptor {
    static func passingTextEdits(
        to firstResponder: @escaping () -> NSResponder?, inRepoPicker: Bool = false
    ) -> KeyInterceptor {
        let keys = KeyInterceptor()
        keys.passThroughGuard = { chord, action in
            TextEditingChords.owns(chord, firstResponder: firstResponder())
                || inRepoPicker
                    && PickerChordGuard.shouldPassThrough(
                        action: action, repoPickerIsOpen: true, sidebarHasFocus: false)
        }
        return keys
    }
}
