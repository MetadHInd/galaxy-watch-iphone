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
        case .pair: String(localized: "Pair your watch")
        case .confirm: String(localized: "Confirm your watch")
        case .health: String(localized: "Allow Apple Health")
        case .notifications: String(localized: "Allow notifications")
        case .camera: String(localized: "Allow camera and photos")
        case .tools: String(localized: "Turn on camera remote and find")
        case .contacts: String(localized: "Share your contacts")
        }
    }

    var detail: String {
        switch self {
        case .pair: String(localized: "Open WearBridge on the watch and tap Pair")
        case .confirm: String(localized: "Compare the code on both screens")
        case .health: String(localized: "To save steps, heart rate and sleep")
        case .notifications: String(localized: "To send the replies you write on the watch")
        case .camera: String(localized: "To take photos from the watch")
        case .tools: String(localized: "To use them from the watch")
        case .contacts: String(localized: "To call anyone from the watch")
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
                    CardTitle(text: "Is this your watch?", image: "applewatch", hue: .blue)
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
                    CardTitle(text: "Finish setting up", image: "checklist", hue: .amber)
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
        case .findWatch: String(localized: "Find my watch")
        case .camera: String(localized: "Camera remote")
        case .contacts: String(localized: "Contacts")
        case .weather: String(localized: "Weather")
        case .calendar: String(localized: "Calendar")
        case .health: String(localized: "Health")
        case .workouts: String(localized: "Workouts")
        case .callReplies: String(localized: "Call replies")
        case .watchApps: String(localized: "Open on watch")
        case .liveCalls: String(localized: "Call status")
        case .alerts: String(localized: "Watch alerts")
        case .watchAccess: String(localized: "Watch access")
        case .watches: String(localized: "My watches")
        case .permissions: String(localized: "Permissions")
        case .history: String(localized: "Connection history")
        case .help: String(localized: "How it works")
        case .about: String(localized: "About")
        }
    }

    var purpose: String {
        switch self {
        case .findWatch: String(localized: "Make it ring")
        case .camera: String(localized: "Shoot from your wrist")
        case .contacts: String(localized: "Call anyone from the watch")
        case .weather: String(localized: "See it on the watch")
        case .calendar: String(localized: "Your next events on the watch")
        case .health: String(localized: "Steps, heart, sleep, goals")
        case .workouts: String(localized: "Each one with its map, in Health")
        case .callReplies: String(localized: "Texts for calls you decline")
        case .watchApps: String(localized: "Launch its apps and links")
        case .liveCalls: String(localized: "Show when a call is answered")
        case .alerts: String(localized: "Low battery or disconnected")
        case .watchAccess: String(localized: "Pairing code and what it can use")
        case .watches: String(localized: "Add, switch or rename")
        case .permissions: String(localized: "What this iPhone allows")
        case .history: String(localized: "Recent connections and drops")
        case .help: String(localized: "What happens behind")
        case .about: String(localized: "Features and devices")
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

    /// What is painted on its tile. The same idea as on the watch.
    var motif: Motif {
        switch self {
        case .findWatch, .watches: .ripples
        case .camera: .shutter
        case .contacts, .about: .branch
        case .weather: .sun
        case .health: .pulse
        case .calendar: .days
        case .workouts, .watchAccess: .trail
        case .callReplies, .help: .bubbles
        case .watchApps, .permissions: .dabs
        case .liveCalls, .alerts: .signal
        case .history: .rings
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
            SectionTitle("What do you want to do?")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(HomeFunction.daily) { function in
                    Button { run(function) } label: { big(function) }.buttonStyle(TileStyle())
                }
            }
            SectionTitle("Set it up your way", hue: .coral).padding(.top, 12)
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
        function == .findWatch && ringing ? String(localized: "Stop ringing") : function.title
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
            Image(systemName: image(function)).font(.title2.weight(.semibold))
                .frame(minHeight: 30, alignment: .top)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Spacer(minLength: 4)
            Text(title(function)).font(.headline)
            Text(purpose(function)).font(.footnote)
        }
        .foregroundStyle(Color.onTint)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .background { SceneView(motif: function.motif, hue: function.hue) }
        .background(function.hue.fill)
        .clipShape(RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func small(_ function: HomeFunction) -> some View {
        HStack(alignment: .top, spacing: 10) {
            IconBadge(image: function.image, hue: function.hue)
            VStack(alignment: .leading, spacing: 2) {
                Text(function.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Text(function.purpose).font(.caption).foregroundStyle(Color.quiet)
            }
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .cardSurface()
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
        case .calendar: AgendaView(tools: manager.tools)
        case .callReplies: QuickReplySettingsView()
        case .watchApps: TriggersView()
        case .liveCalls: PageList { BannerSection(function: .liveCalls); Section { LiveCallToggle() } }.navigationTitle("Call status")
        case .alerts: PageList { BannerSection(function: .alerts); WatchAlertsSection() }.navigationTitle("Watch alerts")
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
            SectionTitle("On your watch, by itself", hue: .sky)
            line("bell.fill", .blue, "Notifications", "They arrive on their own.")
            line("arrowshape.turn.up.left.fill", .indigo, "Reply", "On Messages or WhatsApp tap Reply and speak. Then tap the alert here to send it.")
            line("phone.fill", .green, "Calls", "Answer, decline or call a contact.")
            line("music.note", .rose, "Music", "Pause or change what this iPhone plays.")
            line("bed.double.fill", .violet, "Sleep", "Wear it to bed. Your night is saved in Apple Health.")
        }
        .homeCard()
    }

    private func line(_ image: String, _ hue: Hue, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconBadge(image: image, hue: hue)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
