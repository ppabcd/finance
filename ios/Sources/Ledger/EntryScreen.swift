import SwiftUI

/// One recorded receipt with what the owner can change about it: its category, whether it was a
/// transfer to their own account, and deleting it. The full reading opens as a sheet.
struct EntryScreen: View {
    let entryID: String

    @EnvironmentObject private var ledger: TransactionLedger
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var isShowingDetails = false
    @State private var isConfirmingDelete = false

    var body: some View {
        if let entry = ledger.entries.first(where: { $0.id == entryID }) {
            form(for: entry)
        } else {
            ContentUnavailableView("Transaction not found", systemImage: "questionmark.circle")
        }
    }

    private func form(for entry: LedgerEntry) -> some View {
        Form {
            Section {
                TransactionRow(entry: entry)
                Button("Show Details") { isShowingDetails = true }
            }
            if entry.transaction != nil {
                Section("Category") { CategoryPicker(entry: entry, onFailure: { failure = $0 }) }
            }
            OwnTransferSection(entry: entry, onFailure: { failure = $0 })
            Section {
                Button("Delete Transaction", role: .destructive) { isConfirmingDelete = true }
            }
            if let failure { ErrorBanner(message: failure) }
        }
        .navigationTitle(entry.transaction?.counterparty ?? "Transaction")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isShowingDetails) { TransactionDetailView(entry: entry) }
        .confirmationDialog("Delete this transaction?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete(entry) }
        } message: {
            Text("It is removed from this iPhone's ledger.")
        }
    }

    private func delete(_ entry: LedgerEntry) {
        do {
            try ledger.delete(entry)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The owner's categories, or none.
struct CategoryPicker: View {
    let entry: LedgerEntry
    let onFailure: (String?) -> Void

    @EnvironmentObject private var ledger: TransactionLedger

    var body: some View {
        Picker("Category", selection: selection) {
            Text("None").tag(String?.none)
            ForEach(ledger.categories, id: \.self) { name in
                Text(name).tag(String?.some(name))
            }
        }
        NavigationLink("Edit Categories") { CategoriesScreen() }
    }

    private var selection: Binding<String?> {
        Binding(
            get: { entry.category },
            set: { chosen in
                do {
                    try ledger.setCategory(chosen, forEntryID: entry.id)
                    onFailure(nil)
                } catch {
                    onFailure(error.localizedDescription)
                }
            }
        )
    }
}

/// The categories editor shared with the Mac's settings.
struct CategoriesScreen: View {
    var body: some View {
        ScrollView {
            CategoriesSettingsView().padding()
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
    }
}
