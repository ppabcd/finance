import SwiftUI

/// The MCP servers whose tools the assistant may use. Connecting lists each server's tools, marked as
/// reading or changing things; the owner can turn any tool off. Changing tools always ask first,
/// unless the owner chose Always Allow for one.
struct MCPServersView: View {
    @EnvironmentObject private var assistant: Assistant
    @EnvironmentObject private var hub: MCPHub
    @State private var editing: MCPServerConfig?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The model decides which of these tools to call. Tools a server marks read-only run at once; "
                 + "any other tool asks you first. A stdio server runs as a program on this Mac with your rights, "
                 + "so add only servers you trust.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(assistant.settings.mcpServers) { server in
                MCPServerRow(server: server, onEdit: { editing = server })
                Divider()
            }
            Button("Add Server…") { editing = MCPServerConfig() }.controlSize(.small)
            if !assistant.isEnabled {
                Text("Turn the assistant on in the Assistant tab to use MCP servers.").font(.caption).foregroundStyle(.orange)
            }
            if !assistant.settings.preapprovedTools.isEmpty { preapproved }
        }
        .disabled(!assistant.isEnabled)
        .onAppear(perform: assistant.load)
        .sheet(item: $editing) { MCPServerEditor(server: $0) }
    }

    private var preapproved: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Always allowed").font(.headline)
            ForEach(assistant.settings.preapprovedTools.sorted(), id: \.self) { name in
                HStack {
                    Text(name).font(.caption.monospaced())
                    Spacer()
                    Button("Ask Again") { assistant.update { $0.preapprovedTools.remove(name) } }.controlSize(.small)
                }
            }
        }
    }
}

/// One server: its state, and once connected its tools with a switch each.
struct MCPServerRow: View {
    let server: MCPServerConfig
    let onEdit: () -> Void
    @EnvironmentObject private var assistant: Assistant
    @EnvironmentObject private var hub: MCPHub
    @State private var isInspecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(server.name.isEmpty ? "Unnamed server" : server.name, isOn: enabledBinding)
                Text(server.transport == .stdio ? "stdio" : "HTTP").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if isInspecting || hub.signingIn == server.id { ProgressView().controlSize(.small) }
                if server.transport == .http && hub.isSignedIn(server) {
                    Button("Sign Out") { hub.signOut(server) }
                }
                Button("Connect", action: inspect).disabled(isInspecting)
                Button("Edit…", action: onEdit)
                Button(role: .destructive, action: remove) { Image(systemName: "trash") }.buttonStyle(.borderless)
            }
            .controlSize(.small)
            state
        }
    }

    @ViewBuilder
    private var state: some View {
        switch hub.states[server.id] {
        case .failed(let message): Text(message).font(.caption).foregroundStyle(.red)
        case .needsSignIn: signInPrompt
        case .connected(let tools): ForEach(tools) { MCPToolRow(server: server, tool: $0) }
        case nil: Text("Not connected yet.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var signInPrompt: some View {
        if hub.signingIn == server.id {
            HStack {
                Text("Waiting for you to sign in in your browser…").font(.caption).foregroundStyle(.secondary)
                Button("Cancel", action: hub.cancelSignIn).controlSize(.small)
            }
        } else {
            HStack {
                Text("This server needs you to sign in. Your browser opens; Finance keeps the token in the Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Sign In…") { hub.signIn(server) }.controlSize(.small)
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { server.isEnabled }, set: { value in edit { $0.isEnabled = value } })
    }

    private func inspect() {
        isInspecting = true
        Task {
            await hub.inspect(server)
            isInspecting = false
        }
    }

    private func remove() {
        hub.remove(server.id)
        assistant.update { $0.mcpServers.removeAll { $0.id == server.id } }
    }

    private func edit(_ change: @escaping (inout MCPServerConfig) -> Void) {
        assistant.update { settings in
            guard let index = settings.mcpServers.firstIndex(where: { $0.id == server.id }) else { return }
            change(&settings.mcpServers[index])
        }
    }
}

struct MCPToolRow: View {
    let server: MCPServerConfig
    let tool: MCPTool
    @EnvironmentObject private var assistant: Assistant

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Toggle("", isOn: offeredBinding).labelsHidden().toggleStyle(.checkbox)
            Image(systemName: tool.isReadOnly ? "eye" : "pencil")
                .foregroundStyle(tool.isReadOnly ? Color.secondary : Color.orange)
                .help(tool.isReadOnly ? "Only reads: runs without asking" : "May change things: asks you first")
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.name).font(.caption.monospaced())
                if !tool.description.isEmpty {
                    Text(tool.description).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.leading, 20)
    }

    private var offeredBinding: Binding<Bool> {
        Binding(get: { !server.disabledTools.contains(tool.name) }, set: { offered in
            assistant.update { settings in
                guard let index = settings.mcpServers.firstIndex(where: { $0.id == server.id }) else { return }
                if offered {
                    settings.mcpServers[index].disabledTools.remove(tool.name)
                } else {
                    settings.mcpServers[index].disabledTools.insert(tool.name)
                }
            }
        })
    }
}
