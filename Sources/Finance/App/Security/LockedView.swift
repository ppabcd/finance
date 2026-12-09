import SwiftUI

struct LockedView: View {
    let failureMessage: String?
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Locked").font(.headline)
            Text("Unlock with Touch ID or your Mac password.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Unlock", action: onUnlock)
                .keyboardShortcut(.defaultAction)
            if let failureMessage {
                ErrorBanner(message: failureMessage)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
