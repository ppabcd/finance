import SwiftUI

/// Adds or changes one MCP server. Environment variables and headers often hold tokens: they are
/// saved only in the assistant's encrypted file.
struct MCPServerEditor: View {
    @EnvironmentObject private var assistant: Assistant
    @Environment(\.dismiss) private var dismiss
    @State private var server: MCPServerConfig
    @State private var arguments: String
    @State private var pairs: String

    init(server: MCPServerConfig) {
        _server = State(initialValue: server)
        _arguments = State(initialValue: server.arguments.joined(separator: "\n"))
        let pairs = server.transport == .stdio
            ? KeyValueLines.text(from: server.environment, separator: "=")
            : KeyValueLines.text(from: server.headers, separator: ": ")
        _pairs = State(initialValue: pairs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isNew ? "Add MCP Server" : "Edit MCP Server").font(.headline)
            Form {
                TextField("Name", text: $server.name, prompt: Text("e.g. github"))
                Picker("Connection", selection: $server.transport) {
                    Text("Program on this Mac (stdio)").tag(MCPServerConfig.Transport.stdio)
                    Text("HTTP").tag(MCPServerConfig.Transport.http)
                }
                if server.transport == .stdio {
                    TextField("Command", text: $server.command, prompt: Text("e.g. npx"))
                    LabeledContent("Arguments") { lines($arguments, hint: "One per line") }
                } else {
                    TextField("URL", text: $server.url, prompt: Text("https://…/mcp"))
                    TextField("OAuth client ID", text: clientIDBinding, prompt: Text("Only if the server asks for one"))
                }
                LabeledContent(server.transport == .stdio ? "Environment" : "Headers") {
                    lines($pairs, hint: server.transport == .stdio ? "NAME=value, one per line" : "Name: value, one per line")
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button(isNew ? "Add" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(server.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 480)
    }

    private var clientIDBinding: Binding<String> {
        Binding(get: { server.oauthClientID ?? "" }, set: { server.oauthClientID = $0.isEmpty ? nil : $0 })
    }

    private var isNew: Bool {
        !assistant.settings.mcpServers.contains { $0.id == server.id }
    }

    private func lines(_ text: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            TextEditor(text: text).font(.caption.monospaced()).frame(height: 54).border(.quaternary)
            Text(hint).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func save() {
        var saved = server
        saved.arguments = arguments.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        if saved.transport == .stdio {
            saved.environment = KeyValueLines.pairs(from: pairs, separator: "=")
        } else {
            saved.headers = KeyValueLines.pairs(from: pairs, separator: ":")
        }
        assistant.hub.disconnect(saved.id)
        assistant.update { settings in
            if let index = settings.mcpServers.firstIndex(where: { $0.id == saved.id }) {
                settings.mcpServers[index] = saved
            } else {
                settings.mcpServers.append(saved)
            }
        }
        dismiss()
    }
}

enum KeyValueLines {
    static func pairs(from text: String, separator: Character) -> [String: String] {
        var pairs: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let split = line.firstIndex(of: separator) else { continue }
            let name = line[..<split].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { pairs[name] = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces) }
        }
        return pairs
    }

    static func text(from pairs: [String: String], separator: String) -> String {
        pairs.sorted { $0.key < $1.key }.map { $0.key + separator + $0.value }.joined(separator: "\n")
    }
}
