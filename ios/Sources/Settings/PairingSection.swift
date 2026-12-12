import SwiftUI

/// Pair this iPhone with the owner's Mac, or unpair it: forget the relay config and the shared keys,
/// and on request erase this iPhone's ledger too.
struct PairingSection: View {
    @EnvironmentObject private var relay: IOSRelayClient
    @EnvironmentObject private var ledger: TransactionLedger
    @Environment(\.devicePairing) private var pairing
    @State private var isConfirmingUnpair = false
    @State private var erasesLedger = false
    @State private var failure: String?

    var body: some View {
        Section {
            if relay.isPaired {
                Toggle("Also Erase This iPhone's Ledger", isOn: $erasesLedger)
                Button("Unpair This iPhone", role: .destructive) { isConfirmingUnpair = true }
            } else {
                NavigationLink("Pair with Your Mac") { PairingScreen(onPairingText: pair) }
            }
            if let failure { ErrorBanner(message: failure) }
        } header: {
            Text("This iPhone")
        } footer: {
            Text(relay.isPaired ? "Unpairing removes the relay connection and the ledger keys from this iPhone."
                 : "On your Mac, open Settings and choose to pair a device; it shows a code to scan.")
        }
        .confirmationDialog("Unpair this iPhone?", isPresented: $isConfirmingUnpair, titleVisibility: .visible) {
            Button(erasesLedger ? "Unpair and Erase" : "Unpair", role: .destructive, action: unpair)
        } message: {
            Text(erasesLedger ? "The relay connection, the keys and this iPhone's ledger are deleted."
                 : "The relay connection and the keys are deleted; the ledger stays on this iPhone.")
        }
    }

    private func pair(_ pairingText: String) async throws {
        try await pairing.pair(with: pairingText)
        await relay.becomeActive()
    }

    private func unpair() {
        do {
            try PhoneUnpairing.forgetKeys()
            if erasesLedger { try PhoneLedgerStorage.erase() }
            relay.forgetConnection()
            ledger.reload()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// What unpairing removes from this iPhone's Keychain: the relay config (which holds the receipt
/// key and this device's token) and the sync key.
enum PhoneUnpairing {
    static let syncKeyItem = KeychainItem(service: "id.rezajuliandri.finance.sync", account: "key")

    static func forgetKeys() throws {
        try RelayConfigVault().delete()
        try syncKeyItem.delete()
        try EncryptedFileSyncStateStore(file: EncryptedFileSyncStateStore.standardFile).deleteState()
    }
}
