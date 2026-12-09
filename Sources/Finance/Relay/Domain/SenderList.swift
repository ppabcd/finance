import Foundation

enum SenderListError: LocalizedError, Equatable {
    case invalidAddress(String)
    case tooMany
    case lastSender

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let address): "“\(address)” isn't an email address."
        case .tooMany: "Up to \(SenderList.maximumCount) addresses."
        case .lastSender: "Keep at least one address, or nothing can reach the relay."
        }
    }
}

/// The addresses allowed to forward into the relay. Same rules as worker/src/senders.js.
enum SenderList {
    static let maximumCount = 20
    private static let maximumLength = 254
    private static let addressPattern = #/^[^@\s,]+@[^@\s,]+\.[^@\s,]+$/#

    static func validated(_ addresses: [String]) throws -> [String] {
        guard addresses.count <= maximumCount else { throw SenderListError.tooMany }
        var unique: [String] = []
        for address in try addresses.map(validatedAddress) where !unique.contains(address) {
            unique.append(address)
        }
        return unique
    }

    static func validatedAddress(_ text: String) throws -> String {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard address.count <= maximumLength, address.wholeMatch(of: addressPattern) != nil else {
            throw SenderListError.invalidAddress(address)
        }
        return address
    }

    static func adding(_ text: String, to addresses: [String]) throws -> [String] {
        try validated(addresses + [validatedAddress(text)])
    }

    static func removing(_ address: String, from addresses: [String]) throws -> [String] {
        let remaining = addresses.filter { $0 != address }
        guard !remaining.isEmpty else { throw SenderListError.lastSender }
        return remaining
    }
}
