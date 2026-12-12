import Foundation

struct CloudflareZone: Decodable {
    struct Account: Decodable {
        let id: String
    }

    let id: String
    let name: String
    let account: Account
}

struct EmailRoutingSettings: Decodable {
    let enabled: Bool
}

struct WorkerScriptSummary: Decodable {
    let id: String
    let migrationTag: String?
}

struct WorkersSubdomain: Decodable {
    let subdomain: String
}

struct EmailRoutingMatcher: Codable {
    let type: String
    var field: String?
    var value: String?
}

struct EmailRoutingRuleSummary: Decodable {
    let id: String
    let matchers: [EmailRoutingMatcher]

    func routes(_ address: String) -> Bool {
        matchers.contains { $0.type == "literal" && $0.field == "to" && $0.value?.lowercased() == address }
    }
}

struct EmailRoutingRule: Encodable {
    struct Action: Encodable {
        let type: String
        let value: [String]
    }

    let name: String
    let enabled: Bool
    let matchers: [EmailRoutingMatcher]
    let actions: [Action]

    static func sending(_ address: String, toWorker scriptName: String) -> EmailRoutingRule {
        EmailRoutingRule(
            name: "Finance receipt relay",
            enabled: true,
            matchers: [EmailRoutingMatcher(type: "literal", field: "to", value: address)],
            actions: [Action(type: "worker", value: [scriptName])]
        )
    }
}

/// Upload metadata for the Worker: module entry point, bindings and the Durable Object migration.
struct WorkerMetadata: Encodable {
    struct Binding: Encodable {
        let type: String
        let name: String
        var text: String?
        var className: String?
    }

    struct Migrations: Encodable {
        let newTag: String
        let newSqliteClasses: [String]
    }

    let mainModule = "index.js"
    let compatibilityDate = "2025-04-01"
    let bindings: [Binding]
    let migrations: Migrations?
}

struct WorkerModule {
    let filename: String
    let source: Data
}

enum BundledWorker {
    // One line: worker/test/bundle.test.js reads this list as JSON.
    static let filenames = ["index.js", "mail.js", "senders.js", "seal.js", "mime.js", "html.js", "transactions.js", "auth.js", "devices.js", "requests.js", "sync.js"]

    /// build.sh copies worker/src into the app's Resources/worker folder.
    static func modules() throws -> [WorkerModule] {
        guard let folder = Bundle.main.resourceURL?.appending(path: "worker") else {
            throw RelaySetupError.workerFilesMissing
        }
        return try filenames.map { filename in
            guard let source = FileManager.default.contents(atPath: folder.appending(path: filename).path) else {
                throw RelaySetupError.workerFilesMissing
            }
            return WorkerModule(filename: filename, source: source)
        }
    }
}
