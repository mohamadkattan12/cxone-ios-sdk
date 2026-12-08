import SwiftUI
import Cxone

/// Local settings: launch environment (CXONE_WIDGET_TOKEN, ...) wins over the gitignored Config.local.json.
struct ExampleConfig: Decodable {
    var widgetToken: String?
    var hostOrigin: String?
    var userId: String?
    var identityHash: String?
    var name: String?

    static func load() -> ExampleConfig {
        var config = Bundle.main.url(forResource: "Config.local", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(ExampleConfig.self, from: $0) }
            ?? ExampleConfig()
        let env = ProcessInfo.processInfo.environment
        config.widgetToken = env["CXONE_WIDGET_TOKEN"] ?? config.widgetToken
        config.hostOrigin = env["CXONE_HOST_ORIGIN"] ?? config.hostOrigin
        return config
    }
}

@main
struct CxoneExampleApp: App {
    private let config = ExampleConfig.load()

    init() {
        if let token = config.widgetToken {
            Cxone.configure(widgetToken: token, hostOrigin: config.hostOrigin)
        }
        // Smoke-test hook: queued by the SDK until the chat frame is ready.
        if let text = ProcessInfo.processInfo.environment["CXONE_SEND_MESSAGE"] {
            Cxone.sendMessage(text)
        }
    }

    var body: some Scene {
        WindowGroup { ContentView(config: config) }
    }
}

struct ContentView: View {
    let config: ExampleConfig
    @State private var showChat = ProcessInfo.processInfo.environment["CXONE_OPEN_CHAT"] == "1"
    @State private var unread = Cxone.unreadCount

    var body: some View {
        VStack(spacing: 24) {
            if config.widgetToken == nil {
                Text("Add a widget token to Config.local.json (see Config.example.json).")
                    .multilineTextAlignment(.center)
            }
            Button {
                showChat = true
            } label: {
                Label(unread > 0 ? "Chat with us (\(unread))" : "Chat with us", systemImage: "bubble.left.and.bubble.right")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityValue(unread > 0 ? "\(unread) unread" : "")

            if let userId = config.userId, let hash = config.identityHash {
                Button("Identify as \(config.name ?? userId)") {
                    Cxone.identify(userId: userId, identityHash: hash, name: config.name)
                }
            }
            Button("Log out", role: .destructive) { Cxone.logout() }
        }
        .padding(24)
        .onReceive(NotificationCenter.default.publisher(for: Cxone.unreadCountDidChangeNotification)) {
            unread = $0.userInfo?["count"] as? Int ?? 0
        }
        .fullScreenCover(isPresented: $showChat) {
            ChatView { showChat = false }
        }
    }
}
