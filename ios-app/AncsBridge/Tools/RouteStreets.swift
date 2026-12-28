import MapKit
import UIKit

/// Where the squares of map for the watch go along a route. Pure.
struct MapStrip {
    /// Metres on each side of a square.
    let span: Double
    let count: Int
    private var step: Double { span / 4 }

    init(span: Double, total: Double) {
        self.span = span
        count = min(1_000, Int(total / (span / 4)) + 2)
    }

    /// The middle of a square, in metres from the start.
    func middle(_ index: Int) -> Double { Double(index) * step }

    /// The square that shows most of the way ahead.
    func index(at along: Double) -> Int { min(count - 1, max(0, Int(((along + span * 0.1) / step).rounded()))) }
}

/// What the watch shows of the map.
struct MapView: Equatable {
    static let levels = 4
    /// 0 the next turn, 1 the area, 2 most of the way, 3 very close.
    var level = 0
    var satellite = false
    /// From here to the middle of what is seen, in metres east and north.
    var pan = SIMD2<Double>.zero

    init() {}

    /// GUIDE_VIEW payload: u8 0 not seen or 1 + level, and with a map u8 satellite, i16 east, i16 north. Nil when it is not seen.
    init?(_ payload: [UInt8]) {
        guard let first = payload.first, first > 0 else { return nil }
        level = min(Self.levels, Int(first)) - 1
        guard payload.count == 6 else { return }
        satellite = payload[1] == 1
        func metres(_ at: Int) -> Double { Double(Int16(bitPattern: UInt16(payload[at]) | UInt16(payload[at + 1]) << 8)) }
        pan = .init(metres(2), metres(4))
    }
}

/// Draws the streets around the route, a little ahead of the trip, so that the watch needs no internet. Main queue only.
final class RouteStreets {
    private enum Paint: Int { case light, dark, satellite }
    private struct Square { let image: Data; let middle: CLLocationCoordinate2D; let span: Double; let heading: Double }
    private struct Wish { let along: Double; let middle: CLLocationCoordinate2D; let heading: Double; let level: Int; let paint: Paint }

    /// On the watch it fills the screen a little more than once.
    static let pixels = 440
    static let maxPieces = 48
    static let maxBytes = 23_000
    /// Squares drawn ahead for each level: of the usual one, 30 km in a car, for the watch to keep the whole route.
    private static let ahead = [200, 12, 6, 8]
    /// The squares that are not on the route are numbered after its own.
    private static let firstLoose = 1_001, lastLoose = 1_022

    private let strips: [MapStrip]
    private let track: RouteTrack
    private let base = UInt32.random(in: 1..<0x3_FFFF) << 14
    private var squares: [Int: Square] = [:]
    /// The last loose square of each kind.
    private var loose: [Int: Int] = [:]
    private var wish: Wish?
    /// What a finger looks at does not wait for the way ahead: one of each at a time.
    private var drawing: Set<Bool> = []
    private var retryAt: [Bool: Date] = [:]
    /// A square was drawn: it may be the one the watch waits for.
    var ready: (() -> Void)?

    /// The streets of the route before a new one was searched: they serve until the new ones are drawn.
    private var before: RouteStreets?

    init(track: RouteTrack, mode: RouteMode, before: RouteStreets? = nil) {
        before?.before = nil
        self.before = before
        self.track = track
        strips = [1.0, 3, 10, 0.4].map { MapStrip(span: (mode == .drive ? 600 : 300) * $0, total: track.total) }
        if let before { inherit(before) }
    }

    /// What is already drawn and shows the same place serves the new route too: a new search changes the line, not the map.
    private func inherit(_ old: RouteStreets) {
        for (kind, drawn) in Dictionary(grouping: old.squares, by: { $0.key >> 10 }) {
            let strip = strips[kind & 3]
            for index in 0..<strip.count {
                let (middle, heading) = place(index, strip)
                let found = Self.serving(drawn.map { (length(track.metres(from: middle, to: $0.value.middle)), $0.value.heading) }, heading: heading, span: strip.span)
                if let found { squares[kind << 10 | index] = drawn[found].value }
            }
        }
    }

    /// Of the squares drawn, by their distance and direction, the one that shows this place as well as its own would. Pure.
    static func serving(_ drawn: [(away: Double, heading: Double)], heading: Double, span: Double) -> Int? {
        drawn.indices.filter {
            drawn[$0].away < span * 0.1 && abs((drawn[$0].heading - heading + 540).truncatingRemainder(dividingBy: 360) - 180) < 60
        }.min { drawn[$0].away < drawn[$1].away }
    }

    /// The middle of a square of the route. The way ahead points up, so that the names can be read.
    private func place(_ index: Int, _ strip: MapStrip) -> (middle: CLLocationCoordinate2D, heading: Double) {
        let middle = strip.middle(index)
        return (track.coordinate(at: middle), track.bearing(from: middle - strip.span * 0.1, to: middle + strip.span * 0.2))
    }

    /// Light by day and dark by night, like the maps people know. The iPhone's clock decides, also halfway.
    static func isNight(hour: Int) -> Bool { !(6..<18).contains(hour) }

    /// The best square there is for this place and view.
    func tile(at along: Double, from here: CLLocationCoordinate2D, heading: Double, view: MapView) -> Guide.Tile? {
        let wish = Wish(along: along, middle: track.place(view.pan, from: here), heading: heading, level: view.level,
                        paint: view.satellite ? .satellite : Self.isNight(hour: Calendar.current.component(.hour, from: Date())) ? .dark : .light)
        self.wish = wish
        draw()
        // Until the right one is drawn, another one is better than nothing
        for level in [view.level] + (0..<MapView.levels).filter({ $0 != view.level }) {
            let (onRoute, fits) = routeSquare(wish, level)
            let spare = loose[kind(level, wish.paint)].flatMap { squares[$0] == nil ? nil : $0 }
            let id = fits && squares[onRoute] != nil ? onRoute : spare.flatMap { distance(wish.middle, $0) < strips[level].span * 0.45 ? $0 : nil }
            if let id, let square = squares[id] {
                if level == view.level { before = nil }
                return .init(key: base | UInt32(id), offset: track.metres(from: here, to: square.middle), span: square.span, heading: square.heading)
            }
        }
        return nearest(to: wish, from: here) ?? before?.nearest(to: wish, from: here)
    }

    /// Any square already drawn that shows this place.
    private func nearest(to wish: Wish, from here: CLLocationCoordinate2D) -> Guide.Tile? {
        let kinds = (0..<MapView.levels).map { kind($0, wish.paint) }
        let near = squares.filter { kinds.contains($0.key >> 10) && distance(wish.middle, $0.key) < $0.value.span * 0.45 }
        return near.min { abs(Double(($0.key >> 10) & 3 - wish.level)) * 1e6 + distance(wish.middle, $0.key) < abs(Double(($1.key >> 10) & 3 - wish.level)) * 1e6 + distance(wish.middle, $1.key) }
            .map { .init(key: base | UInt32($0.key), offset: track.metres(from: here, to: $0.value.middle), span: $0.value.span, heading: $0.value.heading) }
    }

    func image(_ key: UInt32) -> Data? { key & ~0x3FFF == base ? squares[Int(key & 0x3FFF)]?.image : before?.image(key) }

    private func kind(_ level: Int, _ paint: Paint) -> Int { paint.rawValue * 4 + level }

    private func distance(_ place: CLLocationCoordinate2D, _ id: Int) -> Double {
        squares[id].map { length(track.metres(from: place, to: $0.middle)) } ?? .infinity
    }

    private func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }

    /// The square of the route here, and whether it shows what is looked at.
    private func routeSquare(_ wish: Wish, _ level: Int) -> (id: Int, fits: Bool) {
        let index = strips[level].index(at: wish.along)
        let away = length(track.metres(from: wish.middle, to: track.coordinate(at: strips[level].middle(index))))
        return (kind(level, wish.paint) << 10 | index, away < strips[level].span * 0.3)
    }

    /// What is missing: first what is looked at, then the way ahead.
    private func next(_ wish: Wish, loose isLoose: Bool) -> (id: Int, level: Int, middle: CLLocationCoordinate2D, heading: Double)? {
        let level = wish.level, kind = kind(level, wish.paint)
        if isLoose {
            guard !routeSquare(wish, level).fits, loose[kind].map({ distance(wish.middle, $0) > strips[level].span * 0.15 }) ?? true else { return nil }
            let last = loose[kind].map { $0 & 0x3FF } ?? Self.lastLoose
            return (kind << 10 | (last < Self.lastLoose ? last + 1 : Self.firstLoose), level, wish.middle, wish.heading)
        }
        for (level, index) in Self.order(level: level, first: strips.map { $0.index(at: wish.along) }, counts: strips.map(\.count)) {
            let id = self.kind(level, wish.paint) << 10 | index
            guard squares[id] == nil else { continue }
            let (middle, heading) = place(index, strips[level])
            return (id, level, middle, heading)
        }
        return nil
    }

    /// The route's squares by turn: the ones here, then a few wide ones, so that a finger on the map always finds
    /// something to see, and then all the way ahead. The closest ones only when someone looks from there. Pure.
    static func order(level: Int, first: [Int], counts: [Int]) -> [(level: Int, index: Int)] {
        func some(_ level: Int, _ most: Int) -> [(level: Int, index: Int)] { (first[level]..<max(first[level], min(counts[level], first[level] + most))).map { (level, $0) } }
        return some(level, 4) + some(1, 2) + some(2, 1) + ([level] + (0..<3).filter { $0 != level }).flatMap { some($0, ahead[$0]) }
    }

    /// A failure, as with the iPhone locked, waits a little.
    private func draw() {
        draw(loose: true)
        draw(loose: false)
    }

    private func draw(loose isLoose: Bool) {
        guard !drawing.contains(isLoose), Date() >= retryAt[isLoose] ?? .distantPast, let wish, let next = next(wish, loose: isLoose) else { return }
        drawing.insert(isLoose)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let square = await self.snapshot(next.middle, span: self.strips[next.level].span, heading: next.heading, paint: wish.paint)
            self.drawing.remove(isLoose)
            guard let square else { self.retryAt[isLoose] = Date() + (isLoose ? 2 : 10); return }
            self.squares[next.id] = square
            if isLoose { self.loose[next.id >> 10] = next.id }
            self.ready?()
            self.draw()
        }
    }

    @MainActor private func snapshot(_ middle: CLLocationCoordinate2D, span wanted: Double, heading: Double, paint: Paint) async -> Square? {
        // More points, more names and places; fewer pixels for each, but still readable on the wrist
        let side = Double(Self.pixels) * 0.75
        let options = MKMapSnapshotter.Options()
        // Apple's camera sees 30 degrees: this far to fit the square
        options.camera = MKMapCamera(lookingAtCenter: middle, fromDistance: wanted / 2 / tan(15 * .pi / 180), pitch: 0, heading: (heading + 360).truncatingRemainder(dividingBy: 360))
        options.size = CGSize(width: side, height: side)
        options.traitCollection = UITraitCollection { $0.displayScale = 2; $0.userInterfaceStyle = paint == .dark ? .dark : .light }
        if paint == .satellite {
            options.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .flat)
        } else {
            let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
            style.pointOfInterestFilter = .includingAll
            options.preferredConfiguration = style
        }
        let shot: MKMapSnapshotter.Snapshot
        do {
            shot = try await MKMapSnapshotter(options: options).start()
        } catch {
            Self.note("failed: \((error as NSError).domain) \((error as NSError).code)")
            return nil
        }
        // What it really shows, not what was asked for
        let north = CLLocationCoordinate2D(latitude: middle.latitude + 100 / 111_320, longitude: middle.longitude)
        let (a, b) = (shot.point(for: middle), shot.point(for: north))
        let points = hypot(b.x - a.x, b.y - a.y)
        guard points > 1 else { return nil }
        let span = side / points * 100
        let fit = Self.fitting(shot.image, tones: paint == .satellite ? [] : paint == .dark ? Self.nightTones : Self.dayTones)
        Self.note("square of \(Int(span)) m, \(fit?.count ?? 0) bytes, \(Int(fit.flatMap(UIImage.init)?.size.width ?? 0)) pixels, \(paint)")
        return fit.map { Square(image: $0, middle: middle, span: span, heading: heading) }
    }

    typealias Tone = (mode: CGBlendMode, white: CGFloat)
    /// Apple draws white streets on cream, and dark ones hardly lighter than the land: too little for a screen this small, or in the sun.
    static let dayTones: [Tone] = [(.colorBurn, 0.45)]
    static let nightTones: [Tone] = [(.colorDodge, 0.25), (.colorBurn, 0.8), (.colorDodge, 0.25), (.colorBurn, 0.7)]

    /// The best quality that fits in the link. A satellite view is so full of detail that it only fits smaller: less sharp, but never missing.
    static func fitting(_ image: UIImage, tones: [Tone]) -> Data? {
        let ways: [(pixels: Int, quality: Double)] = [(pixels, 0.6), (pixels, 0.45), (pixels, 0.3), (pixels, 0.2), (352, 0.25), (352, 0.12), (264, 0.2), (264, 0.08), (176, 0.1), (120, 0.05)]
        return ways.lazy.compactMap { plain(image, quality: $0.quality, tones: tones, pixels: $0.pixels) }.first { $0.count <= maxBytes }
    }

    /// The iPhone may draw at its own scale and add a colour profile: neither fits in the link.
    static func plain(_ image: UIImage, quality: Double, tones: [Tone] = [], pixels: Int = pixels) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let size = CGSize(width: pixels, height: pixels)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: quality) { context in
            let all = CGRect(origin: .zero, size: size)
            image.draw(in: all)
            for tone in tones {
                UIColor(white: tone.white, alpha: 1).setFill()
                context.fill(all, blendMode: tone.mode)
            }
        }
    }

    /// No places and no coordinates.
    @MainActor static func note(_ text: String) {
        #if DEBUG
        let app = UIApplication.shared
        print("WBSTREETS \(text), \(app.applicationState == .active ? "open" : "background")\(app.isProtectedDataAvailable ? "" : " locked")\(ProcessInfo.processInfo.isLowPowerModeEnabled ? " low power" : "")")
        #endif
    }
}
