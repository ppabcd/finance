import SwiftUI

/// Sync with the owner's other devices: turning it on, adding a phone with a pairing QR code, and
/// the devices that may use the relay, each of which (but this Mac) can be removed.
struct DevicesSettingsView: View {
    @EnvironmentObject private var sync: LedgerSync
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var appLock: AppLock
    @State private var devices: [SyncDevice] = []
    @State private var pairing: PairingPayload?
    @State private var revoking: SyncDevice?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if sync.isOn {
                syncStatus
                Divider()
                deviceList
            } else {
                introduction
            }
            if let failure { ErrorBanner(message: failure) }
        }
        .task(id: sync.isOn) { await loadDevices() }
        .sheet(item: $pairing) { payload in
            PairingSheet(payload: payload) { pairing = nil }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sync with your phone").font(.headline)
            Text("Keeps the ledger the same on this Mac and your phone, through your own relay. "
                 + "Everything is encrypted with a key only your devices have; the Worker sees ciphertext only.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Turn On Sync") { Task { await sync.turnOn() } }
            if case .failed(let message) = sync.status { ErrorBanner(message: message) }
        }
    }

    private var syncStatus: some View {
        HStack {
            Text("Sync").font(.headline)
            Spacer()
            Text(statusText).font(.caption).foregroundStyle(.secondary)
            Button("Sync Now", action: sync.requestSync).controlSize(.small)
        }
    }

    private var statusText: String {
        switch sync.status {
        case .idle: "Waiting"
        case .syncing: "Syncing…"
        case .synced(let date): "Synced \(date.formatted(date: .omitted, time: .shortened))"
        case .failed(let message): message
        }
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Devices").font(.headline)
                Spacer()
                Button("Add a Phone…", action: addPhone).controlSize(.small)
            }
            ForEach(devices) { device in
                DeviceRow(device: device, isConfirming: revoking == device) { revoking = $0 } revoke: { revoke(device) }
            }
        }
    }

    private func loadDevices() async {
        guard sync.isOn, let config = try? feed.currentConfig() else { return devices = [] }
        do {
            devices = try await SyncAPI(config: config).devices()
        } catch {
            failure = "Couldn't list devices: \(error.localizedDescription)"
        }
    }

    /// The code carries the receipt and sync keys, so the owner confirms first.
    private func addPhone() {
        Task {
            guard await appLock.confirmOwner(reason: "show a pairing code with the keys to your ledger") else { return }
            do {
                guard let config = try feed.currentConfig() else { throw RelayError.notConfigured }
                let code = try await SyncAPI(config: config).createPairing()
                pairing = PairingPayload(config: config, code: code.code, syncKey: try sync.syncKey())
                failure = nil
            } catch {
                failure = "Couldn't create a pairing code: \(error.localizedDescription)"
            }
        }
    }

    private func revoke(_ device: SyncDevice) {
        Task {
            do {
                guard let config = try feed.currentConfig() else { throw RelayError.notConfigured }
                try await SyncAPI(config: config).revokeDevice(id: device.id)
                revoking = nil
                await loadDevices()
            } catch {
                failure = "Couldn't remove \(device.name): \(error.localizedDescription)"
            }
        }
    }
}

/// One device with when it was last seen; others than this Mac and the primary can be removed.
private struct DeviceRow: View {
    let device: SyncDevice
    let isConfirming: Bool
    let confirm: (SyncDevice?) -> Void
    let revoke: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.current ? "\(device.name) (this device)" : device.name)
                Text(details).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !device.isPrimary && !device.current { removal }
        }
    }

    private var details: String {
        let seen = device.lastSeen.map { "last seen \($0.formatted(.relative(presentation: .named)))" } ?? "not seen yet"
        return "\(device.platform), \(seen)"
    }

    @ViewBuilder private var removal: some View {
        if isConfirming {
            Button("Cancel") { confirm(nil) }.controlSize(.small)
            Button("Remove", role: .destructive, action: revoke).controlSize(.small)
        } else {
            Button("Remove…") { confirm(device) }.controlSize(.small)
        }
    }
}
