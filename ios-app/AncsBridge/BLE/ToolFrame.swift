import Foundation

struct ToolFrame: Equatable {
    let op: UInt8
    let id: UInt32
    let payload: [UInt8]

    var data: Data {
        var value = id.littleEndian
        return Data([1, op] + withUnsafeBytes(of: &value) { Array($0) } + payload)
    }

    static func decode(_ data: Data) -> Self? {
        guard data.count >= 6, data.first == 1 else { return nil }
        let bytes = Array(data)
        guard bytes.count <= ([23, 28, 29, 32, 33, 37, 40, 42, 43, 46].contains(bytes[1]) ? 512 : 20) else { return nil }
        let id = bytes[2..<6].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let payload = Array(bytes.dropFirst(6))
        guard id != 0 else { return nil }
        switch bytes[1] {
        case 1, 5, 6, 7, 8, 10, 20, 21, 34, 126: guard payload.isEmpty else { return nil }
        case 2: guard payload.count == 1, payload[0] <= 31 else { return nil }
        case 3: guard payload.count == 1, payload[0] <= 4 else { return nil }
        case 4: guard payload.count == 2, [0, 3, 10].contains(payload[0]), [1, 3].contains(payload[1]) else { return nil }
        case 9: guard (3...14).contains(payload.count), payload[0] < payload[1], payload[1] <= 16 else { return nil }
        case 16:
            guard payload.count == 3, payload[0] <= 31, (1...5).contains(payload[1]),
                  (1...payload[1]).contains(payload[2]) else { return nil }
        case 17: guard payload.count == 1, payload[0] <= 10 else { return nil }
        case 18: guard payload.count == 1, (1...5).contains(payload[0]) else { return nil }
        case 19: guard payload.count == 1, payload[0] <= 1 else { return nil }
        case 35: guard payload.count == 1 || payload.count == 6, payload[0] <= 4 else { return nil }
        case 22: guard payload.count == 8 else { return nil }
        case 23: guard payload.count >= 3 else { return nil }
        case 24: guard payload.count == 9, payload[0] <= 2 else { return nil }
        case 25, 26, 30: guard payload.count == 2 else { return nil }
        case 27: guard payload.count == 1, (1...2).contains(payload[0]) else { return nil }
        case 28, 29: guard !payload.isEmpty else { return nil }
        case 31, 36: guard payload.count == 4 else { return nil }
        case 38: guard payload.count == 3, payload[0] <= 2 else { return nil }
        case 39: guard payload.isEmpty || payload.count == 4 else { return nil }
        case 41: guard payload.isEmpty || (payload.count == 1 && payload[0] <= 1) else { return nil }
        case 42: guard payload.count >= 12 else { return nil }
        case 43, 46: guard payload.count >= 6 else { return nil }
        case 44: guard payload.count == 2 else { return nil }
        case 45: guard payload.count == 10, payload[1] <= 1 else { return nil }
        case 47: guard payload.count == 5 else { return nil }
        case 40: guard payload.count == Weather.detailsBytes else { return nil }
        case 33: guard payload.count >= 30 else { return nil }
        case 32, 37: guard payload.count >= 6 else { return nil }
        default: return nil
        }
        return Self(op: bytes[1], id: id, payload: payload)
    }
}

/// One encrypted subscription. Reserve each command before dispatch, even while
/// the camera is busy. Results refer to the phone's independent request IDs.
struct ToolSession {
    private var lastCommand: UInt32 = 0

    mutating func accept(_ frame: ToolFrame) -> Bool {
        if lastCommand == 0 {
            guard frame.op == 1 else { return false }
        } else {
            // Answers to the phone's own requests, and what the watch reads or asks to show: they reserve no command
            if [3, 25, 26, 27, 30, 31, 34, 35, 36, 38, 39, 41, 42, 43, 47].contains(frame.op) { return true }
            guard (4...8).contains(frame.op) || (18...21).contains(frame.op), frame.id > lastCommand else { return false }
        }
        lastCommand = frame.id
        return true
    }
}
