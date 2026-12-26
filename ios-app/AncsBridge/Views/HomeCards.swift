import AVFoundation
import Combine
import Photos
import SwiftUI
import UserNotifications

/// What is still missing for everything to work, in the order it has to be done. Pure.
enum SetupStep: String, CaseIterable, Identifiable {
    case pair, confirm, health, notifications, camera, tools, contacts
    var id: String { rawValue }

    struct State: Equatable {
        var watchSelected = false
        var watchTrusted = false
        var healthAllowed = false
        var notificationsAllowed = false
        var cameraAllowed = false
        var toolsAllowed = false
        var contactsShared = false
    }

    static func missing(_ state: State) -> [SetupStep] {
        allCases.filter { step in
            switch step {
            case .pair: !state.watchSelected
            case .confirm: state.watchSelected && !state.watchTrusted
            case .health: !state.healthAllowed
            case .notifications: !state.notificationsAllowed
            case .camera: !state.cameraAllowed
            case .tools: state.watchTrusted && !state.toolsAllowed
            case .contacts: state.watchTrusted && !state.contactsShared
            }
        }
    }

    /// Steps the app can ask for by itself, without choosing a watch or comparing a code.
    var canBeAsked: Bool { self != .pair && self != .confirm }

    var title: String {
        switch self {
        case .pair: "Pair your watch"
        case .confirm: "Confirm your watch"
        case .health: "Allow Apple Health"
        case .notifications: "Allow notifications"
        case .camera: "Allow camera and photos"
        case .tools: "Turn on camera remote and find"
        case .contacts: "Share your contacts"
        }
    }

    var detail: String {
        switch self {
        case .pair: "Open WearBridge on the watch and tap Pair"
        case .confirm: "Compare the code on both screens"
        case .health: "To save steps, heart rate and sleep"
        case .notifications: "To send the replies you write on the watch"
        case .camera: "To take photos from the watch"
        case .tools: "To use them from the watch"
        case .contacts: "To call anyone from the watch"
        }
    }
}

/// Reads and asks for this iPhone's permissions.
@MainActor
final class SetupAssistant: ObservableObject {
    @Published private(set) var notifications: UNAuthorizationStatus = .notDetermined
    @Published private(set) var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var photos = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    @Published private(set) var asking = false
    /// Something was denied before: iOS will not ask again, only Settings can change it.
    @Published private(set) var needsSettings = false

    func state(manager: PeripheralManager) -> SetupStep.State {
        let tools = manager.tools
        return SetupStep.State(
            watchSelected: manager.directory.selected != nil,
            watchTrusted: tools.trustedPeer != nil,
            healthAllowed: manager.healthSyncManager.deniedMetrics.isEmpty,
            notificationsAllowed: notifications == .authorized,
            cameraAllowed: camera == .authorized && (photos == .authorized || photos == .limited),
            toolsAllowed: tools.grants.camera && tools.grants.ring,
            contactsShared: tools.shareAll && tools.grants.contacts)
    }

    func refresh() async {
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        camera = AVCaptureDevice.authorizationStatus(for: .video)
        photos = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    }

    /// iOS shows one question at a time, so each one waits for the previous answer.
    func allowEverything(manager: PeripheralManager) async {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        await withCheckedContinuation { done in manager.healthSyncManager.requestAccess { done.resume() } }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        _ = await AVCaptureDevice.requestAccess(for: .video)
        _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        let tools = manager.tools
        if tools.trustedPeer != nil {
            tools.setGrant(.camera, true)
            tools.setGrant(.ring, true)
            tools.setShareAll(true)
        }
        await refresh()
        let left = SetupStep.missing(state(manager: manager))
        needsSettings = left.contains(.health) || left.contains(.notifications) || left.contains(.camera)
    }
}

struct SetupCard: View {
    @ObservedObject var manager: PeripheralManager
    @ObservedObject var health: HealthSyncManager
    @ObservedObject var tools: CompanionTools
    let pair: () -> Void
    @StateObject private var assistant = SetupAssistant()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let missing = SetupStep.missing(assistant.state(manager: manager))
        Group {
            if let code = tools.pendingCode {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Is this your watch?", systemImage: "applewatch").font(.headline)
                    Text("On the watch, open More, Tools. Check that it shows the same code:")
                    Text(code).font(.system(.title, design: .monospaced).bold())
                    HStack {
                        Button("It matches") { tools.confirmPendingPeer() }.buttonStyle(.borderedProminent).tint(Color.action)
                        Button("No", role: .destructive) { tools.rejectPendingPeer() }.buttonStyle(.bordered)
                    }
                }
                .homeCard()
            } else if !missing.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Finish setting up").font(.headline)
                    ForEach(missing) { step in
                        Label {
                            VStack(alignment: .leading) {
                                Text(step.title)
                                Text(step.detail).font(.footnote).foregroundStyle(Color.quiet)
                            }
                        } icon: { Image(systemName: "circle").foregroundStyle(Hue.amber.accent) }
                    }
                    if missing.contains(.pair) {
                        Button(action: pair) { Text("Pair watch").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large)
                    } else if missing.contains(where: \.canBeAsked) {
                        Button { Task { await assistant.allowEverything(manager: manager) } } label: {
                            Text(assistant.asking ? "Asking…" : "Allow everything").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large).disabled(assistant.asking)
                    }
                    if assistant.needsSettings {
                        Text("iOS will not ask twice. Turn on what is missing in Settings. For Health, open the Health app, your picture, Apps, WearBridge.")
                            .font(.footnote).foregroundStyle(Color.quiet)
                        Link("Open app settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                    }
                }
                .homeCard()
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            health.refreshAuthorization()
            await assistant.refresh()
        }
    }
}

/// Screens that open on top of the home. Settings lists the same ones.
enum AppScreen: String, CaseIterable, Identifiable {
    case weather, calendar, callReplies, watchApps, liveCalls, alerts, watches, permissions, history, help, about
    var id: String { rawValue }
}

/// Everything the app can do, one tile each. A test fails if a screen or a tool is left out.
enum HomeFunction: String, CaseIterable, Identifiable {
    case findWatch, camera, contacts, weather, health, calendar, workouts, callReplies, watchApps, liveCalls
    case alerts, watchAccess, watches, permissions, history, help, about
    var id: String { rawValue }

    enum Place: Equatable {
        case tools(BridgeDestination), health, screen(AppScreen)
    }

    static let daily: [HomeFunction] = [.findWatch, .camera, .contacts, .weather, .health, .calendar, .workouts, .callReplies, .watchApps, .liveCalls]
    static let setup: [HomeFunction] = [.alerts, .watchAccess, .watches, .permissions, .history, .help, .about]

    var place: Place {
        switch self {
        case .findWatch: .tools(.find)
        case .camera: .tools(.camera)
        case .contacts: .tools(.contacts)
        case .watchAccess: .tools(.tools)
        case .health, .workouts: .health
        case .weather: .screen(.weather)
        case .calendar: .screen(.calendar)
        case .callReplies: .screen(.callReplies)
        case .watchApps: .screen(.watchApps)
        case .liveCalls: .screen(.liveCalls)
        case .alerts: .screen(.alerts)
        case .watches: .screen(.watches)
        case .permissions: .screen(.permissions)
        case .history: .screen(.history)
        case .help: .screen(.help)
        case .about: .screen(.about)
        }
    }

    var title: String {
        switch self {
        case .findWatch: "Find my watch"
        case .camera: "Camera remote"
        case .contacts: "Contacts"
        case .weather: "Weather"
        case .calendar: "Calendar"
        case .health: "Health"
        case .workouts: "Workouts"
        case .callReplies: "Call replies"
        case .watchApps: "Open on watch"
        case .liveCalls: "Call status"
        case .alerts: "Watch alerts"
        case .watchAccess: "Watch access"
        case .watches: "My watches"
        case .permissions: "Permissions"
        case .history: "Connection history"
        case .help: "How it works"
        case .about: "About"
        }
    }

    var purpose: String {
        switch self {
        case .findWatch: "Make it ring"
        case .camera: "Shoot from your wrist"
        case .contacts: "Call anyone from the watch"
        case .weather: "See it on the watch"
        case .calendar: "Your next events on the watch"
        case .health: "Steps, heart, sleep, goals"
        case .workouts: "Each one with its map, in Health"
        case .callReplies: "Texts for calls you decline"
        case .watchApps: "Launch its apps and links"
        case .liveCalls: "Show when a call is answered"
        case .alerts: "Low battery or disconnected"
        case .watchAccess: "Pairing code and what it can use"
        case .watches: "Add, switch or rename"
        case .permissions: "What this iPhone allows"
        case .history: "Recent connections and drops"
        case .help: "What happens behind"
        case .about: "Features and devices"
        }
    }

    var image: String {
        switch self {
        case .findWatch: "applewatch.radiowaves.left.and.right"
        case .camera: "camera.fill"
        case .contacts: "person.crop.circle.fill"
        case .weather: "cloud.sun.fill"
        case .calendar: "calendar"
        case .health: "heart.fill"
        case .workouts: "figure.run"
        case .callReplies: "text.bubble.fill"
        case .watchApps: "square.grid.2x2.fill"
        case .liveCalls: "phone.connection.fill"
        case .alerts: "bell.badge.fill"
        case .watchAccess: "lock.open.fill"
        case .watches: "applewatch"
        case .permissions: "hand.raised.fill"
        case .history: "clock.arrow.circlepath"
        case .help: "questionmark.circle.fill"
        case .about: "info.circle.fill"
        }
    }

    /// Neighbours never share a color.
    var hue: Hue {
        switch self {
        case .findWatch: .amber
        case .camera: .violet
        case .contacts: .green
        case .weather: .sky
        case .health: .rose
        case .calendar: .indigo
        case .workouts: .olive
        case .callReplies: .teal
        case .watchApps: .violet
        case .liveCalls: .green
        case .alerts: .coral
        case .watchAccess: .violet
        case .watches: .blue
        case .permissions: .olive
        case .history: .slate
        case .help: .sky
        case .about: .sand
        }
    }

    /// Without decimals, in the unit of the region.
    static func degrees(_ celsius: Double, locale: Locale = .current) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale))
    }
}

/// Large tiles for what is used every day, lighter ones for what is set once.
struct FunctionTiles: View {
    @ObservedObject var tools: CompanionTools
    let run: (HomeFunction) -> Void
    @Environment(\.dynamicTypeSize) private var type

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: type.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What do you want to do?").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(HomeFunction.daily) { function in
                    Button { run(function) } label: { big(function) }.buttonStyle(TileStyle())
                }
            }
            Text("Set it up your way").font(.title3.bold()).padding(.top, 8).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(HomeFunction.setup) { function in
                    Button { run(function) } label: { small(function) }.buttonStyle(TileStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var ringing: Bool { tools.findingWatch || tools.ringing }

    private func title(_ function: HomeFunction) -> String {
        function == .findWatch && ringing ? "Stop ringing" : function.title
    }

    private func purpose(_ function: HomeFunction) -> String {
        switch function {
        case .contacts: tools.bookStatus ?? function.purpose
        case .weather: tools.weather.map { HomeFunction.degrees($0.temperature) + " now" } ?? function.purpose
        default: function.purpose
        }
    }

    private func image(_ function: HomeFunction) -> String {
        switch function {
        case .findWatch where ringing: "stop.fill"
        case .weather: tools.weather?.symbol ?? function.image
        default: function.image
        }
    }

    private func big(_ function: HomeFunction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: image(function)).font(.title2)
                .accessibilityHidden(true)
            Spacer(minLength: 4)
            Text(title(function)).font(.headline)
            Text(purpose(function)).font(.footnote)
        }
        .foregroundStyle(Color.onTint)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(function.hue.fill, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    private func small(_ function: HomeFunction) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: function.image).font(.subheadline).foregroundStyle(Color.onTint)
                .frame(width: 34, height: 34)
                .background(function.hue.fill, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(function.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(function.purpose).font(.caption).foregroundStyle(Color.quiet)
            }
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

private struct TileStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
            .animation(still ? nil : .snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// The screen behind a tile.
struct AppScreenView: View {
    let screen: AppScreen
    let manager: PeripheralManager

    var body: some View {
        switch screen {
        case .weather: WeatherView(tools: manager.tools).page()
        case .calendar: AgendaView(tools: manager.tools).page()
        case .callReplies: QuickReplySettingsView()
        case .watchApps: TriggersView()
        case .liveCalls: PageList { Section { LiveCallToggle() } }.navigationTitle("Call status")
        case .alerts: PageList { WatchAlertsSection() }.navigationTitle("Watch alerts")
        case .watches: WatchManagementView(manager: manager)
        case .permissions: PermissionOverview(manager: manager, health: manager.healthSyncManager)
        case .history: ConnectionHistoryView(history: manager.history)
        case .help: HowItWorksView()
        case .about: AboutWearBridgeView()
        }
    }
}

/// What happens on the watch by itself, so nothing here needs a button.
struct WatchAbilitiesCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("On your watch, by itself").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            line("bell.fill", .blue, "Notifications", "They arrive on their own.")
            line("arrowshape.turn.up.left.fill", .indigo, "Reply", "On Messages or WhatsApp tap Reply and speak. Then tap the alert here to send it.")
            line("phone.fill", .green, "Calls", "Answer, decline or call a contact.")
            line("music.note", .rose, "Music", "Pause or change what this iPhone plays.")
            line("bed.double.fill", .violet, "Sleep", "Wear it to bed. Your night is saved in Apple Health.")
        }
        .homeCard()
    }

    private func line(_ image: String, _ hue: Hue, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: image).foregroundStyle(hue.accent).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func homeCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
    }
}
