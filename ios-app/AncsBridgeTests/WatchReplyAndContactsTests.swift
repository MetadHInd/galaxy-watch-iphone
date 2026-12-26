import XCTest
@testable import AncsBridge

final class WatchReplyAndContactsTests: XCTestCase {

    // MARK: - Contact book

    func testBookIsStableCleanAndUnique() {
        let entries = [ContactEntry(name: "Zoe", number: "2"), ContactEntry(name: "Ángela\n", number: "1"),
                       ContactEntry(name: "Zoe", number: "2"), ContactEntry(name: " ", number: "3"), ContactEntry(name: "B\0b", number: "")]
        let data = ContactBook.encode(entries)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "Ángela\0" + "1\nZoe\0" + "2\n")
        XCTAssertEqual(data, ContactBook.encode(entries.reversed()))
    }

    func testChecksumMatchesTheWatch() {
        XCTAssertEqual(ContactBook.crc32(Data("123456789".utf8)), 0xCBF4_3926) // standard CRC-32 check value
    }

    func testPiecesFitTheLinkAndRebuildTheBook() throws {
        let data = ContactBook.encode((0..<300).map { ContactEntry(name: "Persona \($0) ñ", number: "+57 300 \($0)") })
        for limit in [20, 182, 514] {
            let pieces = try XCTUnwrap(ContactBook.pieces(id: 9, data: data, linkLimit: limit))
            XCTAssertTrue(pieces.allSatisfy { $0.data.count <= min(limit, 512) && ToolFrame.decode($0.data) == $0 })
            XCTAssertEqual(Data(pieces.flatMap { $0.payload.dropFirst(2) }), data)
            XCTAssertEqual(pieces.last.map { Int($0.payload[0]) | Int($0.payload[1]) << 8 }, pieces.count - 1)
        }
        XCTAssertEqual(ContactBook.start(id: 9, data: data).data.count, 14)
        XCTAssertNil(ContactBook.pieces(id: 9, data: data, linkLimit: 8))
    }

    private struct FakeContacts: ContactSource {
        var hasAccess = true
        var entries: [ContactEntry]? = [ContactEntry(name: "Ana", number: "1")]
        func requestAccess(_ done: @escaping (Bool) -> Void) { done(hasAccess) }
        func all(_ done: @escaping ([ContactEntry]?) -> Void) { done(entries) }
        func photo(_ id: String, _ done: @escaping (Data?) -> Void) { done(id == "ana" ? Data(repeating: 7, count: 20) : nil) }
    }

    func testPhotoPiecesAndKey() {
        // The same key is checked in ContactPhotosTest.kt
        XCTAssertEqual(ContactBook.key(ContactEntry(name: "Ana", number: "1")), 1619240953)
        let pieces = ContactBook.photo(key: 1, image: Data([1, 2, 3, 4, 5]), linkLimit: 15)
        XCTAssertEqual(pieces, [[1, 0, 0, 0, 0, 2, 1, 2, 3], [1, 0, 0, 0, 1, 2, 4, 5]])
        XCTAssertEqual(ContactBook.photo(key: 1, image: nil, linkLimit: 512), [[1, 0, 0, 0, 0, 0]])
        XCTAssertEqual(ContactBook.photo(key: 1, image: Data(count: 100_000), linkLimit: 512), [[1, 0, 0, 0, 0, 0]])
    }

    private func tools(_ contacts: FakeContacts = FakeContacts()) throws -> (CompanionTools, UUID, () -> [ToolFrame]) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "book.\(UUID().uuidString)"))
        let tools = CompanionTools(store: ToolTrustStore(defaults: defaults), contacts: contacts, defaults: defaults)
        var sent: [ToolFrame] = []
        tools.send = { sent.append($0) }
        tools.linkLimit = { 20 }
        let peer = UUID()
        tools.receive(ToolFrame(op: 1, id: 5, payload: []), peer: peer)
        tools.confirmPendingPeer()
        return (tools, peer, { defer { sent = [] }; return sent })
    }

    func testDataIsSentOnlyWhenTheWatchAsksForIt() throws {
        let (tools, peer, sent) = try tools()
        XCTAssertFalse(sent().contains { $0.op == 22 })
        tools.setShareAll(true)
        let start = try XCTUnwrap(sent().last { $0.op == 22 })
        tools.receive(ToolFrame(op: 3, id: start.id, payload: [2]), peer: peer)
        XCTAssertEqual(sent().filter { $0.op == 23 }.map(\.id), [start.id])
        tools.receive(ToolFrame(op: 3, id: start.id, payload: [0]), peer: peer)
        XCTAssertEqual(tools.bookStatus, "1 number on the watch")
        XCTAssertTrue(sent().isEmpty)
    }

    func testLostTransferIsRetriedAndThenGivesUp() throws {
        let (tools, peer, sent) = try tools()
        tools.bookTimeout = { _ in 0.05 }
        tools.setShareAll(true)
        let first = try XCTUnwrap(sent().last { $0.op == 22 })
        tools.receive(ToolFrame(op: 3, id: first.id, payload: [2]), peer: peer)
        XCTAssertFalse(sent().isEmpty)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4)) // the watch never answers again
        let retries = sent().filter { $0.op == 22 }
        XCTAssertEqual(retries.count, 2)
        XCTAssertFalse(retries.contains { $0.id == first.id })
        XCTAssertEqual(tools.bookStatus, "The watch did not take the contacts. Turn this off and on to retry.")
    }

    func testTheWatchSetsThePaceAndLostPiecesAreSentAgain() throws {
        let entries = (0..<40).map { ContactEntry(name: "Persona \($0)", number: "\($0)") }
        let (tools, peer, sent) = try tools(FakeContacts(entries: entries))
        tools.setShareAll(true)
        let id = try XCTUnwrap(sent().last { $0.op == 22 }).id
        func pieces() -> [Int] { sent().filter { $0.op == 23 }.map { Int($0.payload[0]) | Int($0.payload[1]) << 8 } }
        tools.receive(ToolFrame(op: 3, id: id, payload: [2]), peer: peer)
        XCTAssertEqual(pieces(), Array(0..<16))
        tools.receive(ToolFrame(op: 25, id: id, payload: [16, 0]), peer: peer)
        XCTAssertEqual(pieces(), Array(16..<32))
        tools.receive(ToolFrame(op: 25, id: id, payload: [20, 0]), peer: peer)
        XCTAssertEqual(pieces(), Array(20..<32))
        tools.receive(ToolFrame(op: 25, id: id &+ 1, payload: [0, 0]), peer: peer)
        tools.receive(ToolFrame(op: 25, id: id, payload: [0xff, 0xff]), peer: peer)
        XCTAssertEqual(pieces(), [])
    }

    func testWatchTemperatureNeedsTrustAndSensibleValues() throws {
        let (tools, peer, _) = try tools()
        tools.receive(ToolFrame(op: 26, id: 1, payload: [0x3A, 0x01]), peer: UUID())
        XCTAssertNil(tools.watchTemperature)
        tools.receive(ToolFrame(op: 26, id: 1, payload: [0x3A, 0x01]), peer: peer)
        XCTAssertEqual(tools.watchTemperature, 31.4)
        tools.receive(ToolFrame(op: 26, id: 2, payload: [0xFF, 0x7F]), peer: peer)
        XCTAssertEqual(tools.watchTemperature, 31.4)
    }

    func testRejectedTransferIsRetriedAtOnce() throws {
        let (tools, peer, sent) = try tools()
        tools.setShareAll(true)
        let first = try XCTUnwrap(sent().last { $0.op == 22 })
        tools.receive(ToolFrame(op: 3, id: first.id, payload: [3]), peer: peer)
        let second = try XCTUnwrap(sent().last { $0.op == 22 })
        XCTAssertNotEqual(first.id, second.id)
        tools.receive(ToolFrame(op: 3, id: second.id, payload: [0]), peer: peer)
        XCTAssertEqual(tools.bookStatus, "1 number on the watch")
    }

    func testTurningItOffClearsTheWatch() throws {
        let (tools, _, sent) = try tools()
        tools.setShareAll(true)
        _ = sent()
        tools.setShareAll(false)
        XCTAssertTrue(sent().contains { $0.op == 10 })
        XCTAssertFalse(tools.shareAll)
    }

    func testDeniedAccessSharesNothing() throws {
        let (tools, _, sent) = try tools(FakeContacts(hasAccess: false))
        tools.setShareAll(true)
        XCTAssertFalse(tools.shareAll)
        XCTAssertFalse(sent().contains { $0.op == 22 })
    }

    // MARK: - Sleep without stages

    func testSleepStageValues() {
        XCTAssertEqual((0...6).map { HealthKitWriter.sleepValue(for: $0) },
                       [.awake, .asleepCore, .asleepDeep, .asleepREM, .inBed, .asleepUnspecified, nil])
    }

    // MARK: - Replies

    func testReplyDecoding() {
        XCTAssertEqual(MessageReply("\u{1}wa\u{1}Ana | T\u{1}Ya voy"), MessageReply(app: .whatsApp, sender: "Ana | T", text: "Ya voy"))
        for bad in ["Ana|hola", "\u{1}xx\u{1}Ana\u{1}hola", "\u{1}wa\u{1}Ana\u{1} ", "\u{1}wa\u{1}Ana", "\u{1}wa\u{1}a\u{1}b\u{1}c"] {
            XCTAssertNil(MessageReply(bad), bad)
        }
        XCTAssertFalse(MessageReply.isReply("Ana|hola"))
    }

    func testReplyOpensTheRightChat() {
        let whatsApp = MessageReply(app: .whatsApp, sender: "Ana", text: "a&b=ñ")
        XCTAssertEqual(whatsApp.url(numbers: ["300 123 4567"], region: "CO")?.absoluteString, "whatsapp://send?phone=573001234567&text=a%26b%3D%C3%B1")
        XCTAssertEqual(whatsApp.url(numbers: ["+1 (555) 010-0000"], region: "CO")?.absoluteString.contains("phone=15550100000&"), true)
        let sms = MessageReply(app: .messages, sender: "+57 300 000 0001", text: "ok")
        XCTAssertEqual(sms.url(numbers: [], region: nil)?.absoluteString, "sms:+573000000001&body=ok")
    }

    func testDoubtfulRecipientIsNeverGuessed() {
        let whatsApp = MessageReply(app: .whatsApp, sender: "Ana", text: "ok")
        for (numbers, region) in [([], "CO"), (["1", "2"], "CO"), (["300 123 4567"], "US"), (["601 555 0000"], "CO")] as [([String], String)] {
            XCTAssertEqual(whatsApp.url(numbers: numbers, region: region)?.absoluteString, "whatsapp://send?text=ok")
        }
        XCTAssertEqual(MessageReply(app: .messages, sender: "Familia 2024", text: "ok").url(numbers: [], region: nil)?.absoluteString, "sms:&body=ok")
    }
}
