import SwiftUI

/// The objects the iPhone app makes once at launch and shares with every screen.
@MainActor
struct PhoneObjects {
    let appLock: AppLock
    let ledger: TransactionLedger
    let relay: IOSRelayClient
    let sync: LedgerSync
    /// Kept for the app's lifetime: the relay holds it weakly.
    let syncHook: PhoneSyncHook
    /// Turns a `finance-pair:` text into a paired iPhone.
    let pairing: IOSDevicePairing

    static func make() -> PhoneObjects {
        let ledger = TransactionLedger(vault: PhoneLedgerStorage.vault())
        let relay = IOSRelayClient(vault: RelayConfigVault(), inbox: TransactionInbox(ledger: ledger))
        let sync = LedgerSync(ledger: ledger)
        let syncHook = PhoneSyncHook(sync: sync)
        ledger.onSaved = { [weak sync] in sync?.ledgerDidSave() }
        relay.syncHook = syncHook
        return PhoneObjects(
            appLock: AppLock(authenticator: DeviceOwnerAuthenticator()),
            ledger: ledger,
            relay: relay,
            sync: sync,
            syncHook: syncHook,
            pairing: PhoneDevicePairing()
        )
    }
}

struct PhoneEnvironment: ViewModifier {
    let objects: PhoneObjects

    func body(content: Content) -> some View {
        content
            .environmentObject(objects.appLock)
            .environmentObject(objects.ledger)
            .environmentObject(objects.relay)
            .environmentObject(objects.sync)
            .environment(\.devicePairing, objects.pairing)
    }
}

private struct DevicePairingKey: EnvironmentKey {
    static let defaultValue: IOSDevicePairing = PhoneDevicePairing()
}

extension EnvironmentValues {
    var devicePairing: IOSDevicePairing {
        get { self[DevicePairingKey.self] }
        set { self[DevicePairingKey.self] = newValue }
    }
}
