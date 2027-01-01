import SwiftUI

/// Ends a terminal from its row in the list, once the person has read what stops with it.
struct EndMenu: ViewModifier {
    let row: Row

    @Environment(Companion.self) private var companion
    @State private var isEnding = false
    @State private var refusal: String?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if row.actions.end { Button("End…", systemImage: "xmark", role: .destructive) { isEnding = true } }
            }
            .confirmationDialog(row.endWarning, isPresented: $isEnding, titleVisibility: .visible) {
                Button("End", role: .destructive) { Task { await end() } }
            }
            .alert(refusal ?? "", isPresented: isRefused) {
                Button("Dismiss", role: .cancel) {}
            }
    }

    private var isRefused: Binding<Bool> {
        Binding {
            refusal != nil
        } set: {
            if !$0 { refusal = nil }
        }
    }

    private func end() async {
        do {
            _ = try await companion.bridge?.act(TerminalAction(terminal: row.address, action: "end"))
        } catch BridgeError.declined(let why) {
            refusal = why
        } catch {
            refusal = "Your Mac did not say whether it ended. Check the list before you try again."
        }
    }
}
