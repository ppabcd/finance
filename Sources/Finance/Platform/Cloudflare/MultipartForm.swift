import Foundation

/// multipart/form-data body, the format the Workers script upload endpoint expects.
struct MultipartForm {
    struct Part {
        let name: String
        let filename: String?
        let contentType: String
        let body: Data
    }

    let boundary = "finance-\(UUID().uuidString)"
    var parts: [Part] = []

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    func encoded() -> Data {
        parts.reduce(into: Data()) { $0.append(encodedPart($1)) } + Data("--\(boundary)--\r\n".utf8)
    }

    private func encodedPart(_ part: Part) -> Data {
        let filename = part.filename.map { "; filename=\"\($0)\"" } ?? ""
        let header = "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"\(part.name)\"\(filename)\r\n"
            + "Content-Type: \(part.contentType)\r\n\r\n"
        return Data(header.utf8) + part.body + Data("\r\n".utf8)
    }
}
