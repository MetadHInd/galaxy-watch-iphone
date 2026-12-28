import XCTest
import CoreBluetooth
@testable import AncsBridge

/// Encryption of B2-B4, republishing and quick reply handling.
final class CompanionServiceTests: XCTestCase {

    private func service(_ characteristics: [CBMutableCharacteristic]) -> CBMutableService {
        let service = CBMutableService(type: BLEConstants.companionServiceUUID, primary: true)
        service.characteristics = characteristics
        return service
    }

    private var tools: CBMutableCharacteristic {
        CBMutableCharacteristic(type: BLEConstants.toolsUUID, properties: [.notify, .notifyEncryptionRequired, .write],
                                value: nil, permissions: [.writeable, .writeEncryptionRequired])
    }

    // MARK: Permissions

    func testStatusQuickReplyAndCallStateRequireEncryption() {
        for char in [PeripheralManager.makeStatusCharacteristic(), PeripheralManager.makeCallStateCharacteristic()] {
            XCTAssertTrue(char.permissions.contains(.readEncryptionRequired))
            XCTAssertTrue(char.properties.contains(.notifyEncryptionRequired))
            XCTAssertTrue(char.properties.isSuperset(of: [.read, .notify]))
        }
        let reply = PeripheralManager.makeQuickReplyCharacteristic()
        XCTAssertTrue(reply.permissions.contains(.writeEncryptionRequired))
        XCTAssertTrue(reply.properties.isSuperset(of: [.write, .writeWithoutResponse]))
    }

    func testRestoredServiceIsReusedOnlyWithCurrentPermissions() {
        let status = PeripheralManager.makeStatusCharacteristic()
        let reply = PeripheralManager.makeQuickReplyCharacteristic()
        let call = PeripheralManager.makeCallStateCharacteristic()
        XCTAssertTrue(PeripheralManager.isCurrent(service([status, reply, call, tools])))
        XCTAssertFalse(PeripheralManager.isCurrent(service([status, reply, call])), "no B7")
        XCTAssertFalse(PeripheralManager.isCurrent(service([status, call, tools])), "no B3")

        let openStatus = CBMutableCharacteristic(type: BLEConstants.connectionStatusUUID, properties: [.read, .notify],
                                                 value: nil, permissions: [.readable])
        let openReply = CBMutableCharacteristic(type: BLEConstants.quickReplyCharacteristicUUID,
                                                properties: [.write, .writeWithoutResponse], value: nil, permissions: [.writeable])
        let openCall = CBMutableCharacteristic(type: BLEConstants.callStateCharacteristicUUID, properties: [.read, .notify],
                                               value: nil, permissions: [.readable])
        XCTAssertFalse(PeripheralManager.isCurrent(service([openStatus, reply, call, tools])))
        XCTAssertFalse(PeripheralManager.isCurrent(service([status, openReply, call, tools])))
        XCTAssertFalse(PeripheralManager.isCurrent(service([status, reply, openCall, tools])))
    }

    /// If iOS restores no permissions at all, the notify property still tells both layouts apart.
    func testUnknownRestoredPermissionsDoNotDiscardAValidService() {
        let encrypted = CompanionServicePolicy.Access(notifyEncrypted: true, permissionsKnown: false,
                                                      readEncrypted: false, writeEncrypted: false)
        let open = CompanionServicePolicy.Access(notifyEncrypted: false, permissionsKnown: false,
                                                 readEncrypted: false, writeEncrypted: false)
        XCTAssertTrue(CompanionServicePolicy.isCurrent(status: encrypted, quickReply: open, callState: encrypted, hasTools: true))
        XCTAssertFalse(CompanionServicePolicy.isCurrent(status: open, quickReply: open, callState: encrypted, hasTools: true))
    }

    // MARK: Publication

    func testServiceIsPublishedOnceWhilePoweredOn() {
        var publication = ServicePublication()
        XCTAssertTrue(publication.bluetoothChanged(poweredOn: true))
        XCTAssertFalse(publication.bluetoothChanged(poweredOn: true))
    }

    /// Resetting, unauthorized and the other states clear the GATT database too.
    func testServiceIsRepublishedAfterAnyOtherState() {
        var publication = ServicePublication()
        _ = publication.bluetoothChanged(poweredOn: true)
        XCTAssertFalse(publication.bluetoothChanged(poweredOn: false))
        XCTAssertTrue(publication.bluetoothChanged(poweredOn: true))
    }

    func testRestoredServiceIsNotPublishedAgain() {
        var publication = ServicePublication()
        publication.serviceRestored()
        XCTAssertFalse(publication.bluetoothChanged(poweredOn: true))
        XCTAssertFalse(publication.bluetoothChanged(poweredOn: false))
        XCTAssertTrue(publication.bluetoothChanged(poweredOn: true))
    }

    // MARK: Quick reply write

    private func decode(_ data: Data?, count: Int = 1, offset: Int = 0) -> Result<String, QuickReplyWrite.Rejection> {
        QuickReplyWrite.decode(requestCount: count, offset: offset, value: data)
    }

    func testQuickReplyAcceptsOneCompleteUTF8Write() {
        XCTAssertEqual(decode(Data("Léa|J'arrive 🚗".utf8)), .success("Léa|J'arrive 🚗"))
        XCTAssertEqual(decode(Data(repeating: 0x61, count: 512)), .success(String(repeating: "a", count: 512)))
    }

    func testQuickReplyRejections() {
        let valid = Data("Mom|Ok".utf8)
        XCTAssertEqual(decode(valid, count: 2), .failure(.multipleRequests))
        XCTAssertEqual(decode(valid, offset: 1), .failure(.offset))
        XCTAssertEqual(decode(nil), .failure(.length))
        XCTAssertEqual(decode(Data()), .failure(.length))
        XCTAssertEqual(decode(Data(" \n".utf8)), .failure(.length))
        XCTAssertEqual(decode(Data(repeating: 0x61, count: 513)), .failure(.length))
        XCTAssertEqual(decode(Data([0x4D, 0xFF, 0xFE])), .failure(.encoding))
    }

    func testQuickReplyRejectionsMapToATTErrors() {
        XCTAssertEqual(PeripheralManager.attError(for: .multipleRequests), .requestNotSupported)
        XCTAssertEqual(PeripheralManager.attError(for: .offset), .invalidOffset)
        XCTAssertEqual(PeripheralManager.attError(for: .length), .invalidAttributeValueLength)
        XCTAssertEqual(PeripheralManager.attError(for: .encoding), .unlikelyError)
    }

    // MARK: Pending replies

    func testPendingReplyIsTakenOnce() {
        var pending = PendingQuickReplies()
        XCTAssertNil(pending.add("Mom|Ok", id: "a"))
        XCTAssertEqual(pending.take("a"), "Mom|Ok")
        XCTAssertNil(pending.take("a"))
    }

    /// A relaunched app starts empty, so an old notification has nothing to send.
    func testUnknownReplyHasNoText() {
        var pending = PendingQuickReplies()
        XCTAssertNil(pending.take("before-restart"))
    }

    func testPendingRepliesAreBounded() {
        var pending = PendingQuickReplies()
        for index in 0..<PendingQuickReplies.limit { XCTAssertNil(pending.add("text", id: "\(index)")) }
        XCTAssertEqual(pending.add("text", id: "new"), "0", "the oldest is dropped so its notification can go too")
        XCTAssertNil(pending.take("0"))
        XCTAssertEqual(pending.take("new"), "text")
    }

    func testAReplyIsOnlyAcceptedWhenItWillBeSeen() {
        func reaches(active: Bool = false, allowed: Bool = true, banner: Bool = false, list: Bool = false, lock: Bool = false) -> Bool {
            QuickReplyReach.reaches(appActive: active, allowed: allowed, banner: banner, list: list, lockScreen: lock)
        }
        XCTAssertTrue(reaches(active: true, allowed: false))
        XCTAssertFalse(reaches(allowed: false, banner: true, list: true, lock: true))
        XCTAssertFalse(reaches())
        XCTAssertTrue(reaches(banner: true))
        XCTAssertTrue(reaches(list: true))
        XCTAssertTrue(reaches(lock: true))
    }

    func testNotificationCarriesNoReplyContent() {
        let content = QuickReplyLauncher.notificationContent()
        XCTAssertEqual(content.title, "Quick reply from your watch")
        XCTAssertEqual(content.body, "Tap to send.")
        XCTAssertTrue(content.userInfo.isEmpty)
    }
}
