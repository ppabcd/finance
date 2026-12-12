import SwiftUI
import VisionKit

/// The camera, looking for a QR code that holds a `finance-pair:` text. Reports the first one.
struct PairingScanner: UIViewControllerRepresentable {
    let onScanned: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onScanned: onScanned)
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onScanned: (String) -> Void
        private var hasReported = false

        init(onScanned: @escaping (String) -> Void) {
            self.onScanned = onScanned
        }

        // strict-rules: ignore KR004 VisionKit's delegate method name
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !hasReported, let text = addedItems.compactMap(Self.pairingText).first else { return }
            hasReported = true
            scanner.stopScanning()
            onScanned(text)
        }

        private static func pairingText(in item: RecognizedItem) -> String? {
            guard case .barcode(let barcode) = item, let text = barcode.payloadStringValue else { return nil }
            return PairingText.looksLikePairing(text) ? text : nil
        }
    }
}
