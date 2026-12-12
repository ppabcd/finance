import SwiftUI

/// Everything around the ledger, as a sheet over the main window. The Cloudflare setup takes the
/// whole sheet while it runs.
struct SettingsView: View {
    private static let size = CGSize(width: 640, height: 580)

    @EnvironmentObject private var cloudflareSetup: CloudflareSetupSession
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var navigation: AppNavigation

    var body: some View {
        VStack(spacing: 0) {
            if cloudflareSetup.isActive {
                CloudflareSetupView()
            } else {
                tabs
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { navigation.isShowingSettings = false }.keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var tabs: some View {
        TabView {
            scrolling { RelaySettingsView() }.tabItem { Text("Relay") }
            scrolling { GmailSettingsView() }.tabItem { Text("Gmail") }
                .disabled(feed.state == .notConfigured)
            scrolling { TransactionBanksView() }.tabItem { Text("Banks") }
                .disabled(feed.state == .notConfigured)
            scrolling { DevicesSettingsView() }.tabItem { Text("Devices") }
                .disabled(feed.state == .notConfigured)
            scrolling { CategoriesSettingsView() }.tabItem { Text("Categories") }
            scrolling { AssistantSettingsView() }.tabItem { Text("Assistant") }
            scrolling { MCPServersView() }.tabItem { Text("MCP") }
            scrolling { GeneralSettingsView() }.tabItem { Text("General") }
        }
        .padding(12)
    }

    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            content().frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
    }
}
