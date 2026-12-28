import SwiftUI
import UIKit
import os.log

/// A reply recorded on the watch, ready to be shared.
struct ReadyVoice: Identifiable, Equatable {
    let id: String
    let file: URL
}

/// Keeps the recorded replies until they are shared. They live in the temporary folder, encrypted by iOS, under a
/// random name: who they are for is never written. Sent or a day old, they are deleted. Main thread.
final class VoiceOutbox: ObservableObject {
    static let shared = VoiceOutbox()

    /// The one on the share sheet.
    @Published var open: ReadyVoice?

    private let folder: URL
    private let logger = Logger(subsystem: "com.wearos.ancsbridge", category: "Voice")

    init(folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("voice", isDirectory: true)) {
        self.folder = folder
    }

    func store(_ audio: Data) -> ReadyVoice? {
        let id = UUID().uuidString
        let ready = ReadyVoice(id: id, file: file(id))
        do {
            try FileManager.default.createDirectory(at: ready.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Written with the iPhone locked, read after unlocking it
            try audio.write(to: ready.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return ready
        } catch {
            logger.error("A voice reply could not be kept")
            return nil
        }
    }

    /// The reply of a tapped alert, also after the app was closed.
    func find(_ id: String) -> ReadyVoice? {
        guard UUID(uuidString: id) != nil, FileManager.default.fileExists(atPath: file(id).path) else { return nil }
        return ReadyVoice(id: id, file: file(id))
    }

    func remove(_ id: String) {
        guard UUID(uuidString: id) != nil else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id, isDirectory: true))
    }

    func removeOld(before date: Date = Date(timeIntervalSinceNow: -86_400)) {
        let kept = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for item in kept where ((try? item.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) < date {
            remove(item.lastPathComponent)
        }
    }

    private func file(_ id: String) -> URL {
        folder.appendingPathComponent(id, isDirectory: true).appendingPathComponent("Audio.m4a")
    }
}

/// The system's share sheet, with WhatsApp in it.
struct VoiceShareSheet: UIViewControllerRepresentable {
    let voice: ReadyVoice

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [voice.file], applicationActivities: nil)
        let id = voice.id
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            if completed { VoiceOutbox.shared.remove(id) }
            VoiceOutbox.shared.open = nil
        }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
