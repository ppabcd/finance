import SwiftUI
import VisionKit

/// Pairs this iPhone from the code an unlocked Mac shows: scanned with the camera, or pasted.
/// What pairing does with the text is up to `onPairingText`.
struct PairingScreen: View {
    let onPairingText: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pastedText = ""
    @State private var isScanning = false
    @State private var isPairing = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                Button("Scan the Code on Your Mac", systemImage: "qrcode.viewfinder") { isScanning = true }
                    .disabled(!Self.canScan || isPairing)
            } footer: {
                Text("The code holds the keys to your ledger. Scan it only from your own Mac, and don't share it.")
            }
            Section("Or paste it") {
                TextField("finance-pair:…", text: $pastedText, axis: .vertical)
                    .lineLimit(3...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                Button("Pair") { submit(pastedText) }.disabled(PairingText.trimmed(pastedText).isEmpty || isPairing)
            }
            if isPairing { ProgressView("Pairing…") }
            if let failure { ErrorBanner(message: failure) }
        }
        .navigationTitle("Pair with Your Mac")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isScanning) { scannerSheet }
        .onDisappear { pastedText = "" }
    }

    private var scannerSheet: some View {
        NavigationStack {
            PairingScanner { scanned in
                isScanning = false
                submit(scanned)
            }
            .ignoresSafeArea()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isScanning = false } }
            }
        }
    }

    private static var canScan: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    private func submit(_ text: String) {
        let pairingText = PairingText.trimmed(text)
        guard PairingText.looksLikePairing(pairingText) else { return failure = PairingTextError.notAPairingCode.errorDescription }
        isPairing = true
        Task {
            defer { isPairing = false }
            do {
                try await onPairingText(pairingText)
                pastedText = ""
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
