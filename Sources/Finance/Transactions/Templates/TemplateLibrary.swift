import Foundation

/// Finds the templates under templates/<country>/<bank>/*.json. build.sh copies them, without
/// their fixtures, into the app's Resources/templates folder.
enum TemplateLibrary {
    static var bundledFolder: URL? {
        let bundled = Bundle.main.resourceURL?.appending(path: "templates")
        #if DEBUG
        // `swift run` has no app bundle: read the templates straight from the source tree.
        if let bundled, !FileManager.default.fileExists(atPath: bundled.path) { return sourceTreeFolder }
        #endif
        return bundled
    }

    #if DEBUG
    private static let sourceTreeFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "templates")
    #endif

    /// Every readable template in `folder`. One that doesn't decode is skipped and logged, so a
    /// broken template can't stop the others from reading receipts.
    static func templates(in folder: URL) -> [TransactionTemplate] {
        templateFiles(in: folder).compactMap { file in
            do {
                let template = try JSONDecoder().decode(TransactionTemplate.self, from: Data(contentsOf: file))
                guard template.schema == TransactionTemplate.supportedSchema else { return nil }
                return template
            } catch {
                NSLog("Skipped transaction template \(file.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
        }
    }

    static func templateFiles(in folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        return files
            .filter { $0.pathExtension == "json" && !$0.pathComponents.contains("fixtures") }
            .sorted { $0.path < $1.path }
    }
}

extension TransactionReader {
    /// The owner's templates first, then the bundled ones.
    static func standard(ownTemplates: [TransactionTemplate] = []) -> TransactionReader {
        let bundled = TemplateLibrary.bundledFolder.map(TemplateLibrary.templates(in:)) ?? []
        return TransactionReader(extractors: (ownTemplates + bundled).map(TemplateExtractor.init(template:)))
    }
}
