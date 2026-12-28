import AVFAudio

/// Whether the sound of the iPhone goes to headphones. It only reads the current route: it does not start an
/// audio session, so other music goes on and the microphone stays off.
enum PhoneHeadphones {
    static var connected: Bool {
        contains(AVAudioSession.sharedInstance().currentRoute.outputs.map { ($0.portType, $0.portName) })
    }

    /// iOS does not say headphones from a Bluetooth speaker or a car: they count too.
    /// The watch is a hands-free device for calls, and it is not what we look for.
    static func contains(_ outputs: [(type: AVAudioSession.Port, name: String)]) -> Bool {
        outputs.contains { output in
            switch output.type {
            case .headphones, .bluetoothA2DP, .bluetoothLE: true
            case .bluetoothHFP: !output.name.localizedCaseInsensitiveContains("watch")
            default: false
            }
        }
    }
}
