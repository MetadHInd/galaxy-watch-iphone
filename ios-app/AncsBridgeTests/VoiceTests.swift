import XCTest
@testable import AncsBridge

final class VoiceTests: XCTestCase {
    private func little(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    private func start(_ audio: Data, number: UInt8 = 3, seconds: Int = 12, who: String = "wa\u{1}Mamá", crc: UInt32? = nil, size: Int? = nil) -> [UInt8] {
        [number] + little(seconds, 2) + little(size ?? audio.count, 4) + little(Int(crc ?? ContactBook.crc32(audio)), 4) + Array(who.utf8)
    }

    private func piece(_ audio: Data, _ at: Int, _ count: Int, number: UInt8 = 3) -> [UInt8] {
        [number] + little(at, 4) + [UInt8](audio[at..<min(at + count, audio.count)])
    }

    private let audio = Data((0..<1_300).map { UInt8(truncatingIfNeeded: $0 * 7) })

    func testARecordedReplyArrivesWhole() {
        var inbox = VoiceInbox()
        XCTAssertTrue(inbox.start(start(audio)))
        XCTAssertEqual(inbox.add(piece(audio, 0, 500)), .more)
        XCTAssertEqual(inbox.add(piece(audio, 500, 500)), .more)
        XCTAssertEqual(inbox.add(piece(audio, 1_000, 500)), .done(VoiceNote(number: 3, app: .whatsApp, sender: "Mamá", seconds: 12, audio: audio)))
        XCTAssertNil(inbox.add(piece(audio, 0, 500)), "it is over")
    }

    func testALostRepeatedOrLongPieceBreaksIt() {
        for bad in [piece(audio, 1_000, 300), piece(audio, 0, 500), [3] + little(500, 4) + [UInt8](repeating: 1, count: 900)] {
            var inbox = VoiceInbox()
            XCTAssertTrue(inbox.start(start(audio)))
            XCTAssertEqual(inbox.add(piece(audio, 0, 500)), .more)
            XCTAssertEqual(inbox.add(bad), .broken)
            XCTAssertNil(inbox.add(piece(audio, 500, 500)))
        }
    }

    func testAWrongChecksumIsBroken() {
        var inbox = VoiceInbox()
        XCTAssertTrue(inbox.start(start(audio, crc: 1)))
        XCTAssertEqual(inbox.add(piece(audio, 0, 1_300)), .broken)
    }

    func testBadStartsAreRefused() {
        var inbox = VoiceInbox()
        XCTAssertFalse(inbox.start([]))
        XCTAssertFalse(inbox.start([UInt8](repeating: 1, count: 11)))
        XCTAssertFalse(inbox.start(start(audio, who: "xx\u{1}Ana")))
        XCTAssertFalse(inbox.start(start(audio, who: "wa")))
        XCTAssertFalse(inbox.start(start(audio, size: 0)))
        XCTAssertFalse(inbox.start(start(audio, size: VoiceInbox.maxBytes + 1)))
        XCTAssertFalse(inbox.start(start(audio, seconds: 121)))
        XCTAssertNil(inbox.add(piece(audio, 0, 500)))
    }

    func testWhatGoesToTheWatchIsCutInWindows() throws {
        let data = Data((0..<20_000).map { UInt8(truncatingIfNeeded: $0) })
        let share = try XCTUnwrap(WatchShare(number: 9, kind: .audio, data: data))
        XCTAssertEqual(share.start.count, 10)
        var rebuilt = Data()
        while rebuilt.count < data.count {
            let pieces = share.pieces(from: rebuilt.count, linkLimit: 182)
            XCTAssertLessThanOrEqual(pieces.count, WatchShare.window)
            for piece in pieces {
                XCTAssertNotNil(ToolFrame.decode(ToolFrame(op: ToolOp.shareData.rawValue, id: 1, payload: piece).data))
                XCTAssertEqual(Array(piece[1..<5]), little(rebuilt.count, 4))
                rebuilt.append(contentsOf: piece[5...])
            }
        }
        XCTAssertEqual(rebuilt, data)
        XCTAssertTrue(share.pieces(from: data.count, linkLimit: 182).isEmpty)
        XCTAssertTrue(share.pieces(from: 0, linkLimit: 11).isEmpty)
        XCTAssertNil(WatchShare(number: 1, kind: .audio, data: Data()))
        XCTAssertNil(WatchShare(number: 1, kind: .audio, data: Data(count: WatchShare.maxBytes + 1)))
    }

    func testAPictureFitsTheWatch() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 1_600, height: 800), format: format).pngData { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 1_600, height: 800)) }
        let small = try XCTUnwrap(WatchShare.picture(big).flatMap(UIImage.init))
        XCTAssertEqual(small.size, CGSize(width: 450, height: 225))
        XCTAssertNil(WatchShare.picture(audio))
    }

    func testRepliesAreKeptUntilSharedOrOld() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let outbox = VoiceOutbox(folder: folder)
        let ready = try XCTUnwrap(outbox.store(audio))
        XCTAssertEqual(try Data(contentsOf: ready.file), audio)
        XCTAssertEqual(outbox.find(ready.id), ready)
        XCTAssertNil(outbox.find("../" + ready.id))
        outbox.removeOld()
        XCTAssertNotNil(outbox.find(ready.id))
        outbox.removeOld(before: Date(timeIntervalSinceNow: 60))
        XCTAssertNil(outbox.find(ready.id))
    }
}
