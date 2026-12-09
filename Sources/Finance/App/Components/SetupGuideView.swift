import SwiftUI

/// Step-by-step help for creating credentials in a web dashboard, plus the same steps as a prompt
/// for a browser AI agent. Prompts always tell the agent to leave secret values alone.
struct SetupGuide {
    let title: String
    let steps: [String]
    let agentPrompt: String
    let pageTitle: String
    let pageURL: URL?
}

struct SetupGuideView: View {
    let guide: SetupGuide

    @State private var isExpanded = false
    @State private var didCopyPrompt = false

    var body: some View {
        DisclosureGroup(guide.title, isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { step in
                    Text("\(step.offset + 1). \(step.element)")
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
            .padding(.top, 4)
        }
        .font(.caption)
    }

    private var actions: some View {
        HStack {
            if let url = guide.pageURL {
                Link(guide.pageTitle, destination: url)
            }
            Spacer()
            Button(didCopyPrompt ? "Copied" : "Copy Prompt for AI Agent", action: copyPrompt)
                .controlSize(.small)
                .help("Paste into a browser AI agent. It stops before creating anything secret and never reads secret values.")
        }
    }

    /// The prompt holds no secret, so the regular clipboard is fine.
    private func copyPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(guide.agentPrompt, forType: .string)
        didCopyPrompt = true
    }
}
