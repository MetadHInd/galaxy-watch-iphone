import SwiftUI
import UIKit

// MARK: - Palette

/// One color for light mode and one for dark mode.
struct Tone: Equatable {
    let light: UInt32
    let dark: UInt32

    var color: Color {
        Color(uiColor: UIColor { [light, dark] in
            let hex = $0.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    func hex(dark isDark: Bool) -> UInt32 { isDark ? dark : light }
}

/// Every color of the app. Contrast is checked by a test.
enum Palette {
    /// Behind everything: warm ivory, or a deep violet night.
    static let page = Tone(light: 0xF4EEE3, dark: 0x17151F)
    /// Cards and rows, one step lighter than the page.
    static let card = Tone(light: 0xFDFAF4, dark: 0x24212E)
    /// Secondary text on the page or on a card.
    static let quiet = Tone(light: 0x655E6E, dark: 0xB5AFC0)
    /// Text and icons on the fill of any hue.
    static let onTint = Tone(light: 0x2A2433, dark: 0xFFFFFF)
    /// Main buttons, with white text.
    static let action = Tone(light: 0x345FB2, dark: 0x466FBD)
    /// Same, when the next step is ready.
    static let confirm = Tone(light: 0x267543, dark: 0x267543)
}

/// Softened colors: each hue keeps the same lightness as the others, so none shouts.
enum Hue: String, CaseIterable {
    case rose, coral, amber, olive, green, teal, sky, blue, indigo, violet, slate, sand

    /// Large areas, under `Palette.onTint`.
    var fillTone: Tone {
        switch self {
        case .rose: Tone(light: 0xFBAFBA, dark: 0x773A45)
        case .coral: Tone(light: 0xFBB39D, dark: 0x773E2C)
        case .amber: Tone(light: 0xEABF84, dark: 0x6B480C)
        case .olive: Tone(light: 0xC2D08C, dark: 0x4C5618)
        case .green: Tone(light: 0x9BD9AB, dark: 0x255D38)
        case .teal: Tone(light: 0x8BD8D0, dark: 0x085C57)
        case .sky: Tone(light: 0x8CD2F4, dark: 0x0D5773)
        case .blue: Tone(light: 0xA8C9FE, dark: 0x334F7E)
        case .indigo: Tone(light: 0xBFC1FE, dark: 0x4A497D)
        case .violet: Tone(light: 0xD8B8F5, dark: 0x5D4274)
        case .slate: Tone(light: 0xBEC8D9, dark: 0x48505E)
        case .sand: Tone(light: 0xD4C5B1, dark: 0x5A4E3E)
        }
    }

    /// Icons and text on the page or on a card.
    var accentTone: Tone {
        switch self {
        case .rose: Tone(light: 0x91394B, dark: 0xFBABB6)
        case .coral: Tone(light: 0x913E23, dark: 0xFAAF97)
        case .amber: Tone(light: 0x7A5103, dark: 0xE8BC7D)
        case .olive: Tone(light: 0x566207, dark: 0xBECD86)
        case .green: Tone(light: 0x0A6D37, dark: 0x95D6A6)
        case .teal: Tone(light: 0x076963, dark: 0x84D5CE)
        case .sky: Tone(light: 0x026485, dark: 0x84CFF4)
        case .blue: Tone(light: 0x30599D, dark: 0xA3C5FD)
        case .indigo: Tone(light: 0x534F9B, dark: 0xBBBDFE)
        case .violet: Tone(light: 0x6E458E, dark: 0xD5B4F4)
        case .slate: Tone(light: 0x505B70, dark: 0xBAC5D7)
        case .sand: Tone(light: 0x695840, dark: 0xD1C2AD)
        }
    }

    /// Watercolor, always thinned with transparency.
    var pigment: UInt32 {
        switch self {
        case .rose: 0xE66A82
        case .coral: 0xE7714C
        case .amber: 0xCB8903
        case .olive: 0x91A40F
        case .green: 0x38B366
        case .teal: 0x0EAFA6
        case .sky: 0x00A6DB
        case .blue: 0x5D97F7
        case .indigo: 0x8C89F4
        case .violet: 0xB37BE1
        case .slate: 0x8999B6
        case .sand: 0xAC9473
        }
    }

    var fill: Color { fillTone.color }
    var accent: Color { accentTone.color }
}

extension Color {
    static let page = Palette.page.color
    static let card = Palette.card.color
    static let quiet = Palette.quiet.color
    static let onTint = Palette.onTint.color
    static let action = Palette.action.color
    static let confirm = Palette.confirm.color
}

// MARK: - Screens

extension View {
    /// The page color behind a screen, also when it scrolls.
    func page() -> some View {
        scrollContentBackground(.hidden).background(Color.page)
    }
}

/// A list on the page color, with its rows on the card color.
struct PageList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        List { Group(content: content).listRowBackground(Color.card) }.page()
    }
}

/// The same for a form.
struct PageForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form { Group(content: content).listRowBackground(Color.card) }.page()
    }
}

// MARK: - Pieces every screen shares

/// A card: one shape, one surface and one shadow for all of them.
enum CardShape {
    static let radius = 22.0
    static let inside = 18.0
}

extension View {
    func homeCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(CardShape.inside)
            .cardSurface()
    }

    /// Only the paper of a card, for what brings its own spacing.
    func cardSurface() -> some View { modifier(CardSurface()) }
}

private struct CardSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous)
        content
            .background {
                // In the dark a shadow is not seen: a fine edge does its work
                shape.fill(Color.card)
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 10, y: 4)
                    .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.08 : 0.04)))
            }
    }
}

/// A symbol on a small dab of color.
struct IconBadge: View {
    let image: String
    let hue: Hue
    @ScaledMetric(relativeTo: .subheadline) private var side = 34.0

    var body: some View {
        Image(systemName: image).font(.subheadline.weight(.semibold)).foregroundStyle(Color.onTint)
            .frame(width: min(side, 52), height: min(side, 52))
            .background {
                let dab = DabShape(seed: UInt64(Hue.allCases.firstIndex(of: hue) ?? 0) + 200)
                dab.fill(hue.fill).overlay(dab.stroke(Color(hex: hue.pigment).opacity(0.7), lineWidth: 1))
            }
            .accessibilityHidden(true)
    }
}

/// The name of a group of cards.
struct SectionTitle: View {
    let text: LocalizedStringKey
    let hue: Hue
    init(_ text: LocalizedStringKey, hue: Hue = .violet) { (self.text, self.hue) = (text, hue) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            BrushStroke(hue: hue)
        }
    }
}

/// One line of a list: badge, name and, below, what it is for.
struct RowLabel: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    let image: String
    let hue: Hue

    var body: some View {
        HStack(spacing: 14) {
            IconBadge(image: image, hue: hue)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Color.quiet) }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// The top of a screen that explains something: a symbol on a watercolor stain.
struct PageEmblem: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    let image: String
    let hue: Hue

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                let seed = UInt64(Hue.allCases.firstIndex(of: hue) ?? 0) + 70
                BlotView(seed: seed + 20, pigment: hue.companion.pigment).frame(width: 74).offset(x: -66, y: 26)
                BlotView(seed: seed + 40, pigment: hue.companion.pigment).frame(width: 46).offset(x: 70, y: -36)
                BlotView(seed: seed, pigment: hue.pigment)
                Image(systemName: image).font(.system(size: 42, weight: .medium)).foregroundStyle(Color.primary)
            }
            .frame(width: 132, height: 132)
            .accessibilityHidden(true)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Light or dark

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "appearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var image: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Sets the choice on the whole window: sheets, alerts and full screens follow it too.
struct AppearanceSetter: UIViewRepresentable {
    let appearance: Appearance

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            if let window, window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.style = appearance.style
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.style = appearance.style }
}

/// System, Light or Dark. Placed in a menu on the home and in Settings.
struct AppearancePicker: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(Appearance.allCases) { Label($0.title, systemImage: $0.image).tag($0) }
        }
    }
}

struct AppearanceMenu: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some View {
        Menu { AppearancePicker() } label: { Label("Light or dark", systemImage: appearance.image) }
            .accessibilityValue(appearance.title)
    }
}
