import SwiftUI
import AppIntents

struct WearBridgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenBridgeTool(.find), phrases: ["Find my watch with \(.applicationName)"],
                    shortTitle: "Open Find Watch", systemImageName: "bell")
        AppShortcut(intent: OpenBridgeTool(.camera), phrases: ["Open \(.applicationName) camera"],
                    shortTitle: "Open Camera Controls", systemImageName: "camera")
    }
}

@main
struct AncsBridgeApp: App {
    @StateObject private var bleViewModel = BLEViewModel()
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    init() {
        // Before any scene: quick reply taps must reach the delegate.
        QuickReplyLauncher.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bleViewModel)
                .tint(Hue.blue.accent)
                .background(AppearanceSetter(appearance: appearance))
                .task { QuickReplyLauncher.shared.requestAuthorization() }
        }
    }
}
