import SwiftUI

/// Centered icon + message for empty, no-result and failure states, with an optional button.
struct StatusMessageView: View {
    struct Action {
        let title: String
        let onTap: () -> Void
    }

    let symbol: String
    let message: String
    let action: Action?

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(.secondary)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let action {
                Button(action.title, action: action.onTap)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}

struct ErrorBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .padding(6)
    }
}
