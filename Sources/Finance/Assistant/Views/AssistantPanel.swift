import SwiftUI

/// The assistant beside the ledger: the month's report, the conversation, a tool call waiting for
/// approval, quick jobs, and the message field.
struct AssistantPanel: View {
    @EnvironmentObject private var assistant: Assistant
    @EnvironmentObject private var toolBox: ToolBox
    @EnvironmentObject private var navigation: AppNavigation
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let failure = assistant.failure { ErrorBanner(message: failure) }
            conversation
            if let request = toolBox.pendingApproval { ToolApprovalCard(request: request) }
            Divider()
            quickJobs
            composer
        }
        .frame(minWidth: 300, idealWidth: 360)
        .onAppear(perform: assistant.load)
    }

    private var header: some View {
        HStack {
            Label("Assistant", systemImage: "sparkles").font(.headline)
            Spacer()
            Menu {
                Button("Clear Conversation", action: assistant.clearConversation)
                    .disabled(assistant.contents?.conversation.isEmpty ?? true)
                Button("Assistant Settings…", action: navigation.openSettings)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    MonthReportCard(month: navigation.month)
                    ForEach(assistant.contents?.conversation ?? []) { ChatBubble(entry: $0).id($0.id) }
                    if assistant.isWorking { WorkingBubble().id("working") }
                }
                .padding(12)
            }
            .onChange(of: assistant.contents?.conversation.last?.id) { _, last in
                if let last { withAnimation { reader.scrollTo(last, anchor: .bottom) } }
            }
            .onChange(of: assistant.isWorking) { _, working in
                if working { withAnimation { reader.scrollTo("working", anchor: .bottom) } }
            }
        }
    }

    private var quickJobs: some View {
        HStack(spacing: 6) {
            Button("Report") { assistant.writeReport(for: navigation.month) }
                .help("Write a report for the month the ledger shows")
            Button("Categorize", action: assistant.categorizeUncategorized)
                .help("Give every transaction without a category one of yours")
            Button("Read Unread", action: assistant.readUnreadReceipts)
                .help("Let the model read receipts no template could read")
            Spacer()
        }
        .controlSize(.small)
        .disabled(assistant.isWorking)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Ask about your money…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
            Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                .buttonStyle(.borderless)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || assistant.isWorking)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(12)
    }

    private func send() {
        assistant.send(draft)
        draft = ""
    }
}

/// The saved report for the month the ledger shows, if one was written.
struct MonthReportCard: View {
    let month: DateInterval
    @EnvironmentObject private var assistant: Assistant

    var body: some View {
        if let report = assistant.report(for: month) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Report · \(month.start.formatted(.dateTime.month(.wide).year()))").font(.caption.bold())
                    Spacer()
                    Button("Remove Report", systemImage: "xmark") { assistant.removeReport(for: month) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove this month's report")
                }
                ForEach(Array(assistant.reportVisuals(for: month).enumerated()), id: \.offset) { _, visual in
                    VisualCard(visual: visual)
                }
                MarkdownText(text: report).font(.callout)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct ChatBubble: View {
    let entry: ChatEntry

    var body: some View {
        switch entry.role {
        case .owner:
            HStack {
                Spacer(minLength: 40)
                Text(entry.text).padding(8).background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            }
            .textSelection(.enabled)
        case .assistant:
            MarkdownText(text: entry.text)
        case .visual:
            if let visual = entry.visual { VisualCard(visual: visual) }
        case .activity:
            Text(entry.text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A tool call that would change something, shown with its arguments until the owner decides.
struct ToolApprovalCard: View {
    let request: ToolApprovalRequest
    @EnvironmentObject private var toolBox: ToolBox

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Allow \(request.tool.originalName)?", systemImage: "hand.raised").font(.callout.bold())
            Text("From \(request.tool.origin). It may change something.").font(.caption).foregroundStyle(.secondary)
            Text(request.arguments.encodedText).font(.caption.monospaced()).lineLimit(6).textSelection(.enabled)
            HStack {
                Button("Deny", role: .cancel) { toolBox.answer(.denied) }
                Spacer()
                Button("Always Allow") { toolBox.answer(.always) }
                Button("Allow Once") { toolBox.answer(.once) }.keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}
