import simd
import XCTest
@testable import AncsBridge

final class WatchHeroTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private let nonce: UInt32 = 7
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// 15:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86_400) + 15 * 3600)

    private func figure(_ kind: WatchFigure.Kind, _ readings: WatchReadings) -> WatchFigure {
        WatchFigure(kind, readings, now: now, locale: locale, calendar: calendar)
    }

    private func sample(_ id: Int, _ metric: HistoryMetric, hoursAgo start: Double, to end: Double, _ value: Double, nonce: UInt32 = 7) -> HistorySample {
        HistorySample(syncID: "watch-bridge-\(nonce)-\(id)", metric: metric, start: now.addingTimeInterval(-start * 3600),
                      end: now.addingTimeInterval(-end * 3600), value: value)
    }

    // MARK: Figures

    func testFiguresAreWrittenForPeople() {
        XCTAssertEqual(WatchFigure.text(.steps, 12_345, locale), "12,345")
        XCTAssertEqual(WatchFigure.text(.steps, 0, locale), "0")
        XCTAssertEqual(WatchFigure.text(.heartRate, 71.6, locale), "72 bpm")
        XCTAssertEqual(WatchFigure.text(.sleep, 7.25, locale), "7 h 15 min")
        XCTAssertEqual(WatchFigure.text(.sleep, 0.5, locale), "30 min")
        XCTAssertEqual(WatchFigure.text(.distance, 1_254, locale), "1.25 km")
        XCTAssertEqual(WatchFigure.text(.battery, 84, locale), "84%")
        XCTAssertEqual(WatchFigure.text(.temperature, 31.24, locale), "31.2 °C")
    }

    private func values(_ readings: WatchReadings) -> [String] {
        let all = WatchFigure.all(readings, now: now, locale: locale, calendar: calendar)
        XCTAssertEqual(all.map(\.kind), WatchFigure.Kind.allCases)
        XCTAssertTrue(all.allSatisfy { !$0.known && !$0.detail.isEmpty && $0.spoken.hasSuffix($0.detail) })
        return all.map(\.value)
    }

    /// Order: steps, heart rate, sleep, distance, battery, watch temperature.
    func testNothingMeasuredIsAZeroAndOnlyWhenItWasRead() {
        XCTAssertEqual(values(.init(hasWatch: true, health: .ready)), ["0", "0 bpm", "0 min", "0.00 km", "…", "…"])
        XCTAssertEqual(values(.init(hasWatch: true)), Array(repeating: "…", count: 6))
        XCTAssertEqual(values(.init(hasWatch: true, health: .failed)), ["–", "–", "–", "–", "…", "…"])
        XCTAssertEqual(values(.init(hasWatch: true, health: .ready, unreadable: [.sleep])), ["0", "0 bpm", "–", "0.00 km", "…", "…"])
        XCTAssertEqual(values(.init()), Array(repeating: "–", count: 6))
    }

    func testMissingValuesSayWhyAndWhatToDo() {
        XCTAssertEqual(figure(.steps, .init()).detail, "Pair your watch to see this.")
        XCTAssertEqual(figure(.steps, .init(hasWatch: true)).detail, "Reading Apple Health…")
        XCTAssertTrue(figure(.sleep, .init(hasWatch: true, health: .failed)).detail.contains("Unlock"))
        XCTAssertTrue(figure(.distance, .init(hasWatch: true, health: .ready, unreadable: [.meters])).detail.contains("permission"))
        for kind in [WatchFigure.Kind.steps, .distance, .heartRate] {
            let detail = figure(kind, .init(hasWatch: true, health: .ready)).detail
            XCTAssertTrue(detail.contains("Nothing measured") && detail.contains("Wear the watch"), detail)
        }
        XCTAssertTrue(figure(.sleep, .init(hasWatch: true, health: .ready)).detail.contains("to bed"))
        for kind in [WatchFigure.Kind.battery, .temperature] {
            XCTAssertTrue(figure(kind, .init(hasWatch: true, health: .failed)).detail.contains("On its way"))
        }
    }

    func testTemperatureIsNeverPresentedAsTheBody() {
        let shown = figure(.temperature, .init(hasWatch: true, temperature: .init(value: 30)))
        XCTAssertEqual(shown.kind.title, "Watch temp")
        XCTAssertTrue(shown.detail.contains("not your body temperature"))
    }

    func testTimeToAFullBattery() {
        let charge = WatchCharge([1, 72, 0], at: now)
        XCTAssertEqual(charge?.text(now: now), "Full in 1 h 12 min")
        XCTAssertEqual(charge?.text(now: now.addingTimeInterval(1_800)), "Full in 42 min", "it counts down by itself")
        XCTAssertEqual(charge?.text(now: now.addingTimeInterval(90_000)), "Full in 1 min")
        XCTAssertEqual(WatchCharge([1, 0xFF, 0xFF], at: now)?.text(now: now), "Charging")
        XCTAssertEqual(WatchCharge([2, 0xFF, 0xFF], at: now)?.text(now: now), "Fully charged")
        XCTAssertNil(WatchCharge([0, 0xFF, 0xFF], at: now)?.text(now: now))
        XCTAssertNil(WatchCharge([3, 0, 0], at: now))
        let shown = figure(.battery, .init(hasWatch: true, battery: .init(value: 38, at: now), charge: charge))
        XCTAssertEqual([shown.value, shown.title], ["38%", "Full in 1 h 12 min"])
        XCTAssertEqual(figure(.battery, .init(hasWatch: true, battery: .init(value: 38, at: now))).title, "Battery")
    }

    func testOldBatterySaysSo() {
        let fresh = WatchReadings(hasWatch: true, battery: .init(value: 80, at: now.addingTimeInterval(-60)))
        let old = WatchReadings(hasWatch: true, battery: .init(value: 80, at: now.addingTimeInterval(-3600)))
        XCTAssertFalse(figure(.battery, fresh).detail.contains("may have changed"))
        XCTAssertTrue(figure(.battery, old).detail.contains("may have changed"))
    }

    func testTodayComesFromThisWatchAndThisDayOnly() {
        var readings = WatchReadings(hasWatch: true)
        readings.fill(from: HistoryResult(samples: [
            sample(1, .steps, hoursAgo: 3, to: 2, 400), sample(2, .steps, hoursAgo: 2, to: 1, 100),
            sample(3, .steps, hoursAgo: 20, to: 19, 9_000), sample(4, .steps, hoursAgo: 1, to: 0.5, 5_000, nonce: 8),
            sample(5, .sleep, hoursAgo: 17, to: 8, 0),
            sample(6, .heartRate, hoursAgo: 5, to: 5, 60), sample(7, .heartRate, hoursAgo: 4, to: 4, 75)
        ], unavailable: [.meters]), nonce: nonce, now: now, calendar: calendar)
        XCTAssertEqual(readings.steps, .init(value: 500, at: now.addingTimeInterval(-3600)))
        XCTAssertEqual(try XCTUnwrap(readings.sleep).value, 7, accuracy: 0.001) // from midnight, not from 22:00
        XCTAssertEqual(readings.heartRate, .init(value: 75, at: now.addingTimeInterval(-4 * 3600)))
        XCTAssertNil(readings.meters)
        XCTAssertEqual(readings.unreadable, [.meters])
        XCTAssertEqual(readings.health, .ready)
    }

    // MARK: Watercolor

    func testBlotsStayInsideTheirFrameAndCoverTheText() {
        for seed in UInt64(0)..<200 {
            let blot = Blot(seed: seed)
            XCTAssertEqual(blot.layers.count, Blot.washes)
            for point in blot.layers.joined() {
                let radius = hypot(point.x - 0.5, point.y - 0.5)
                XCTAssertLessThanOrEqual(radius + 2 * Blot.bleed, 0.5 + 1e-9)
                XCTAssertGreaterThan(radius, Blot.core)
            }
            for drop in blot.drops + blot.grain {
                XCTAssertTrue((drop.radius...(1 - drop.radius)).contains(drop.center.x))
                XCTAssertTrue((drop.radius...(1 - drop.radius)).contains(drop.center.y))
            }
        }
    }

    func testSameSeedSameStain() {
        XCTAssertEqual(Blot(seed: 5), Blot(seed: 5))
        XCTAssertNotEqual(Blot(seed: 5), Blot(seed: 6))
        XCTAssertNotEqual(Blot(seed: 5).layers[0], Blot(seed: 5).layers[1])
    }

    func testTextReadsOnEveryStain() {
        for hue in Hue.allCases {
            XCTAssertGreaterThanOrEqual(Wash.contrast(Wash.deepest(hue.pigment, dark: false), [0, 0, 0]), 4.5, hue.rawValue)
            XCTAssertGreaterThanOrEqual(Wash.contrast(Wash.deepest(hue.pigment, dark: true), [1, 1, 1]), 4.5, hue.rawValue)
        }
    }

    func testTextReadsOnEveryTilePainting() {
        for dark in [false, true] {
            let text = Wash.channels(Palette.onTint.hex(dark: dark))
            for hue in Hue.allCases {
                for motif in Motif.allCases where motif.subject == nil || hue == .sky {
                    XCTAssertGreaterThanOrEqual(Wash.contrast(SceneView.worst(hue, motif, dark: dark), text), 4.5, "\(hue) \(motif) \(dark)")
                }
                let dry = Wash.mix(Wash.channels(hue.fillTone.hex(dark: dark)), Wash.channels(dark ? Palette.page.dark : 0xFFFFFF), SceneView.dry(dark: dark))
                XCTAssertGreaterThanOrEqual(Wash.contrast(dry, text), 4.5, "\(hue) \(dark)")
            }
        }
    }

    func testTextReadsOnEverySky() {
        for dark in [false, true] {
            for sky in DaySky.allCases {
                for hue in [sky.hues.high, sky.hues.low, sky.hues.hills] {
                    let ground = Wash.mix(Wash.channels(Palette.page.hex(dark: dark)), Wash.channels(hue.pigment), DaySky.strength(dark: dark))
                    XCTAssertGreaterThanOrEqual(Wash.contrast(ground, Wash.channels(Palette.quiet.hex(dark: dark))), 4.5, "\(sky) \(hue) \(dark)")
                }
            }
        }
    }

    func testTheSkyFollowsTheHour() {
        XCTAssertEqual([6, 12, 18, 23, 2].map(DaySky.init(hour:)), [.dawn, .day, .dusk, .night, .night])
    }

    func testEveryPaintingHasSomethingAndStaysNearItsSquare() {
        for motif in Motif.allCases {
            let art = motif.drawing
            XCTAssertFalse(art.lines.isEmpty && art.shapes.isEmpty, "\(motif)")
            XCTAssertFalse(art.accents.isEmpty, "\(motif)")
            for box in [art.lines, art.shapes, art.accents].filter({ !$0.isEmpty }).map(\.boundingRect) {
                XCTAssertTrue(CGRect(x: -0.25, y: -0.25, width: 1.5, height: 1.5).contains(box), "\(motif) \(box)")
            }
        }
    }

    func testNothingOverlapsOnAnyIPhone() {
        // iPhone 11 and the 375 pt ones, with 16 pt at each side, and edge to edge
        let widths: [Double] = [382, 343, 414, 375, 320]
        for width in widths {
            let layout = HeroLayout(width: width)
            XCTAssertEqual(layout.centers.count, WatchFigure.Kind.allCases.count)
            for (index, center) in layout.centers.enumerated() {
                XCTAssertGreaterThanOrEqual(center.x - layout.blot / 2, -1e-9)
                XCTAssertLessThanOrEqual(center.x + layout.blot / 2, layout.width + 1e-9)
                XCTAssertGreaterThanOrEqual(center.y - layout.blot / 2, 0)
                XCTAssertLessThanOrEqual(center.y + layout.blot / 2, layout.height)
                let away: Double = hypot(center.x - layout.middle.x, center.y - layout.middle.y)
                XCTAssertGreaterThanOrEqual(away + 1e-9, layout.blot / 2 + layout.watchRadius)
                for other in layout.centers.dropFirst(index + 1) {
                    XCTAssertGreaterThanOrEqual(hypot(center.x - other.x, center.y - other.y), layout.blot)
                }
            }
            XCTAssertGreaterThanOrEqual(layout.blot, 88)
        }
    }

    // MARK: 3D

    func testTheDrawnHomeFitsTheRoundScreen() {
        let spots = WatchFaceLayout.actions.indices.map(WatchFaceLayout.spot)
        XCTAssertEqual(spots.count, 8)
        for (index, spot) in spots.enumerated() {
            let away = hypot(spot.x, spot.y)
            XCTAssertLessThanOrEqual(away + WatchFaceLayout.circle / 2, 0.5)
            XCTAssertGreaterThanOrEqual(away, (WatchFaceLayout.circle + WatchFaceLayout.middle) / 2)
            let next = spots[(index + 1) % spots.count]
            XCTAssertGreaterThan(hypot(spot.x - next.x, spot.y - next.y), WatchFaceLayout.circle)
        }
        // First at the top, third at the right
        XCTAssertEqual(spots[0].y, -WatchFaceLayout.radius, accuracy: 1e-9)
        XCTAssertEqual(spots[2].x, WatchFaceLayout.radius, accuracy: 1e-9)
    }

    func testMeshesAreSound() {
        let meshes = [WatchGeometry.body(), WatchGeometry.glass(), WatchGeometry.screen(), WatchGeometry.band(), WatchGeometry.button(degrees: 30),
                      WatchGeometry.accent(degrees: 30), WatchGeometry.lug(right: true, top: true), WatchGeometry.lug(right: false, top: false)]
        for (number, mesh) in meshes.enumerated() {
            XCTAssertEqual(mesh.positions.count, mesh.normals.count)
            XCTAssertEqual(mesh.positions.count, mesh.uvs.count)
            XCTAssertEqual(mesh.triangles.count % 3, 0)
            XCTAssertTrue(mesh.triangles.allSatisfy { Int($0) < mesh.positions.count })
            XCTAssertTrue(mesh.positions.allSatisfy { simd_length($0).isFinite && simd_length($0) < 3 }, "mesh \(number)")
            XCTAssertTrue(mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 0.001 }, "mesh \(number)")
        }
    }

    func testScreenLooksAtTheViewerTheRightWayUp() throws {
        let mesh = WatchGeometry.screen()
        XCTAssertTrue(mesh.normals.allSatisfy { $0.z == 1 })
        let top = try XCTUnwrap(mesh.positions.indices.max { mesh.positions[$0].y < mesh.positions[$1].y })
        XCTAssertEqual(mesh.uvs[top].y, 1, accuracy: 0.001)
    }

    func testModelFileIsReadWholeOrNotAtAll() throws {
        var data = Data("WMSH".utf8)
        func put(_ numbers: [UInt32]) { for number in numbers { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } } }
        put([3])
        for _ in 0..<3 {
            put([3, 3])
            put([0, 0, 0, 1, 0, 0, 0, 1, 0].map { Float($0).bitPattern })
            put([0, 0, 1, 0, 0, 1, 0, 0, 1].map { Float($0).bitPattern })
            put([0, 0, 1, 0, 0, 1].map { Float($0).bitPattern })
            put([0, 1, 2])
        }
        let parts = try XCTUnwrap(WatchModelFile.decode(data))
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[2].positions[1], [1, 0, 0])
        XCTAssertEqual(parts[2].uvs[2], [0, 1])
        XCTAssertEqual(parts[2].triangles, [0, 1, 2])
        XCTAssertNil(WatchModelFile.decode(data.dropLast()))
        XCTAssertNil(WatchModelFile.decode(data + [0]))
        XCTAssertNil(WatchModelFile.decode(Data("WMSH".utf8)))
        var wrong = data
        wrong.replaceSubrange((data.count - 4)..., with: [9, 0, 0, 0]) // a corner that does not exist
        XCTAssertNil(WatchModelFile.decode(wrong))
    }

    func testTheWatchIsLimitedAndComesBack() {
        var turn = WatchTurn()
        turn.drag(x: 120, y: 5_000)
        XCTAssertEqual(turn.pitch, WatchTurn.maxPitch)
        turn.release()
        for _ in 0..<600 { turn.step(1 / 60, sways: false) }
        XCTAssertEqual(turn.angles.yaw, WatchTurn.restYaw, accuracy: 0.001)
        XCTAssertEqual(turn.angles.pitch, WatchTurn.restPitch, accuracy: 0.001)
        let quiet = turn.angles.yaw
        for _ in 0..<60 { turn.step(1 / 60, sways: true) }
        XCTAssertNotEqual(turn.angles.yaw, quiet, accuracy: 0.01)
    }
}
