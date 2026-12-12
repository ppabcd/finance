import SwiftUI

/// The objects the iPhone app makes once at launch and shares with every screen.
@MainActor
struct PhoneObjects {
    let appLock: AppLock
    let ledger: TransactionLedger
    let relay: IOSRelayClient
    /// Turns a `finance-pair:` text into a paired iPhone. Placeholder until pairing lands.
    let pairing: IOSDevicePairing

    static func make() -> PhoneObjects {
        let ledger = TransactionLedger(vault: PhoneLedgerStorage.vault())
        let relay = IOSRelayClient(vault: RelayConfigVault(), inbox: TransactionInbox(ledger: ledger))
        return PhoneObjects(
            appLock: AppLock(authenticator: DeviceOwnerAuthenticator()),
            ledger: ledger,
            relay: relay,
            pairing: PairingNotReady()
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
            .environment(\.devicePairing, objects.pairing)
    }
}

private struct DevicePairingKey: EnvironmentKey {
    static let defaultValue: IOSDevicePairing = PairingNotReady()
}

extension EnvironmentValues {
    var devicePairing: IOSDevicePairing {
        get { self[DevicePairingKey.self] }
        set { self[DevicePairingKey.self] = newValue }
    }
}
