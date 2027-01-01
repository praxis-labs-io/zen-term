import SwiftUI
import VisionKit

struct ConnectScreen: View {
    @Environment(Companion.self) private var companion
    @Environment(\.theme) private var theme
    @State private var code = ""
    @State private var isScanning = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Connect to Your Mac").font(.title.weight(.semibold))
            Text(
                "Scan the code your Mac shows. It gives this phone your shell, so keep it to yourself."
            )
            .foregroundStyle(theme.subtle)
            .multilineTextAlignment(.center)
            if let refusal = companion.refusal {
                Text(refusal).foregroundStyle(theme.blocked).multilineTextAlignment(.center)
            }
            Spacer()
            if DataScannerViewController.isSupported {
                Button("Scan Code") { isScanning = true }
                    .buttonStyle(WideButton(isMain: true))
            }
            HStack {
                SecureField("Or paste it here", text: $code)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { companion.connect(with: code) }
                    .padding(.leading, 20)
                Button("Connect", systemImage: "arrow.up") { companion.connect(with: code) }
                    .buttonStyle(RoundButton(isMain: true))
                    .disabled(code.isEmpty)
            }
            .modifier(Field())
        }
        .padding(20)
        .foregroundStyle(theme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background)
        .sheet(isPresented: $isScanning) {
            CodeScanner { found in
                isScanning = false
                companion.connect(with: found)
            }
            .ignoresSafeArea()
        }
    }
}
