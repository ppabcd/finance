import CoreImage
import SwiftUI

/// The pairing QR code for a new phone. It holds the keys to the ledger, so it says so, and it
/// closes by itself after ten minutes, when the one-time code expires anyway.
struct PairingSheet: View {
    static let lifetime: Duration = .seconds(10 * 60)

    let payload: PairingPayload
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("Add a Phone").font(.headline)
            if let image = PairingQRCode.image(for: payload.text) {
                Image(decorative: image, scale: 1).interpolation(.none).resizable().frame(width: 280, height: 280)
            }
            Text("Scan this with Finance on your phone. This code holds the keys to your ledger: "
                 + "don't share or photograph it. It works once, for ten minutes.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: 380)
        .task {
            guard (try? await Task.sleep(for: Self.lifetime)) != nil else { return }
            close()
        }
    }
}

extension PairingPayload: Identifiable {
    var id: String { code }
}

/// Draws text as a QR code with Core Image, sharp at any size.
enum PairingQRCode {
    static func image(for text: String) -> CGImage? {
        guard let generator = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        generator.setValue(Data(text.utf8), forKey: "inputMessage")
        generator.setValue("M", forKey: "inputCorrectionLevel")
        guard let code = generator.outputImage else { return nil }
        let scaled = code.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return CIContext().createCGImage(scaled, from: scaled.extent)
    }
}
