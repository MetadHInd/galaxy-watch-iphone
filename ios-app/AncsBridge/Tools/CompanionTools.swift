import Combine
import Contacts
import CoreLocation
import Foundation
import UIKit

/// Selected contact, held in memory only.
struct ToolSelectedContact: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let number: String
}

/// Companion tools controller (B7). Main queue only; intentionally not actor-isolated.
/// The BLE layer sets `send`, forwards inbound frames to `receive`, and calls `disconnect()`.
final class CompanionTools: ObservableObject {
    static let maxSelectedContacts = 5
    static let findDuration: TimeInterval = 30

    /// Outbound frame sink supplied by the BLE layer. Called on the main queue.
    var send: ((ToolFrame) -> Void)?
    var discardContact: ((UInt32) -> Void)?
    /// Largest frame the current link takes.
    var linkLimit: () -> Int = { 20 }
    // Bind each presented picker to the exact grant and HELLO that opened it.
    @Published private(set) var contactSession = UUID()

    @Published private(set) var trustedPeer: UUID?
    @Published private(set) var pendingPeer: UUID?
    @Published private(set) var pendingCode: String?
    @Published private(set) var pendingReplacesTrust = false
    @Published private(set) var connectedPeer: UUID?
    @Published private(set) var sessionTrusted = false
    @Published private(set) var grants = ToolGrants.none
    @Published private(set) var selectedContacts: [ToolSelectedContact] = []
    @Published private(set) var contactStatus: String?
    private var contactTransfer: (id: UInt32, contact: ToolSelectedContact)?
    private var contactTimer: Timer?
    @Published private(set) var shareAll: Bool
    @Published private(set) var bookStatus: String?
    private var bookTransfer: (id: UInt32, data: Data, count: Int)?
    private var bookPieces: [ToolFrame] = []
    /// Which contact each line of the book belongs to, only for those with a photo.
    private var photoIDs: [UInt32: String] = [:]
    private var bookPosition = 0
    private var bookRepeats = 0
    private static let maxBookRepeats = 100
    private var bookRequest = UUID()
    private var bookRetry: DispatchWorkItem?
    private var bookDeadline: DispatchWorkItem?
    private var bookAttempts = 0
    private static let maxBookAttempts = 3
    /// Wait for the watch's answer, by bytes sent. Assumes a slow link, so a long book is not cut short.
    var bookTimeout: (Int) -> TimeInterval = { 15 + Double($0) / 2_000 }
    private let contacts: ContactSource
    private let defaults: UserDefaults
    private static let shareAllKey = "tools.shareAllContacts"
    private var voice = VoiceInbox()
    /// Gives the recorded reply to the user and says whether they will see it.
    var onVoice: (VoiceNote, @escaping (Bool) -> Void) -> Void = { QuickReplyLauncher.shared.deliver($0, seen: $1) }
    private var sharing: WatchShare?
    private var shareNumber: UInt8 = 0
    private var shareDeadline: DispatchWorkItem?
    private var headphonesAsked: Date?
    @Published private(set) var cameraReady = false
    @Published private(set) var captureActive = false
    @Published private(set) var ringing = false
    @Published private(set) var findingWatch = false

    let camera = ToolCameraController()
    let ring = ToolRingController()

    private let store: ToolTrustStore
    private var session = ToolSession()
    private var helloID: UInt32?
    /// Replaced in tests.
    var hasHeadphones: () -> Bool = { PhoneHeadphones.connected }
    private var cameraSession = UUID()
    private var photoRequest: UInt32?
    private var lastCameraState: ToolFrame?
    private var phoneID: UInt32
    private var findID: UInt32?
    @Published private(set) var routeStatus: String?
    /// The watch's own battery sensor, in Celsius. It is not the temperature of the body.
    @Published private(set) var watchTemperature: Double?
    @Published private(set) var watchCharge: WatchCharge?
    /// Metres, from the watch's barometer and the forecast.
    @Published private(set) var watchAltitude: Double?
    @Published private(set) var watchPressure: WatchPressure?
    /// In memory only: a height says where one is.
    private var height: AltitudeFix.Height?
    private var altitudeFix: AltitudeFix?
    @Published private(set) var weather: WeatherNow?
    let forecast: WeatherCenter
    let navigator = Navigator()
    @Published private(set) var shareAgenda: Bool
    @Published private(set) var agendaStatus: String?
    private let agenda: AgendaSource
    private static let shareAgendaKey = "tools.shareAgenda"
    private var routeID: UInt32?
    private var findTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    init(store: ToolTrustStore = ToolTrustStore(), contacts: ContactSource = PhoneContacts(),
         agenda: AgendaSource = PhoneAgenda(), forecast: WeatherCenter? = nil, defaults: UserDefaults = .standard) {
        self.store = store
        self.contacts = contacts
        self.defaults = defaults
        shareAll = defaults.bool(forKey: Self.shareAllKey)
        self.agenda = agenda
        self.forecast = forecast ?? WeatherCenter(defaults: defaults)
        shareAgenda = defaults.bool(forKey: Self.shareAgendaKey)
        phoneID = UInt32.random(in: 1...0x7FFF_FFFF)
        trustedPeer = store.trustedPeer
        grants = trustedPeer == nil ? .none : store.grants

        camera.$isReady
            .sink { [weak self] ready in
                self?.cameraReady = ready
                self?.sendState()
            }
            .store(in: &cancellables)
        camera.$isBusy
            .sink { [weak self] busy in self?.captureActive = busy }
            .store(in: &cancellables)
        // Read the complete snapshot after @Published has applied its changes.
        camera.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.publishCameraState() }
            .store(in: &cancellables)
        camera.$countdownSeconds.removeDuplicates().sink { [weak self] seconds in
            guard let self, self.sessionTrusted, self.grants.camera, let id = self.photoRequest,
                  (0...10).contains(seconds) else { return }
            self.send?(ToolFrame(op: ToolOp.countdown.rawValue, id: id, payload: [UInt8(seconds)]))
        }.store(in: &cancellables)
        navigator.changed = { [weak self] in self?.sendGuide($0) }
        navigator.located = { [weak self] in self?.measured($0) }
        self.forecast.located = { [weak self] in self?.measured($0) }
        self.forecast.$weather.sink { [weak self] weather in
            self?.weather = weather?.now
            guard let weather else { return }
            self?.sendWeather(weather)
            // Told before it is stored: the altitude reads the new one a moment later
            DispatchQueue.main.async { self?.fixAltitude() }
        }.store(in: &cancellables)
        ring.$isRinging
            .sink { [weak self] active in self?.ringing = active }
            .store(in: &cancellables)
        ring.stoppedHere = { [weak self] in
            guard let self, self.connectedPeer != nil, self.sessionTrusted else { return }
            self.send?(ToolFrame(op: ToolOp.stop.rawValue, id: self.nextPhoneID(), payload: []))
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.grants.ring == true { ToolRingController.askForAlarms() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.appDidEnterBackground()
        })
        observers.append(center.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            // Several changes arrive together while iCloud syncs.
            self?.scheduleBook(after: 5)
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - Status

    var statusText: String {
        if pendingPeer != nil { return "Confirm the code on both devices" }
        guard connectedPeer != nil else {
            return trustedPeer == nil ? String(localized: "No trusted watch") : String(localized: "Watch not connected")
        }
        guard sessionTrusted else { return "Watch not trusted" }
        if captureActive { return "Capture in progress" }
        if ringing || findingWatch { return "Alert active" }
        return "Tools ready"
    }

    var canShareContacts: Bool {
        sessionTrusted && grants.contacts && connectedPeer != nil && contactTransfer == nil
    }

    var canFindWatch: Bool {
        sessionTrusted && grants.ring && connectedPeer != nil && findID == nil
    }

    // MARK: - Inbound

    /// Handles HELLO, watch commands and watch RESULT frames from `peer`.
    func receive(_ frame: ToolFrame, peer: UUID) {
        // After a quick reconnect iOS may not say that the old subscription ended: the same watch's hello is the proof.
        if frame.op == ToolOp.hello.rawValue, frame.id > 0, connectedPeer == peer {
            // It did not hear the answer
            if frame.id == helloID { sendState(); return }
            disconnect()
        }
        guard isSelectedOrUnselected(peer), connectedPeer == nil || connectedPeer == peer,
              let op = ToolOp(rawValue: frame.op), session.accept(frame) else { return }
        switch op {
        case .hello:
            handleHello(id: frame.id, peer: peer)
        case .capture, .flip, .cancel, .ring, .stop, .zoom, .flash, .videoStart, .videoStop:
            guard connectedPeer == peer, helloID != nil else { return }
            handleCommand(frame, op: op)
        case .result:
            handleWatchResult(frame, peer: peer)
        case .bookNext:
            guard connectedPeer == peer, bookTransfer?.id == frame.id else { return }
            handleBookNext(frame.payload)
        case .watchTemperature:
            guard connectedPeer == peer else { return }
            let tenths = Int16(bitPattern: UInt16(frame.payload[0]) | UInt16(frame.payload[1]) << 8)
            if (-400...1000).contains(tenths) { watchTemperature = Double(tenths) / 10 }
        case .watchCharge:
            guard connectedPeer == peer else { return }
            watchCharge = WatchCharge(frame.payload, at: Date())
        case .watchAltitude:
            guard connectedPeer == peer else { return }
            let metres = Int16(bitPattern: UInt16(frame.payload[0]) | UInt16(frame.payload[1]) << 8)
            if (-500...9000).contains(metres) { watchAltitude = Double(metres) }
        case .pressure:
            guard connectedPeer == peer, let reading = WatchPressure(frame.payload, at: Date()) else { return }
            watchPressure = reading
            fixAltitude()
        case .guideEnd:
            guard connectedPeer == peer, sessionTrusted else { return }
            navigator.stop()
        case .guideView:
            guard connectedPeer == peer, sessionTrusted else { return }
            navigator.watchIsLooking(at: MapView(frame.payload))
        case .mapAsk:
            guard connectedPeer == peer, sessionTrusted else { return }
            let key = frame.payload.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            let drawn = navigator.map?.image(key) != nil
            Task { @MainActor in RouteStreets.note("asked, have it: \(drawn)") }
            ContactBook.photo(key: key, image: navigator.map?.image(key), linkLimit: linkLimit(), most: RouteStreets.maxPieces).forEach { sendInfo(.mapTile, $0) }
        case .photoAsk:
            guard connectedPeer == peer else { return }
            answerPhoto(frame.payload)
        case .headphones:
            guard connectedPeer == peer, sessionTrusted, frame.payload.isEmpty else { return }
            headphonesAsked = Date()
            sendInfo(.headphones, [hasHeadphones() ? 1 : 0])
        case .voiceStart:
            guard connectedPeer == peer, frame.id == helloID else { return }
            if !voice.start(frame.payload) { sendInfo(.voiceResult, [frame.payload[0], 2]) }
        case .voiceData:
            guard connectedPeer == peer, frame.id == helloID, let step = voice.add(frame.payload) else { return }
            finishVoice(step, number: frame.payload[0])
        case .shareNext:
            guard connectedPeer == peer, frame.id == helloID, let asked = WatchShare.request(frame.payload) else { return }
            continueShare(asked.number, from: asked.offset)
        case .infoAsk:
            guard connectedPeer == peer else { return }
            if frame.payload[0] == 1 { answerWeather() } else { answerAgenda() }
        case .state, .contact, .clear, .cameraState, .countdown, .bookStart, .bookData, .route, .weather, .agenda, .photo, .guide, .mapTile, .weatherMore, .voiceResult, .shareStart, .shareData:
            return // phone-to-watch only
        }
    }

    /// Clears transfers, alerts, capture and session state. Pending trust is dropped.
    func disconnect() {
        voice.clear()
        endShare(.failed)
        headphonesAsked = nil
        resetSession()
        connectedPeer = nil
        helloID = nil
        session = ToolSession()
        pendingPeer = nil
        pendingCode = nil
        pendingReplacesTrust = false
    }

    // MARK: - Selection

    /// Selects the watch whose trust and grants apply. Nil selects none, so no watch is accepted.
    /// Clears all transient session, contact, ring, camera and capture state first.
    func selectWatch(_ peer: UUID?) {
        disconnect()
        store.selectWatch(peer)
        refreshTrust()
    }

    /// Purges trust and grants for `peer` only. When it is the selected watch, revokes it
    /// (sends CLEAR if live), clears transient state and leaves no watch selected.
    func forgetWatch(_ peer: UUID) {
        if store.selectedPeer == peer {
            revokeTrust()
            store.forgetWatch(peer)
            selectWatch(nil)
        } else {
            if connectedPeer == peer { disconnect() }
            store.forgetWatch(peer)
        }
    }

    /// Explicit selection admits only the selected peer (none when nil). Without explicit selection, any peer.
    private func isSelectedOrUnselected(_ peer: UUID) -> Bool {
        !store.selectionIsExplicit || store.selectedPeer == peer
    }

    private func refreshTrust() {
        trustedPeer = store.trustedPeer
        grants = store.grants
    }

    private func handleHello(id: UInt32, peer: UUID) {
        if let current = connectedPeer, current != peer { return } // one watch at a time
        resetSession()
        connectedPeer = peer
        helloID = id

        if peer == trustedPeer {
            sessionTrusted = true
        } else {
            sessionTrusted = false
            pendingPeer = peer
            pendingCode = ToolConfirmationCode.make(id)
            // Standalone controllers can receive a different peer before explicit selection.
            pendingReplacesTrust = trustedPeer != nil
        }
        sendState()
        if let guide = navigator.guide { sendGuide(guide) }
        syncBook()
    }

    private func handleCommand(_ frame: ToolFrame, op: ToolOp) {
        guard sessionTrusted else {
            reply(frame.id, .denied)
            return
        }

        switch op {
        case .capture:
            guard let request = ToolCaptureRequest.parse(frame.payload) else {
                reply(frame.id, .failed)
                return
            }
            guard grants.camera else {
                reply(frame.id, .denied)
                return
            }
            guard !camera.isBusy else {
                reply(frame.id, .unavailable)
                return
            }
            let session = cameraSession
            photoRequest = frame.id
            camera.capture(delay: request.delay, count: request.count) { [weak self] code in
                guard let self, self.cameraSession == session, self.photoRequest == frame.id else { return }
                self.photoRequest = nil
                self.reply(frame.id, code)
            }

        case .flip:
            guard grants.camera else {
                reply(frame.id, .denied)
                return
            }
            let switched = !camera.isBusy && camera.flip()
            reply(frame.id, switched ? .completed : .unavailable)

        case .cancel:
            if camera.isBusy && photoRequest != nil {
                camera.cancel()
                reply(frame.id, .completed)
            } else {
                reply(frame.id, .unavailable)
            }

        case .zoom, .flash, .videoStart, .videoStop:
            guard ToolFrame.decode(frame.data) != nil else { reply(frame.id, .failed); return }
            guard grants.camera else { reply(frame.id, .denied); return }
            guard camera.isReady else { reply(frame.id, .unavailable); return }
            let session = cameraSession
            let done: (ToolResultCode) -> Void = { [weak self] code in
                guard let self, self.cameraSession == session, self.sessionTrusted, self.grants.camera else { return }
                self.publishCameraState()
                self.reply(frame.id, code)
            }
            switch op {
            case .zoom:
                camera.setZoom(Int(frame.payload[0]), completion: done)
            case .flash:
                done(camera.setFlash(frame.payload[0] == 1))
            case .videoStart:
                guard camera.videoArmed, camera.videoSupported else { done(.unavailable); return }
                camera.startVideo(completion: done)
            case .videoStop:
                camera.stopVideo(completion: done)
            default: break
            }

        case .ring:
            guard grants.ring else {
                reply(frame.id, .denied)
                return
            }
            let session = helloID
            let peerForRing = connectedPeer
            ring.start { [weak self] result in
                guard let self, self.helloID == session, self.connectedPeer == peerForRing, self.sessionTrusted else { return }
                self.reply(frame.id, result)
            }

        case .stop:
            ring.stop()
            stopFindWatch(sendStop: false)
            reply(frame.id, .completed)

        default:
            break
        }
    }

    private func handleWatchResult(_ frame: ToolFrame, peer: UUID) {
        guard connectedPeer == peer, sessionTrusted else { return }
        if let transfer = contactTransfer, transfer.id == frame.id {
            clearTransfer()
            if frame.payload.first == ToolResultCode.completed.rawValue {
                selectedContacts.append(transfer.contact)
            } else {
                contactStatus = "Watch rejected contact. Choose again to retry."
            }
            return
        }
        if let book = bookTransfer, book.id == frame.id {
            handleBookResult(frame.payload.first.flatMap(ToolResultCode.init), book)
            return
        }
        if frame.id == routeID {
            routeID = nil
            switch frame.payload.first.flatMap(ToolResultCode.init) {
            case .completed: routeStatus = "Sent. Tap Start on the watch."
            case .unavailable: routeStatus = "The watch has no Google Maps."
            default: routeStatus = "The watch did not take the route."
            }
            return
        }
        guard frame.id == findID else { return }
        if frame.payload.first != ToolResultCode.completed.rawValue {
            stopFindWatch(sendStop: false)
        }
    }

    // MARK: - Trust and consent

    /// Confirms the pending code. Persists the peer only after this call.
    func confirmPendingPeer() {
        guard let peer = pendingPeer else { return }
        // Creates only this peer's record (grants none unless already stored for it). Never copies grants.
        // Another watch needs its own yes before it gets the whole address book.
        if trustedPeer != peer { storeShareAll(false) }
        store.trustedPeer = peer
        refreshTrust()
        pendingPeer = nil
        pendingCode = nil
        pendingReplacesTrust = false
        if connectedPeer == peer {
            sessionTrusted = true
            sendState()
            syncBook()
        }
    }

    func rejectPendingPeer() {
        pendingPeer = nil
        pendingCode = nil
        pendingReplacesTrust = false
    }

    func setGrant(_ kind: ToolGrantKind, _ enabled: Bool) {
        guard trustedPeer != nil else { return }
        switch kind {
        case .camera:
            grants.camera = enabled
            if !enabled { invalidateCamera() }
        case .ring:
            grants.ring = enabled
            if enabled { ToolRingController.askForAlarms() } else { stopRinging() }
        case .contacts:
            grants.contacts = enabled
            if !enabled { clearContacts() }
        }
        store.grants = grants
        sendState()
        if kind == .contacts { syncBook() }
    }

    /// Removes trust, grants and selected contacts. Sends CLEAR and STATE 0 when connected.
    func revokeTrust() {
        contactSession = UUID()
        if sessionTrusted {
            send?(ToolFrame(op: ToolOp.clear.rawValue, id: nextPhoneID(), payload: []))
        }
        invalidateCamera()
        ring.stop()
        stopFindWatch(sendStop: false)
        clearTransfer()
        resetBook()
        storeShareAll(false)
        selectedContacts = []

        trustedPeer = nil
        grants = .none
        store.clear()

        if connectedPeer != nil {
            sessionTrusted = false
            sendState()
        }
    }

    // MARK: - Camera

    func cancelCapture() {
        camera.cancel()
    }

    // MARK: - Route

    private func sendGuide(_ guide: Guide?) {
        guard sessionTrusted else { return }
        if let guide { sendInfo(.guide, guide.payload(imperial: Locale.current.measurementSystem == .us)) } else { sendInfo(.guideEnd, []) }
    }

    // MARK: - Audio both ways

    private func finishVoice(_ step: VoiceInbox.Step, number: UInt8) {
        switch step {
        case .more: break
        case .broken: sendInfo(.voiceResult, [number, 2])
        case .done(let note):
            let hello = helloID
            onVoice(note) { [weak self] seen in
                guard let self, self.helloID == hello else { return }
                self.sendInfo(.voiceResult, [number, seen ? 0 : 1])
            }
        }
    }

    /// Sends an audio or a picture to the watch. False when there is no watch to take it.
    func share(_ kind: WatchShare.Kind, _ data: Data) -> Bool {
        guard connectedPeer != nil, helloID != nil else { return false }
        shareNumber = shareNumber % 255 + 1
        guard let new = WatchShare(number: shareNumber, kind: kind, data: data) else { return false }
        sharing = new
        sendInfo(.shareStart, new.start)
        waitForShare()
        return true
    }

    private func continueShare(_ number: UInt8, from offset: UInt32) {
        guard let current = sharing, current.number == number else { return }
        shareDeadline?.cancel()
        guard offset != WatchShare.refused, Int(offset) <= current.data.count else { endShare(.failed); return }
        if Int(offset) == current.data.count { endShare(.done); return }
        WatchShareStatus.shared.step = .sending(Int(offset) * 100 / current.data.count)
        current.pieces(from: Int(offset), linkLimit: linkLimit()).forEach { sendInfo(.shareData, $0) }
        waitForShare()
    }

    /// The watch asks for more after each window. Silent this long, it is gone.
    private func waitForShare() {
        let work = DispatchWorkItem { [weak self] in self?.endShare(.failed) }
        shareDeadline?.cancel()
        shareDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    private func endShare(_ step: WatchShareStatus.Step) {
        guard sharing != nil else { return }
        shareDeadline?.cancel()
        sharing = nil
        WatchShareStatus.shared.step = step
    }

    /// Headphones that come or go while the watch rings change where the call belongs.
    func routeChanged() {
        guard let headphonesAsked, Date().timeIntervalSince(headphonesAsked) < 60, connectedPeer != nil, sessionTrusted else { return }
        sendInfo(.headphones, [hasHeadphones() ? 1 : 0])
    }

    var canSendRoute: Bool { sessionTrusted && connectedPeer != nil }

    func sendRoute(mode: RouteMode, to point: CLLocationCoordinate2D) {
        guard canSendRoute, let payload = RouteLink.payload(mode: mode, latitude: point.latitude, longitude: point.longitude) else { return }
        let id = nextPhoneID()
        routeID = id
        routeStatus = "Sending…"
        send?(ToolFrame(op: ToolOp.route.rawValue, id: id, payload: payload))
    }

    func clearRouteStatus() { routeStatus = nil }

    // MARK: - Weather and calendar

    /// The watch usually asks with the app in the background, where iOS gives only a few seconds.
    private func answerWeather() {
        guard forecast.place != nil else { sendInfo(.weather, [InfoStatus.notSet.rawValue]); return }
        let peer = connectedPeer
        let task = UIApplication.shared.beginBackgroundTask(withName: "weather")
        forecast.refresh { [weak self] weather in
            if let self, self.connectedPeer == peer {
                if let weather { self.sendWeather(weather) } else { self.sendInfo(.weather, [InfoStatus.failed.rawValue]) }
            }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func sendWeather(_ weather: Weather) {
        let isUS = Locale.current.measurementSystem == .us
        sendInfo(.weather, weather.corrected(by: altitudeFix, place: forecast.place).payload(fahrenheit: isUS))
        sendInfo(.weatherMore, weather.detailsPayload(miles: isUS))
    }

    // MARK: - The watch's barometer

    /// The watch measures by itself now and then. This asks for a reading now.
    func askPressure() { sendInfo(.pressure, []) }

    private func measured(_ here: CLLocation) {
        height = .init(metres: here.altitude, accuracy: here.verticalAccuracy, speed: here.speed, at: here.timestamp)
        // On a trip there is one each second: only the one next to a reading of the watch says something
        if let watchPressure, altitudeFix?.at != watchPressure.at, abs(here.timestamp.timeIntervalSince(watchPressure.at)) <= 90 { fixAltitude() }
    }

    private func fixAltitude() {
        guard let watchPressure, let weather = forecast.weather, let place = forecast.place else { return }
        if let height, let fix = AltitudeFix(height, watchPressure, weather, place: place) {
            let isNews = altitudeFix.map { $0.place != place || abs($0.ratio - fix.ratio) > 0.0002 } ?? true
            altitudeFix = fix
            if isNews { sendWeather(weather) }
        }
        if let metres = weather.corrected(by: altitudeFix, place: place).altitude(watchPressure.hectopascals), metres != watchAltitude { watchAltitude = metres }
    }

    /// The calendar is private: it needs the confirmed code and its own switch.
    private func answerAgenda() {
        guard sessionTrusted, shareAgenda else { sendInfo(.agenda, [InfoStatus.notSet.rawValue]); return }
        guard agenda.allowed else { sendInfo(.agenda, [InfoStatus.notAllowed.rawValue]); return }
        let id = helloID
        agenda.next { [weak self] items in
            guard let self, self.helloID == id, self.sessionTrusted, self.shareAgenda else { return }
            self.sendInfo(.agenda, Agenda.payload(items, limit: min(self.linkLimit(), 512) - 6))
        }
    }

    private func sendInfo(_ op: ToolOp, _ payload: [UInt8]) {
        guard connectedPeer != nil, let id = helloID else { return }
        send?(ToolFrame(op: op.rawValue, id: id, payload: payload))
    }

    func setShareAgenda(_ on: Bool) {
        shareAgenda = on
        defaults.set(on, forKey: Self.shareAgendaKey)
        agendaStatus = nil
        guard on else { sendInfo(.agenda, [InfoStatus.notSet.rawValue]); return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let allowed = await self.agenda.requestAccess()
            guard self.shareAgenda else { return }
            self.agendaStatus = allowed ? nil : "Calendar access is off. Allow it in Settings, Apps, WearBridge."
            self.answerAgenda()
        }
    }

    // MARK: - Ring and find

    /// Phone-initiated find for the watch. Remote alert stops after 30 seconds.
    func findWatch() {
        guard canFindWatch else { return }
        let id = nextPhoneID()
        findID = id
        findingWatch = true
        send?(ToolFrame(op: ToolOp.ring.rawValue, id: id, payload: []))
        findTimer = Timer.scheduledTimer(withTimeInterval: Self.findDuration, repeats: false) { [weak self] _ in
            self?.stopFindWatch(sendStop: true)
        }
    }

    /// Stops local ring and any phone-initiated find, sending STOP to the watch.
    func stopRinging() {
        let wasActive = ring.isRinging || findID != nil
        ring.stop()
        stopFindWatch(sendStop: false)
        if wasActive, connectedPeer != nil, sessionTrusted {
            send?(ToolFrame(op: ToolOp.stop.rawValue, id: nextPhoneID(), payload: []))
        }
    }

    private func stopFindWatch(sendStop: Bool) {
        findTimer?.invalidate()
        findTimer = nil
        guard findID != nil else { return }
        findID = nil
        findingWatch = false
        if sendStop, connectedPeer != nil, sessionTrusted {
            send?(ToolFrame(op: ToolOp.stop.rawValue, id: nextPhoneID(), payload: []))
        }
    }

    // MARK: - Contacts

    /// Sends one selected contact as a CONTACT transfer with a fresh phone-generated ID.
    @discardableResult
    func addContact(name: String, number: String) -> Bool {
        guard canShareContacts, selectedContacts.count < Self.maxSelectedContacts else { return false }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNumber = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = nextPhoneID()
        guard let frames = ToolContactChunker.frames(name: cleanName, number: cleanNumber, id: id) else {
            return false
        }
        contactTransfer = (id, ToolSelectedContact(name: cleanName, number: cleanNumber))
        contactStatus = "Waiting for watch confirmation…"
        contactTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self, self.contactTransfer?.id == id else { return }
            self.clearTransfer()
            self.contactStatus = "Delivery unconfirmed. Check the watch or choose the contact again."
        }
        frames.forEach { send?($0) }
        return true
    }

    private func clearTransfer() {
        if let transfer = contactTransfer { discardContact?(transfer.id) }
        contactTimer?.invalidate()
        contactTimer = nil
        contactTransfer = nil
        contactStatus = nil
    }

    /// Clears phone and watch contacts.
    func clearContacts() {
        contactSession = UUID()
        clearTransfer()
        resetBook()
        selectedContacts.removeAll()
        if sessionTrusted {
            send?(ToolFrame(op: ToolOp.clear.rawValue, id: nextPhoneID(), payload: []))
        }
    }

    // MARK: - Whole address book

    /// Shares every contact with the trusted watch, or stops and clears them there.
    func setShareAll(_ enabled: Bool) {
        guard enabled else {
            storeShareAll(false)
            clearContacts()
            return
        }
        contacts.requestAccess { [weak self] granted in
            guard let self else { return }
            guard granted else {
                self.bookStatus = "Allow Contacts for WearBridge in iPhone Settings."
                return
            }
            self.storeShareAll(true)
            if self.grants.contacts { self.syncBook() } else { self.setGrant(.contacts, true) }
        }
    }

    private func storeShareAll(_ enabled: Bool) {
        shareAll = enabled
        defaults.set(enabled, forKey: Self.shareAllKey)
    }

    private func scheduleBook(after seconds: TimeInterval) {
        bookRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.syncBook() }
        bookRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Announces the current book. The watch answers whether it still needs the data.
    private func syncBook() {
        guard shareAll, sessionTrusted, grants.contacts, connectedPeer != nil, contacts.hasAccess else { return }
        let request = UUID()
        bookRequest = request
        contacts.all { [weak self] entries in
            guard let self, self.bookRequest == request, self.shareAll, self.sessionTrusted, self.grants.contacts else { return }
            guard let entries else { self.bookStatus = "Contacts could not be read."; return }
            self.photoIDs = Dictionary(entries.compactMap { entry in entry.photoID.map { (ContactBook.key(entry), $0) } }, uniquingKeysWith: { first, _ in first })
            let data = ContactBook.encode(entries)
            let id = self.nextPhoneID()
            self.bookTransfer = (id, data, data.lazy.filter { $0 == 10 }.count)
            self.bookStatus = "Sending contacts…"
            self.awaitBookResult(id: id, bytes: 0)
            self.send?(ContactBook.start(id: id, data: data))
        }
    }

    /// Without an answer the transfer starts over: the watch may have missed part of it.
    private func awaitBookResult(id: UInt32, bytes: Int) {
        bookDeadline?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.bookTransfer?.id == id else { return }
            self.bookTransfer = nil
            self.retryBook()
        }
        bookDeadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + bookTimeout(bytes), execute: work)
    }

    private func retryBook() {
        bookAttempts += 1
        if bookAttempts < Self.maxBookAttempts {
            syncBook()
        } else {
            bookAttempts = 0
            bookStatus = "The watch did not take the contacts. Turn this off and on to retry."
        }
    }

    /// The watch asks for one photo at a time, for the names on its screen.
    private func answerPhoto(_ payload: [UInt8]) {
        guard shareAll, sessionTrusted, grants.contacts, let id = helloID else { return }
        let key = payload.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let answer = { [weak self] (image: Data?) in
            guard let self, self.helloID == id, self.sessionTrusted, self.shareAll, self.grants.contacts else { return }
            ContactBook.photo(key: key, image: image, linkLimit: self.linkLimit()).forEach { self.sendInfo(.photo, $0) }
        }
        if let contact = photoIDs[key] { contacts.photo(contact, answer) } else { answer(nil) }
    }

    /// The watch has everything before `next`.
    private func handleBookNext(_ payload: [UInt8]) {
        guard let book = bookTransfer, payload.count == 2 else { return }
        let next = Int(payload[0]) | Int(payload[1]) << 8
        if next <= bookPosition { bookRepeats += 1 }
        guard bookRepeats <= Self.maxBookRepeats else {
            bookDeadline?.cancel()
            bookTransfer = nil
            return retryBook()
        }
        sendBookPieces(from: next, id: book.id)
    }

    private func sendBookPieces(from next: Int, id: UInt32) {
        guard let range = ContactBook.window(from: next, count: bookPieces.count) else { return }
        bookPosition = next
        awaitBookResult(id: id, bytes: bookPieces[range].reduce(0) { $0 + $1.payload.count })
        bookPieces[range].forEach { send?($0) }
    }

    private func handleBookResult(_ code: ToolResultCode?, _ book: (id: UInt32, data: Data, count: Int)) {
        switch code {
        case .unavailable:
            guard let pieces = ContactBook.pieces(id: book.id, data: book.data, linkLimit: linkLimit()) else { fallthrough }
            bookPieces = pieces
            bookPosition = 0
            bookRepeats = 0
            sendBookPieces(from: 0, id: book.id)
        case .completed:
            bookDeadline?.cancel()
            bookAttempts = 0
            bookTransfer = nil
            bookStatus = "\(book.count) \(book.count == 1 ? "number" : "numbers") on the watch"
        case .failed:
            bookDeadline?.cancel()
            bookTransfer = nil
            retryBook()
        default:
            bookDeadline?.cancel()
            bookAttempts = 0
            bookTransfer = nil
            bookStatus = "The watch did not take the contacts. Turn this off and on to retry."
        }
    }

    private func resetBook() {
        bookRequest = UUID()
        bookDeadline?.cancel()
        bookAttempts = 0
        bookTransfer = nil
        bookStatus = nil
    }

    // MARK: - Helpers

    private func appDidEnterBackground() {
        ring.appDidEnterBackground()
    }

    private func resetSession() {
        contactSession = UUID()
        clearTransfer()
        resetBook()
        invalidateCamera()
        // An iPhone being looked for goes on ringing when the watch walks out of reach
        stopFindWatch(sendStop: false)
        selectedContacts = []
        watchTemperature = nil
        watchCharge = nil
        watchAltitude = nil
        watchPressure = nil
        sessionTrusted = false
    }

    private func stateMask() -> ToolStateMask {
        guard sessionTrusted else { return [] }
        var mask: ToolStateMask = [.trusted]
        if grants.camera { mask.insert(.cameraAllowed) }
        if grants.camera && cameraReady { mask.insert(.cameraReady) }
        if grants.ring { mask.insert(.ringAllowed) }
        if grants.contacts { mask.insert(.contactsAllowed) }
        return mask
    }

    private func sendState() {
        guard connectedPeer != nil, let id = helloID else { return }
        send?(ToolFrame(op: ToolOp.state.rawValue, id: id, payload: [stateMask().rawValue]))
        lastCameraState = nil
        if cameraReady { DispatchQueue.main.async { [weak self] in self?.publishCameraState() } }
    }

    private func invalidateCamera() {
        cameraSession = UUID()
        photoRequest = nil
        lastCameraState = nil
        camera.close()
    }

    private func publishCameraState() {
        guard sessionTrusted, grants.camera, camera.isReady, cameraReady, let id = helloID else { return }
        var flags: CameraStateMask = []
        if camera.videoSupported && camera.videoArmed { flags.insert(.videoArmed) }
        if camera.isRecording { flags.insert(.recording) }
        if camera.flashSupported { flags.insert(.flashSupported) }
        if camera.flashOn { flags.insert(.flashOn) }
        if camera.isBusy { flags.insert(.busy) }
        let frame = ToolFrame(op: ToolOp.cameraState.rawValue, id: id,
                              payload: [flags.rawValue, UInt8(camera.maxZoom), UInt8(camera.zoom)])
        guard frame != lastCameraState else { return }
        lastCameraState = frame
        send?(frame)
    }

    private func reply(_ id: UInt32, _ code: ToolResultCode) {
        guard connectedPeer != nil else { return }
        send?(ToolFrame(op: ToolOp.result.rawValue, id: id, payload: [code.rawValue]))
    }

    private func nextPhoneID() -> UInt32 {
        phoneID = phoneID &+ 1
        if phoneID == 0 { phoneID = 1 }
        return phoneID
    }
}
