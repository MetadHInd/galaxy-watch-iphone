import Foundation

/// A reply recorded on the watch, whole.
struct VoiceNote: Equatable {
    let number: UInt8
    let app: MessageReply.App
    let sender: String
    let seconds: Int
    let audio: Data
}

/// Puts together the audio that the watch sends in order over B7. One at a time, in memory; every length is checked.
struct VoiceInbox {
    enum Step: Equatable { case more, done(VoiceNote), broken }

    static let maxBytes = 600 * 1024
    static let maxSeconds = 120

    private var number: UInt8 = 0
    private var app = MessageReply.App.whatsApp
    private var sender = ""
    private var seconds = 0
    private var size = 0
    private var checksum: UInt32 = 0
    private var audio: Data?

    /// `number u8, seconds u16, size u32, CRC32 u32, app SOH sender`. A new one takes the place of an unfinished one.
    mutating func start(_ payload: [UInt8]) -> Bool {
        audio = nil
        guard payload.count > 11, let who = String(bytes: payload[11...], encoding: .utf8) else { return false }
        let fields = who.split(separator: "\u{1}", omittingEmptySubsequences: false)
        let size = Int(Self.number(payload[3..<7])), seconds = Int(Self.number(payload[1..<3]))
        guard fields.count == 2, let app = MessageReply.App(rawValue: String(fields[0])),
              (1...Self.maxBytes).contains(size), seconds <= Self.maxSeconds else { return false }
        self.number = payload[0]
        self.app = app
        sender = String(fields[1])
        self.seconds = seconds
        self.size = size
        checksum = Self.number(payload[7..<11])
        audio = Data(capacity: size)
        return true
    }

    /// `number u8, offset u32, bytes`. Nil for a piece of something else.
    mutating func add(_ payload: [UInt8]) -> Step? {
        guard payload.count > 5, let have = audio, payload[0] == number else { return nil }
        let bytes = payload[5...]
        guard Int(Self.number(payload[1..<5])) == have.count, have.count + bytes.count <= size else {
            audio = nil
            return .broken
        }
        audio?.append(contentsOf: bytes)
        guard let whole = audio, whole.count == size else { return .more }
        audio = nil
        guard ContactBook.crc32(whole) == checksum else { return .broken }
        return .done(VoiceNote(number: number, app: app, sender: sender, seconds: seconds, audio: whole))
    }

    mutating func clear() { audio = nil }

    private static func number(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }
}
