import SwiftUI

/// The keys that answer most prompts, for one the bridge could not read the choices of.
struct KeyPad: View {
    let press: (_ key: String, _ label: String) -> Void

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow { ForEach(["1", "2", "3", "4"], id: \.self) { number in key(number, number) } }
            GridRow {
                key("esc", "Escape", shown: "Esc")
                key("up", "Up", symbol: "arrow.up")
                key("down", "Down", symbol: "arrow.down")
                key("enter", "Return", symbol: "return")
            }
        }
    }

    private func key(_ key: String, _ label: String, shown: String? = nil, symbol: String? = nil) -> some View {
        Button {
            press(key, label)
        } label: {
            if let symbol { Image(systemName: symbol) } else { Text(shown ?? label) }
        }
        .buttonStyle(WideButton())
        .accessibilityLabel(label)
    }
}
