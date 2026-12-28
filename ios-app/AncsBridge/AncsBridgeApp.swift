import AVFAudio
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
    @ObservedObject private var voices = VoiceOutbox.shared
    @ObservedObject private var shared = WatchShareStatus.shared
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
                .task {
                    let tools = bleViewModel.peripheralManager.tools
                    WatchShareStatus.shared.send = { [weak tools] in tools?.share($0, $1) ?? false }
                    QuickReplyLauncher.shared.requestAuthorization()
                }
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { _ in
                    bleViewModel.peripheralManager.tools.routeChanged()
                }
                .sheet(item: $voices.open) { VoiceShareSheet(voice: $0).ignoresSafeArea() }
                .overlay(alignment: .top) { WatchShareBanner(step: shared.step) }
        }
    }
}
