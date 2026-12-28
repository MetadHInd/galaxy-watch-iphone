import SwiftUI

/// What the watch saved in Apple Health: the last time, how many, of which kind, and what went wrong.
struct HealthSyncCard: View {
    @ObservedObject var health: HealthSyncManager
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "From your watch to Apple Health", image: "arrow.triangle.2.circlepath", hue: .teal)
            VStack(alignment: .leading, spacing: 4) {
                // Counts the minutes while the screen is open
                TimelineView(.everyMinute) { _ in
                    Text(health.lastSync.map { String(localized: "Saved \(Self.relativeFormatter.localizedString(for: $0, relativeTo: Date()))") } ?? String(localized: "0 saves yet"))
                        .font(.system(.title2, design: .rounded).bold())
                }
                Text(health.lastSync == nil
                     ? String(localized: "Keep the watch near the iPhone, or sync now from the watch.")
                     : health.recordsWritten == 1 ? String(localized: "1 record since the app opened.") : String(localized: "\(health.recordsWritten) records since the app opened."))
                    .font(.subheadline).foregroundStyle(Color.quiet)
            }
            if health.pendingWorkout {
                Label("Receiving a workout. Keep the watch near.", systemImage: "figure.run")
                    .font(.subheadline).foregroundStyle(Hue.blue.accent)
            }
            if let error = health.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(Hue.rose.accent)
            }
            if !health.perTypeCounts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Saved by type").font(.subheadline.bold())
                    ForEach(health.perTypeCounts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }, id: \.key) { entry in
                        LabeledContent(Self.typeLabel(entry.key)) { Text("\(entry.value)").monospacedDigit() }
                            .font(.subheadline)
                    }
                }
            }
            Divider()
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync now").font(.subheadline.bold())
                    Text("On the watch, open Device Status. It shows the records still waiting and the Sync Now button. They wait up to 14 days.")
                        .font(.subheadline).foregroundStyle(Color.quiet)
                }
            } icon: { Image(systemName: "applewatch").foregroundStyle(Hue.teal.accent) }
        }
        .homeCard()
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { health.refreshAuthorization() }
        }
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static func typeLabel(_ key: String) -> String {
        switch key {
        case "heartRate": return String(localized: "Heart rate")
        case "floors": return String(localized: "Flights climbed")
        case "distanceCm": return String(localized: "Distance")
        case "steps": return String(localized: "Steps")
        case "sleep": return String(localized: "Sleep stages")
        case "sleepSummary": return String(localized: "Sleep summary")
        case "workout": return String(localized: "Workouts")
        case "workoutHeader", "workoutHrStream", "workoutGps": return String(localized: "Workout data")
        case "battery": return String(localized: "Battery")
        default: return key
        }
    }
}

/// Shown only while something cannot be saved in Apple Health.
struct HealthAccessCard: View {
    @ObservedObject var health: HealthSyncManager
    /// iOS asks once. After that only the Health app can change it.
    @State private var asked = false
    @State private var asking = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !health.deniedMetrics.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(text: health.isHealthKitAuthorized ? "Some data cannot be saved" : "Let your watch fill this screen",
                          image: "heart.text.clipboard", hue: .rose)
                Text(health.isHealthKitAuthorized
                     ? String(localized: "Not allowed yet: \(health.deniedMetrics.map { String(localized: String.LocalizationValue($0.label)) }.joined(separator: ", ")).")
                     : String(localized: "WearBridge needs your permission to save what the watch measures in Apple Health."))
                    .font(.subheadline)
                Button {
                    asking = true
                    health.requestAccess { asking = false; asked = true }
                } label: {
                    Text(asking ? String(localized: "Asking…") : String(localized: "Allow in Apple Health")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large).disabled(asking)
                if asked {
                    Text("iOS will not ask twice. In the Health app, tap your picture, Apps, WearBridge, and turn everything on.")
                        .font(.footnote).foregroundStyle(Color.quiet)
                    Button("Open the Health app") {
                        if let url = URL(string: "x-apple-health://") { openURL(url) }
                    }
                    .frame(minHeight: 44)
                }
            }
            .homeCard()
        }
    }
}
