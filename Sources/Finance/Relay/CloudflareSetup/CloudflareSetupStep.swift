import Foundation

enum CloudflareSetupStep: Int, CaseIterable, Identifiable {
    case findZone
    case checkEmailRouting
    case deployWorker
    case publishWorker
    case routeAddress

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .findZone: "Find the domain"
        case .checkEmailRouting: "Check Email Routing"
        case .deployWorker: "Deploy the relay Worker"
        case .publishWorker: "Publish it on workers.dev"
        case .routeAddress: "Route the address to the Worker"
        }
    }
}
