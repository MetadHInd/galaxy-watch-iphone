import Combine
import Foundation
import UIKit

/// An audio or a picture on its way to the watch, cut into payloads for B7.
struct WatchShare: Equatable {
    enum Kind: UInt8 { case audio = 0, picture = 1 }

    static let maxBytes = 2 * 1024 * 1024
    /// Pieces sent before waiting for the watch: Android drops notifications that arrive in a flood.
    static let window = 16
    /// What the watch says instead of an offset when it does not want it.
    static let refused = UInt32.max

    let number: UInt8
    let kind: Kind
    let data: Data

    init?(number: UInt8, kind: Kind, data: Data) {
        guard (1...Self.maxBytes).contains(data.count) else { return nil }
        self.number = number
        self.kind = kind
        self.data = data
    }

    /// `number u8, kind u8, size u32, CRC32 u32`.
    var start: [UInt8] { [number, kind.rawValue] + Self.bytes(UInt32(data.count)) + Self.bytes(ContactBook.crc32(data)) }

    /// The next pieces, `number u8, offset u32, bytes`, from where the watch says it is.
    func pieces(from offset: Int, linkLimit: Int) -> [[UInt8]] {
        let most = min(linkLimit, 512) - 11
        guard most > 0, (0..<data.count).contains(offset) else { return [] }
        return stride(from: offset, to: min(data.count, offset + most * Self.window), by: most).map { (at: Int) -> [UInt8] in
            let from: Data.Index = data.startIndex + at, to: Data.Index = data.startIndex + min(at + most, data.count)
            var piece: [UInt8] = [number]
            piece.append(contentsOf: Self.bytes(UInt32(at)))
            piece.append(contentsOf: data[from..<to])
            return piece
        }
    }

    /// `number u8, offset u32` from the watch.
    static func request(_ payload: [UInt8]) -> (number: UInt8, offset: UInt32)? {
        guard payload.count == 5 else { return nil }
        return (payload[0], payload[1...].reversed().reduce(0) { $0 << 8 | UInt32($1) })
    }

    private static func bytes(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    /// The watch has 450 dots: a bigger picture would only take longer.
    static func picture(_ data: Data, side: CGFloat = 450) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, side / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true // A sticker has no background: on the watch it goes over black
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// What the user opened with WearBridge from another app, and how its sending goes. Main thread.
final class WatchShareStatus: ObservableObject {
    static let shared = WatchShareStatus()
    enum Step: Equatable { case sending(Int), done, noWatch, unreadable, failed }

    @Published var step: Step?
    var send: ((WatchShare.Kind, Data) -> Bool)?

    /// The copy that iOS leaves in the app's inbox is read and deleted at once.
    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size > 0, size <= 40 * 1024 * 1024, let data = try? Data(contentsOf: url) else { step = .unreadable; return }
        if let picture = WatchShare.picture(data) { start(.picture, picture) } else if data.count <= WatchShare.maxBytes { start(.audio, data) } else { step = .unreadable }
    }

    private func start(_ kind: WatchShare.Kind, _ data: Data) {
        step = send?(kind, data) == true ? .sending(0) : .noWatch
    }
}
