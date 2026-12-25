import SwiftUI

@main
struct QingzhouApp: App {
    @StateObject private var theme = ThemeStore()
    @State private var entered = false

    init() {
        _ = CertAuthority.shared.ensureCA()
        ProxyServer.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if entered { RootView() } else { LaunchGateView(onEnter: { entered = true }) }
            }
            .environmentObject(theme)
            .preferredColorScheme(.dark)
        }
    }
}
