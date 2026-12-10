import SwiftUI

/// The owner's categories: add, rename, remove, reorder. Renaming moves its transactions along;
/// removing leaves them uncategorized.
struct CategoriesSettingsView: View {
    @EnvironmentObject private var ledger: TransactionLedger
    @State private var newName = ""
    @State private var renaming: String?
    @State private var renamedTo = ""
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Categories say what money was for. The assistant only picks from this list; you can also "
                 + "set one from a transaction's menu.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(ledger.categories.enumerated()), id: \.element) { index, name in
                row(name, at: index)
            }
            HStack {
                TextField("New category", text: $newName).onSubmit(add)
                Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Button("Restore the Starting List") { attempt { try $0.resetCategories() } }
                .controlSize(.small)
                .help("Transactions in categories that aren't on it become uncategorized")
            if let message = failure ?? ledger.loadError { ErrorBanner(message: message) }
        }
        .onAppear(perform: ledger.beginShowing)
        .onDisappear(perform: ledger.endShowing)
    }

    @ViewBuilder
    private func row(_ name: String, at index: Int) -> some View {
        HStack(spacing: 6) {
            if renaming == name {
                TextField("Name", text: $renamedTo).onSubmit { rename(name) }
                Button("Save") { rename(name) }
                Button("Cancel") { renaming = nil }
            } else {
                Text(name)
                Spacer()
                Button(action: { move(index, by: -1) }) { Image(systemName: "chevron.up") }.disabled(index == 0)
                Button(action: { move(index, by: 1) }) { Image(systemName: "chevron.down") }
                    .disabled(index == ledger.categories.count - 1)
                Button("Rename") { startRenaming(name) }
                Button(role: .destructive, action: { attempt { $0.removeCategory(name) } }) { Image(systemName: "trash") }
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }

    private func add() {
        let name = newName
        attempt { try $0.addCategory(name) }
        if failure == nil { newName = "" }
    }

    private func startRenaming(_ name: String) {
        renaming = name
        renamedTo = name
    }

    private func rename(_ name: String) {
        let newName = renamedTo
        attempt { try $0.renameCategory(name, to: newName) }
        if failure == nil { renaming = nil }
    }

    private func move(_ index: Int, by offset: Int) {
        let destination = offset > 0 ? index + 2 : index - 1
        attempt { $0.moveCategories(fromOffsets: IndexSet(integer: index), toOffset: destination) }
    }

    private func attempt(_ edit: (inout LedgerContents) throws -> Void) {
        do {
            try ledger.editCategories(edit)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
