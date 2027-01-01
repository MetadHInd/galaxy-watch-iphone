import Foundation

struct ContactEntry: Equatable {
    let name: String
    let number: String
    /// Where to read the photo, when there is one. Never sent.
    var photoID: String?
}

/// Wire format of the whole address book (B7 opcodes 22 and 23). Pure.
enum ContactBook {
    static let maxBytes = 512 * 1024
    static let maxContacts = 5_000
    static let maxFrame = 512
    /// Pieces sent before waiting for the watch: Android drops notifications that arrive in a flood.
    static let window = 16

    /// One line per number, sorted so an unchanged book always gives the same bytes.
    static func encode(_ entries: [ContactEntry]) -> Data {
        var seen = Set<String>()
        var data = Data()
        var count = 0
        let clean = entries.map { ContactEntry(name: tidy($0.name), number: tidy($0.number)) }
            .filter { !$0.name.isEmpty && !$0.number.isEmpty }
            .sorted { ($0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), $0.name, $0.number)
                < ($1.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), $1.name, $1.number) }
        for entry in clean {
            let line = "\(entry.name)\0\(entry.number)\n"
            guard seen.insert(line).inserted else { continue }
            guard count < maxContacts, data.count + line.utf8.count <= maxBytes else { break }
            data.append(contentsOf: line.utf8)
            count += 1
        }
        return data
    }

    private static func tidy(_ value: String) -> String {
        String(value.unicodeScalars.map { $0.value < 32 || $0.value == 127 ? " " : Character($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How the watch names a line of the book when it asks for its photo.
    static func key(_ entry: ContactEntry) -> UInt32 { crc32(Data("\(tidy(entry.name))\0\(tidy(entry.number))".utf8)) }

    static let maxPhotoPieces = 16

    /// PHOTO payloads: key, piece, count and bytes. One with count 0 when there is no photo or it does not fit.
    static func photo(key: UInt32, image: Data?, linkLimit: Int, most: Int = maxPhotoPieces) -> [[UInt8]] {
        let size = min(linkLimit, maxFrame) - 12
        let bytes = Array(image ?? Data())
        guard size > 0, !bytes.isEmpty, bytes.count <= size * most else { return [littleEndian(key) + [0, 0]] }
        let count = (bytes.count + size - 1) / size
        return (0..<count).map { (index: Int) -> [UInt8] in
            let part = bytes[(index * size)..<min((index + 1) * size, bytes.count)]
            var piece: [UInt8] = littleEndian(key)
            piece.append(UInt8(index))
            piece.append(UInt8(count))
            piece.append(contentsOf: part)
            return piece
        }
    }

    static func start(id: UInt32, data: Data) -> ToolFrame {
        ToolFrame(op: ToolOp.bookStart.rawValue, id: id, payload: littleEndian(crc32(data)) + littleEndian(UInt32(data.count)))
    }

    /// Nil when the link is too small for the sequence numbers to cover the book.
    static func pieces(id: UInt32, data: Data, linkLimit: Int) -> [ToolFrame]? {
        let size = min(linkLimit, maxFrame) - 8 // frame header and sequence number
        guard size > 0 else { return nil }
        let bytes = Array(data)
        let count = (bytes.count + size - 1) / size
        guard count <= Int(UInt16.max) else { return nil }
        return (0..<count).map { index in
            let part = bytes[(index * size)..<min((index + 1) * size, bytes.count)]
            return ToolFrame(op: ToolOp.bookData.rawValue, id: id,
                             payload: [UInt8(index & 0xff), UInt8(index >> 8)] + part)
        }
    }

    /// The pieces to send when the watch asks from `next` on: up to the end of that window.
    static func window(from next: Int, count: Int) -> Range<Int>? {
        guard next >= 0, next < count else { return nil }
        return next..<min((next / window + 1) * window, count)
    }

    private static func littleEndian(_ value: UInt32) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// Same CRC-32 as java.util.zip on the watch.
    static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { value, _ in value & 1 == 1 ? value >> 1 ^ 0xEDB8_8320 : value >> 1 }
        }
    }
}
