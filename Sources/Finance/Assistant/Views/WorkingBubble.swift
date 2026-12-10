import SwiftUI

/// Shown under the conversation while the assistant works: what it is doing, for how long, and Stop.
struct WorkingBubble: View {
    @EnvironmentObject private var assistant: Assistant
    @EnvironmentObject private var toolBox: ToolBox

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(status).font(.callout)
                if let started = assistant.startedWorking {
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        Text("\(Int(context.date.timeIntervalSince(started)))s")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            Button("Stop", action: assistant.stop).controlSize(.small)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var status: String {
        if toolBox.pendingApproval != nil { return "Waiting for you to allow a tool…" }
        if let progress = assistant.progress { return progress + "…" }
        if let tool = toolBox.usedTools.last { return "Using \(tool)…" }
        return "Thinking…"
    }
}
