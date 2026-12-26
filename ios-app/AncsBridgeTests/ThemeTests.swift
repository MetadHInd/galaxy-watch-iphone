import XCTest
@testable import AncsBridge

final class ThemeTests: XCTestCase {
    private func channels(_ hex: UInt32) -> [Double] { [16, 8, 0].map { Double(hex >> UInt32($0) & 0xFF) / 255 } }

    private func contrast(_ a: Tone, _ b: Tone, dark: Bool) -> Double {
        Wash.contrast(channels(a.hex(dark: dark)), channels(b.hex(dark: dark)))
    }

    func testTextReadsOnEveryColorInBothModes() {
        let white = Tone(light: 0xFFFFFF, dark: 0xFFFFFF), system = Tone(light: 0x000000, dark: 0xFFFFFF)
        for dark in [false, true] {
            for ground in [Palette.page, Palette.card] {
                XCTAssertGreaterThanOrEqual(contrast(system, ground, dark: dark), 7)
                XCTAssertGreaterThanOrEqual(contrast(Palette.quiet, ground, dark: dark), 4.5)
                for hue in Hue.allCases { XCTAssertGreaterThanOrEqual(contrast(hue.accentTone, ground, dark: dark), 4.5, hue.rawValue) }
            }
            for hue in Hue.allCases { XCTAssertGreaterThanOrEqual(contrast(Palette.onTint, hue.fillTone, dark: dark), 4.5, hue.rawValue) }
            for button in [Palette.action, Palette.confirm] { XCTAssertGreaterThanOrEqual(contrast(white, button, dark: dark), 4.5) }
        }
    }

    func testLightIsNotWhiteDarkIsNotBlackAndCardsAreLighter() {
        XCTAssertNotEqual(Palette.page.light, 0xFFFFFF)
        XCTAssertNotEqual(Palette.page.dark, 0x000000)
        for dark in [false, true] {
            for (card, page) in zip(channels(Palette.card.hex(dark: dark)), channels(Palette.page.hex(dark: dark))) {
                XCTAssertGreaterThan(card, page)
            }
        }
    }

    func testAppearanceChoices() {
        XCTAssertEqual(Appearance.allCases.map(\.style), [.unspecified, .light, .dark])
        XCTAssertNil(Appearance(rawValue: "sepia"))
    }
}
