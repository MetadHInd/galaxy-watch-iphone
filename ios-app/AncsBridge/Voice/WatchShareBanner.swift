import SwiftUI

/// A strip on top while something goes to the watch.
struct WatchShareBanner: View {
    let step: WatchShareStatus.Step?

    var body: some View {
        if let step {
            Label { text(step) } icon: { Image(systemName: icon(step)) }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
                .task(id: step) {
                    if case .sending = step { return }
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { WatchShareStatus.shared.step = nil }
                }
        }
    }

    private func text(_ step: WatchShareStatus.Step) -> Text {
        switch step {
        case .sending(let percent): Text("Sending to your watch: \(percent)%")
        case .done: Text("It is on your watch")
        case .noWatch: Text("Your watch is not connected")
        case .unreadable: Text("This file cannot go to the watch")
        case .failed: Text("It did not reach the watch. Try again.")
        }
    }

    private func icon(_ step: WatchShareStatus.Step) -> String {
        switch step {
        case .sending: "applewatch.radiowaves.left.and.right"
        case .done: "checkmark.circle.fill"
        default: "exclamationmark.triangle.fill"
        }
    }
}
