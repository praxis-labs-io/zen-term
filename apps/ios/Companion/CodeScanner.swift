import SwiftUI
import VisionKit

/// The camera, until it reads a QR code or cannot go on.
struct CodeScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    let onFailed: () -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onFound = onFound
        context.coordinator.onFailed = onFailed
        do { try scanner.startScanning() } catch { Task { onFailed() } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound, onFailed: onFailed) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onFound: (String) -> Void
        var onFailed: () -> Void

        init(onFound: @escaping (String) -> Void, onFailed: @escaping () -> Void) {
            self.onFound = onFound
            self.onFailed = onFailed
        }

        func dataScanner(
            _ scanner: DataScannerViewController,
            becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
        ) {
            onFailed()
        }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for case .barcode(let code) in items {
                guard let text = code.payloadStringValue else { continue }
                scanner.stopScanning()
                return onFound(text)
            }
        }
    }
}
