import Foundation

/// Validates a quick reply write (B3). Pure: PeripheralManager maps rejections to ATT errors.
enum QuickReplyWrite {
    enum Rejection: Error, Equatable {
        case multipleRequests, offset, length, encoding
    }

    /// Longest value an ATT attribute can hold.
    static let maxBytes = 512

    static func decode(requestCount: Int, offset: Int, value: Data?) -> Result<String, Rejection> {
        guard requestCount == 1 else { return .failure(.multipleRequests) }
        guard offset == 0 else { return .failure(.offset) }
        guard let value, !value.isEmpty, value.count <= maxBytes else { return .failure(.length) }
        guard let payload = String(data: value, encoding: .utf8) else { return .failure(.encoding) }
        guard !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.length) }
        return .success(payload)
    }
}

/// Whether a reply can get to the user. With the app closed it needs a visible notification: without one the
/// watch would say "ready" and nothing would ever show on the iPhone.
enum QuickReplyReach {
    static func reaches(appActive: Bool, allowed: Bool, banner: Bool, list: Bool, lockScreen: Bool) -> Bool {
        appActive || (allowed && (banner || list || lockScreen))
    }
}

/// Replies waiting for a tap on their notification. Kept in memory only: iOS stores
/// notifications on disk, so they carry an identifier and never the name or text.
struct PendingQuickReplies {
    static let limit = 5
    private var replies: [(id: String, payload: String)] = []

    /// Returns the ID of the oldest reply when it had to be dropped to make room.
    mutating func add(_ payload: String, id: String) -> String? {
        replies.append((id, payload))
        return replies.count > Self.limit ? replies.removeFirst().id : nil
    }

    /// Removes and returns the reply. Nil when already used, dropped, or lost in a restart.
    mutating func take(_ id: String) -> String? {
        guard let index = replies.firstIndex(where: { $0.id == id }) else { return nil }
        return replies.remove(at: index).payload
    }
}
