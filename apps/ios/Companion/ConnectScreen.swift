import AVFoundation
import SwiftUI
import VisionKit

struct ConnectScreen: View {
    @Environment(Companion.self) private var companion
    @Environment(\.theme) private var theme
    @State private var code = ""
    @State private var isScanning = false
    @State private var cameraRefusal: String?

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Connect to Your Mac").font(.title.weight(.semibold))
            Text(
                "Scan the code your Mac shows. It gives this phone your shell, so keep it to yourself."
            )
            .foregroundStyle(theme.subtle)
            .multilineTextAlignment(.center)
            if let refusal = cameraRefusal ?? companion.refusal {
                Text(refusal).foregroundStyle(theme.blocked).multilineTextAlignment(.center)
            }
            Spacer()
            if DataScannerViewController.isSupported {
                Button("Scan Code") { Task { await scan() } }
                    .buttonStyle(WideButton(isMain: true))
            }
            HStack {
                SecureField("Or paste it here", text: $code)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { connect(with: code) }
                    .padding(.leading, 20)
                Button("Connect", systemImage: "arrow.up") { connect(with: code) }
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
                connect(with: found)
            } onFailed: {
                isScanning = false
                cameraRefusal = "The camera stopped. Scan again, or paste the code."
            }
            .ignoresSafeArea()
        }
    }

    private func scan() async {
        let isAllowed = await AVCaptureDevice.requestAccess(for: .video) && DataScannerViewController.isAvailable
        cameraRefusal =
            isAllowed ? nil : "ZenTerm needs the camera to scan. Turn it on for ZenTerm in Settings, or paste the code."
        isScanning = isAllowed
    }

    private func connect(with code: String) {
        cameraRefusal = nil
        companion.connect(with: code)
    }
}
