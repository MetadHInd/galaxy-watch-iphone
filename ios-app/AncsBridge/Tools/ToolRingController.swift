import ActivityKit
import AlarmKit
import AudioToolbox
import Combine
import SwiftUI
import UIKit
import UserNotifications

/// How the iPhone can make itself heard, from the surest to the least. Pure.
enum RingWay: Equatable {
    /// A system alarm: it does not stop by itself, and Silent mode and Focus do not hush it.
    case alarm
    /// A sound each second, only with the app in front. Silent mode hushes it, and then it vibrates.
    case pulse
    /// One notification. Silent mode hushes it.
    case notice

    static func best(alarms: Bool, active: Bool, notices: Bool) -> RingWay? {
        if alarms { return .alarm }
        if active { return .pulse }
        return notices ? .notice : nil
    }

    /// What to try once an allowed alarm fails.
    static func next(after way: RingWay, active: Bool, notices: Bool) -> RingWay? {
        way == .alarm ? best(alarms: false, active: active, notices: notices) : nil
    }
}

private struct FindAlarm: AlarmMetadata {}

/// Rings the iPhone when the watch looks for it, until someone stops it. Main queue only.
final class ToolRingController: ObservableObject {
    /// Long enough to follow the sound around a house. The watch has the same limit.
    static let maxDuration: TimeInterval = 180
    private static let soundID: SystemSoundID = 1005
    private static let notificationID = "com.wearbridge.tools.ring"
    /// Always the same one, so that one left behind can be taken off.
    private static let alarmID = UUID(uuidString: "6E0B0D52-7E1B-4C7A-9B55-0D6C2B6E57A1")!

    @Published private(set) var isRinging = false
    /// Stopped on this iPhone, so the watch has to be told.
    var stoppedHere: (() -> Void)?

    private var pulse: Timer?
    private var limit: Timer?
    private var watching: Task<Void, Never>?
    private var way: RingWay?
    private var generation = 0

    init() {
        // An alarm that outlived the app has nobody left to stop it from the watch
        if !Self.testing { try? AlarmManager.shared.cancel(id: Self.alarmID) }
    }

    /// Asks once, with the app in front: the watch cannot ask for it later.
    static func askForAlarms() {
        guard !testing, AlarmManager.shared.authorizationState == .notDetermined else { return }
        Task { _ = try? await AlarmManager.shared.requestAuthorization() }
    }

    private static let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func start(completion: @escaping (ToolResultCode) -> Void) {
        // Asked for again after the link dropped: it goes on, for the whole time once more
        if isRinging {
            setLimit()
            completion(.completed)
            return
        }
        isRinging = true
        setLimit()
        let token = generation
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let notices = settings.authorizationStatus == .authorized && settings.soundSetting == .enabled
            DispatchQueue.main.async {
                guard let self, self.generation == token, self.isRinging else { return }
                let active = UIApplication.shared.applicationState == .active
                let alarms = AlarmManager.shared.authorizationState == .authorized
                self.ring(RingWay.best(alarms: alarms, active: active, notices: notices), notices: notices, completion: completion)
            }
        }
    }

    func stop() {
        generation += 1
        watching?.cancel()
        watching = nil
        pulse?.invalidate()
        pulse = nil
        limit?.invalidate()
        limit = nil
        isRinging = false
        switch way {
        case .alarm:
            // Before it sounds it can only be cancelled, and then only stopped
            if (try? AlarmManager.shared.stop(id: Self.alarmID)) == nil { try? AlarmManager.shared.cancel(id: Self.alarmID) }
        case .notice:
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
            center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
        case .pulse, nil: break
        }
        way = nil
    }

    /// The sound of the app ends with it in the background. An alarm goes on.
    func appDidEnterBackground() {
        guard isRinging, way == .pulse else { return }
        pulse?.invalidate()
        pulse = nil
        ring(.notice, notices: true) { _ in }
    }

    private func setLimit() {
        limit?.invalidate()
        limit = Timer.scheduledTimer(withTimeInterval: Self.maxDuration, repeats: false) { [weak self] _ in self?.stop() }
    }

    private func ring(_ chosen: RingWay?, notices: Bool, completion: @escaping (ToolResultCode) -> Void) {
        way = chosen
        switch chosen {
        case .alarm: startAlarm(notices: notices, completion: completion)
        case .pulse:
            startPulse()
            completion(.completed)
        case .notice: postNotice(completion: completion)
        case nil:
            stop()
            completion(.unavailable)
        }
    }

    private func startAlarm(notices: Bool, completion: @escaping (ToolResultCode) -> Void) {
        let token = generation
        let title: LocalizedStringResource = "Your watch is looking for this iPhone"
        let alert = if #available(iOS 26.1, *) { AlarmPresentation.Alert(title: title) } else {
            AlarmPresentation.Alert(title: title, stopButton: AlarmButton(text: "Here it is", textColor: .white, systemImageName: "checkmark"))
        }
        let look = AlarmAttributes<FindAlarm>(presentation: AlarmPresentation(alert: alert), tintColor: .orange)
        Task { @MainActor [weak self] in
            do {
                _ = try await AlarmManager.shared.schedule(id: Self.alarmID, configuration: .alarm(schedule: .fixed(Date().addingTimeInterval(1)), attributes: look))
            } catch {
                guard let self, self.generation == token, self.isRinging else { return }
                let active = UIApplication.shared.applicationState == .active
                self.ring(RingWay.next(after: .alarm, active: active, notices: notices), notices: notices, completion: completion)
                return
            }
            // Stopped while it was being set
            guard let self, self.generation == token, self.isRinging else {
                try? AlarmManager.shared.cancel(id: Self.alarmID)
                return
            }
            completion(.completed)
            self.watchAlarm(token)
        }
    }

    /// Whoever finds the iPhone stops the alarm on it, and then there is nothing left to look for.
    private func watchAlarm(_ token: Int) {
        watching = Task { @MainActor [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                guard let self, self.generation == token else { return }
                guard !alarms.contains(where: { $0.id == Self.alarmID }) else { continue }
                self.way = nil
                self.stop()
                self.stoppedHere?()
                return
            }
        }
    }

    private func startPulse() {
        let sound = {
            AudioServicesPlaySystemSound(Self.soundID)
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        sound()
        pulse = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in sound() }
    }

    private func postNotice(completion: @escaping (ToolResultCode) -> Void) {
        let token = generation
        way = .notice
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your watch is looking for this iPhone")
        content.body = String(localized: "Allow alarms for WearBridge so that it also rings in Silent mode.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                if error != nil { self.stop() }
                completion(error == nil ? .completed : .unavailable)
            }
        }
    }
}
