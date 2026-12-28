import SwiftUI
import CoreBluetooth

enum BridgeState: String {
    case offline = "Watch offline"
    case waiting = "Waiting for watch handshake"
    case connected = "Bridge connected"
    case stale = "Watch signal overdue"
    case off = "Bluetooth off"
    case denied = "Allow Bluetooth in Settings"
    case unavailable = "Bluetooth unavailable"

    static func current(bluetooth: CBManagerState, subscribed: Bool, signal: Date?, now: Date) -> Self {
        switch bluetooth {
        case .poweredOff: return .off
        case .unauthorized: return .denied
        case .poweredOn:
            guard subscribed else { return .offline }
            guard let signal else { return .waiting }
            return now.timeIntervalSince(signal) > 360 ? .stale : .connected
        default: return .unavailable
        }
    }

    /// The state in plain words, for the top of the home screen.
    var headline: String {
        switch self {
        case .connected: String(localized: "Your watch is connected")
        case .stale: String(localized: "Your watch went quiet")
        case .waiting: String(localized: "Almost there…")
        case .offline: String(localized: "Your watch is not connected")
        case .off: String(localized: "Bluetooth is off")
        case .denied: String(localized: "Bluetooth is not allowed")
        case .unavailable: String(localized: "Bluetooth is not ready")
        }
    }

    /// What to do about it. Nil when everything works.
    var advice: String? {
        switch self {
        case .connected: nil
        case .stale: String(localized: "The numbers here may be old. Keep both devices close, or open WearBridge on the watch.")
        case .waiting: String(localized: "Waiting for the watch to answer. Keep it close.")
        case .offline: String(localized: "Keep it close. On the watch, open WearBridge and tap Connect.")
        case .off: String(localized: "Turn on Bluetooth in iPhone Settings.")
        case .denied: String(localized: "Allow Bluetooth for WearBridge in Settings.")
        case .unavailable: String(localized: "Wait a moment, or restart the iPhone if this stays.")
        }
    }

    var symbol: String {
        switch self {
        case .connected: return "checkmark.circle.fill"
        case .stale, .waiting: return "exclamationmark.circle"
        case .off, .denied, .unavailable: return "bolt.slash"
        case .offline: return "applewatch.slash"
        }
    }
}

/// Home: the connection, what is missing, where to go and everything the app can do.
struct StatusView: View {
    @EnvironmentObject var viewModel: BLEViewModel
    let selected: Bool
    /// Tools and camera live in their own tab, and so does Health.
    let openTools: (BridgeDestination) -> Void
    let openHealth: () -> Void
    @State private var showAddWatch = false
    @State private var screen: AppScreen?
    @State private var route: RouteRequest?
    @State private var sky = DaySky(.now)
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            let manager = viewModel.peripheralManager
            ScrollView {
                TimelineView(.everyMinute) { clock in
                    let state = BridgeState.current(bluetooth: manager.bluetoothState, subscribed: manager.isWatchSubscribed,
                                                    signal: manager.lastBridgeSignal, now: clock.date)
                    VStack(spacing: 24) {
                        WatchHeroView(manager: manager, health: manager.healthSyncManager, directory: manager.directory,
                                      tools: manager.tools, state: state, now: clock.date, selected: selected,
                                      pair: {
                                          if manager.directory.selected != nil { manager.history.record(.repair) }
                                          showAddWatch = true
                                      }, open: run)
                        SetupCard(manager: manager, health: manager.healthSyncManager, tools: manager.tools) { showAddWatch = true }
                        WhereToCard { route = $0 }
                        FunctionTiles(tools: manager.tools, run: run)
                        WatchAbilitiesCard()
                    }
                    .padding()
                    // Starts above, under the title bar, and leaves with the scroll
                    .background(alignment: .top) { SkyWash(sky: sky).frame(height: 860).offset(y: -230) }
                }
            }
            .background(Color.page)
            .onChange(of: phase, initial: true) { sky = DaySky(.now) }
            .navigationTitle("WearBridge")
            .toolbar { AppearanceMenu() }
            .navigationDestination(item: $screen) { AppScreenView(screen: $0, manager: manager) }
            .fullScreenCover(isPresented: $showAddWatch) {
                AddWatchView(viewModel: viewModel)
            }
            .sheet(item: $route) { RouteView(tools: manager.tools, initialText: $0.text) }
        }
    }

    private func run(_ function: HomeFunction) {
        let tools = viewModel.peripheralManager.tools
        switch function.place {
        case .health: openHealth()
        case .screen(let target): screen = target
        case .tools(.find) where tools.findingWatch || tools.ringing: tools.stopRinging()
        case .tools(.find) where tools.canFindWatch: tools.findWatch()
        case .tools(.camera):
            openTools(.camera)
            // Only the preview: photos are still taken from the watch
            if tools.sessionTrusted, tools.grants.camera { tools.camera.open() }
        case .tools(let target): openTools(target)
        }
    }
}
