import SwiftUI

/// Runs ledger sync when the relay says so: after each foreground catch-up (pending receipts are
/// recorded first, so they go up in the same run) and when another device announces a change.
@MainActor
final class PhoneSyncHook: IOSRelaySyncHook {
    private let sync: LedgerSync

    init(sync: LedgerSync) {
        self.sync = sync
    }

    func relayDidCatchUp(using config: RelayConfig) async {
        sync.start()
    }

    func relayAnnouncedSync(latest: Int, using config: RelayConfig) async {
        sync.requestSync()
    }
}

/// Pairs this iPhone from the text of the Mac's pairing QR: registers it with the relay, stores
/// the relay config and the sync key. PairingSection then activates the relay, whose catch-up
/// starts the first full sync through PhoneSyncHook.
struct PhoneDevicePairing: IOSDevicePairing {
    func pair(with pairingText: String) async throws {
        guard PairingText.looksLikePairing(pairingText) else { throw PairingTextError.notAPairingCode }
        let payload = try PairingPayload(scanned: PairingText.trimmed(pairingText))
        try await DevicePairing().join(with: payload, as: .init(name: "iPhone", platform: "ios"))
    }
}

/// Sync's line in Settings: whether it is on and how the last run went.
struct SyncStatusRow: View {
    @EnvironmentObject private var sync: LedgerSync

    var body: some View {
        LabeledContent("Sync", value: description)
        if sync.isOn {
            Button("Sync Now") { Task { await sync.syncNow() } }
                .disabled(sync.status == .syncing)
        }
    }

    private var description: String {
        guard sync.isOn else { return "Off" }
        switch sync.status {
        case .idle: return "On"
        case .syncing: return "Syncing…"
        case .synced(let date): return "Synced \(date.formatted(date: .omitted, time: .shortened))"
        case .failed(let message): return "Failed: \(message)"
        }
    }
}
