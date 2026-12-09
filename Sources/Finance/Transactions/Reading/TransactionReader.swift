import Foundation

/// One way of reading receipts: a bank template, the owner's own template, or a guess by a model.
protocol TransactionExtractor {
    var id: String { get }
    /// Cheap check on the sender (and subject) before any reading is tried.
    func accepts(_ email: VerifiedEmail) -> Bool
    func extract(from email: VerifiedEmail) -> Transaction?
}

/// Tries extractors in order and keeps the first reading. The order is the owner's templates,
/// then the bundled ones, then any fallback, so a template the owner fixed wins over ours.
struct TransactionReader {
    let extractors: [TransactionExtractor]

    func transaction(from email: VerifiedEmail) -> Transaction? {
        for extractor in extractors where extractor.accepts(email) {
            guard var transaction = extractor.extract(from: email) else { continue }
            if !email.isComplete { transaction.needsReview = true }
            return transaction
        }
        return nil
    }
}
