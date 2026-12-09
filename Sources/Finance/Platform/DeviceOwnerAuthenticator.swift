import LocalAuthentication

/// Touch ID, Apple Watch, or the Mac login password — whatever the owner has set up.
struct DeviceOwnerAuthenticator {
    private static let cancellationCodes: Set<LAError.Code> = [.userCancel, .appCancel, .systemCancel]

    func authenticate(reason: String) async throws {
        let context = LAContext()
        _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }

    /// Nil when the owner simply dismissed the prompt: that is not worth an error message.
    func userFacingMessage(for error: Error) -> String? {
        guard let code = (error as? LAError)?.code else { return error.localizedDescription }
        return Self.cancellationCodes.contains(code) ? nil : error.localizedDescription
    }
}
