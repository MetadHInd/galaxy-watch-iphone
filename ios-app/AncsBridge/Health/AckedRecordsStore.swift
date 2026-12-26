import Foundation
import os.log

/// Persisted per-ID dedupe state for the health bridge.
///
/// Record IDs are Room autoincrement values on the watch: unique per app
/// install, but NOT a safe high-water mark across failures. A batch can save
/// IDs 100 and 102 while 101 is denied, so this store records every saved ID
/// individually, keyed by the HELLO install nonce. IndexSet stores consecutive
/// Room IDs as ranges, preserving gaps without rewriting every ID on each ACK.
///
/// The legacy `health-ack-watermarks.json` file is intentionally NOT read: a
/// watermark cannot prove which IDs were saved, so it is not trusted.
///
/// A file that exists but cannot be read (the iPhone has not been unlocked since
/// it restarted) is not an empty store: nothing is recorded until it can be read.
final class AckedRecordsStore {

    private let logger = Logger(subsystem: "com.wearos.ancsbridge", category: "AckedRecordsStore")
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.wearos.ancsbridge.acked-records")
    /// Nil while the file cannot be read. Every use tries again.
    private var savedIds: [UInt32: IndexSet]?

    private static let fileName = "health-saved-record-ids.json"
    private static let damagedFileName = "health-saved-record-ids.damaged.json"

    init(directory: URL? = nil) {
        let dir = directory ?? AckedRecordsStore.defaultDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent(AckedRecordsStore.fileName)
        savedIds = AckedRecordsStore.load(from: fileURL)
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("WatchBridge", isDirectory: true)
    }

    /// False while the saved IDs cannot be read. Nothing can be deduped or ACKed then.
    var isAvailable: Bool {
        queue.sync { loadedIds() != nil }
    }

    /// Caller is on `queue`.
    private func loadedIds() -> [UInt32: IndexSet]? {
        if savedIds == nil { savedIds = AckedRecordsStore.load(from: fileURL) }
        return savedIds
    }

    /// True when `id` was already saved (or acked) for this install nonce.
    func contains(_ id: Int64, for nonce: UInt32) -> Bool {
        guard id > 0, id < Int64.max else { return false }
        return queue.sync { loadedIds()?[nonce]?.contains(Int(id)) ?? false }
    }

    /// Persists `ids` atomically for this install nonce. Must succeed BEFORE the
    /// caller sends any ACK for these IDs. Returns false (and changes nothing)
    /// when the write fails, so the caller must not ACK.
    @discardableResult
    func record(_ ids: [Int64], for nonce: UInt32) -> Bool {
        queue.sync {
            guard ids.allSatisfy({ $0 > 0 && $0 < Int64.max }) else { return false }
            guard var next = loadedIds() else {
                logger.error("Saved record IDs cannot be read yet")
                return false
            }
            let additions = IndexSet(ids.map(Int.init))
            guard !additions.isSubset(of: next[nonce] ?? []) else { return true }
            next[nonce, default: []].formUnion(additions)
            do {
                let data = try JSONEncoder().encode(next)
                try data.write(to: fileURL, options: .atomic)
                savedIds = next
                return true
            } catch {
                logger.error("Failed to persist saved record IDs: \((error as NSError).code)")
                return false
            }
        }
    }

    /// Nil when the file exists but cannot be read now. A missing file is an empty store.
    private static func load(from url: URL) -> [UInt32: IndexSet]? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        } catch {
            return nil
        }
        let decoder = JSONDecoder()
        if let current = try? decoder.decode([UInt32: IndexSet].self, from: data) { return current }
        // Earlier exact-ID builds stored arrays. Only explicitly listed IDs can
        // be recovered; never infer success from an old scalar watermark.
        guard let arrays = try? decoder.decode([String: [Int64]].self, from: data) else {
            // Damaged for good. Keep a copy and start again, or sync would stop forever;
            // HealthKit sync identifiers still prevent duplicates.
            let copy = url.deletingLastPathComponent().appendingPathComponent(damagedFileName)
            do { try data.write(to: copy, options: .atomic) } catch { return nil }
            return [:]
        }
        var converted: [UInt32: IndexSet] = [:]
        for (key, ids) in arrays {
            guard let nonce = UInt32(key) else { continue }
            converted[nonce] = IndexSet(ids.filter { $0 > 0 && $0 < Int64.max }.map(Int.init))
        }
        // If replacement fails, the original file still contains these exact IDs.
        try? JSONEncoder().encode(converted).write(to: url, options: .atomic)
        return converted
    }
}
