import CoreLocation
import Foundation

/// The next thing to do. Raw values travel to the watch.
enum Turn: UInt8 {
    case straight = 0, slightLeft, left, sharpLeft, uTurn, slightRight, right, sharpRight, arrive

    /// From the change of direction, in degrees: negative is left.
    static func of(_ change: Double) -> Turn {
        let angle = (change + 540).truncatingRemainder(dividingBy: 360) - 180
        switch abs(angle) {
        case ..<20: return .straight
        case ..<50: return angle < 0 ? .slightLeft : .slightRight
        case ..<120: return angle < 0 ? .left : .right
        case ..<160: return angle < 0 ? .sharpLeft : .sharpRight
        default: return .uTurn
        }
    }

    var image: String {
        switch self {
        case .straight: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .left, .sharpLeft: "arrow.turn.up.left"
        case .uTurn: "arrow.uturn.down"
        case .slightRight: "arrow.up.right"
        case .right, .sharpRight: "arrow.turn.up.right"
        case .arrive: "flag.checkered"
        }
    }
}

extension Turn {
    /// The shape of the road says how sharp; the words say which side. An arrow against its own words is worse than none.
    func agreeing(with text: String) -> Turn {
        let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        let left = !words.isDisjoint(with: ["left", "izquierda"]), right = !words.isDisjoint(with: ["right", "derecha"])
        guard left != right else { return self }
        if left ? [.slightLeft, .left, .sharpLeft, .uTurn].contains(self) : [.slightRight, .right, .sharpRight, .uTurn].contains(self) { return self }
        let soft = !words.isDisjoint(with: ["keep", "bear", "slight", "mantente", "mantén", "ligeramente", "levemente"])
        return left ? (soft ? .slightLeft : .left) : (soft ? .slightRight : .right)
    }
}

/// One moment of the way.
struct Guide: Equatable {
    var turn: Turn
    var text: String
    var toTurn: Double
    var left: Double
    var seconds: Double
    /// Direction of the path here, in degrees from north.
    var heading: Double
    /// The path ahead, in metres east and north from here.
    var ahead: [SIMD2<Double>]
    /// Metres between the iPhone and the path.
    var off: Double
    var arrived: Bool
    var rerouting = false
    /// A square of streets for the watch, drawn by the iPhone.
    struct Tile: Equatable {
        let key: UInt32
        /// From here to its middle, in metres east and north.
        let offset: SIMD2<Double>
        let span: Double
        /// Degrees from north of its upper side.
        let heading: Double
    }
    var tile: Tile?
    /// Metres a second.
    var speed = 0.0

    /// Metres from which a turn is near: time to slow down, also on a highway. The watch is told, so that there is one rule.
    private var fast: Bool { seconds > 0 && left / seconds >= 4 }
    private var reach: Double { fast ? max(200, speed * 12) : 40 }
    var near: Bool { arrived || toTurn <= reach }
    /// Time to turn: the watch must know at once to buzz.
    var close: Bool { arrived || toTurn <= (fast ? max(50, speed * 6) : 15) }
    /// Time for the best GPS: ahead of a turn, or lost. The rest of the way needs far less.
    var needsBestLocation: Bool { rerouting || off > 40 || toTurn <= reach * 3 }

    static let maxPoints = 80
    static let maxTextBytes = 80

    /// GUIDE payload, little-endian. See docs/companion-protocol.md.
    func payload(imperial: Bool) -> [UInt8] {
        var bytes: [UInt8] = [(arrived ? 1 : 0) | (rerouting ? 2 : 0) | (imperial ? 4 : 0) | (near ? 8 : 0) | (close ? 16 : 0), turn.rawValue]
        for value in [toTurn, left, seconds] { bytes.appendLittle(UInt32(max(0, min(value, 1e8)).rounded())) }
        func append(degrees: Double) { bytes.appendLittle(UInt16((degrees.rounded() + 720).truncatingRemainder(dividingBy: 360))) }
        append(degrees: heading)
        func append(_ point: SIMD2<Double>) {
            bytes.appendLittle(Int16(max(-32_000, min(32_000, point.x)).rounded()))
            bytes.appendLittle(Int16(max(-32_000, min(32_000, point.y)).rounded()))
        }
        bytes.appendLittle(tile?.key ?? 0)
        append(tile?.offset ?? .zero)
        bytes.appendLittle(UInt16((tile?.span ?? 0).rounded()))
        append(degrees: tile?.heading ?? 0)
        bytes.append(UInt8(max(0, min(speed, 255)).rounded()))
        let points = ahead.prefix(Self.maxPoints)
        bytes.append(UInt8(points.count))
        points.forEach(append)
        return bytes + text.utf8Prefix(Self.maxTextBytes)
    }
}

/// Says when the watch needs a new moment: each message wakes both radios. Pure.
struct GuidePace {
    /// The route is on the watch's screen.
    var watched = true
    private var last: (guide: Guide, at: TimeInterval)?

    mutating func isDue(_ guide: Guide, at time: TimeInterval) -> Bool {
        if let last {
            let same = last.guide.turn == guide.turn && last.guide.text == guide.text && last.guide.near == guide.near && last.guide.close == guide.close
                && last.guide.arrived == guide.arrived && last.guide.rerouting == guide.rerouting
            let wait: TimeInterval = watched ? 1 : (guide.near ? 5 : 30)
            // Locations come about a second apart, never exactly
            if same, time - last.at < wait - 0.2 { return false }
        }
        last = (guide, time)
        return true
    }
}

extension CLLocation {
    /// iOS may first give the last place it knew, even in another city: a route must never start there.
    func isNow(at now: Date = Date()) -> Bool { horizontalAccuracy >= 0 && now.timeIntervalSince(timestamp) < 20 }
}

/// Says when the iPhone left the route or goes the wrong way. Pure.
struct LostCheck {
    private var strays = 0
    private var farthest = 0.0

    /// One answer for each location, about a second apart. Three in a row, as a GPS may jump, or two when it is clearly another street.
    mutating func isLost(off: Double, accuracy: Double, along: Double) -> Bool {
        farthest = max(farthest, along)
        let stray = off > max(35, accuracy * 1.5) || farthest - along > max(80, accuracy * 2)
        strays = stray ? strays + 1 : 0
        return strays >= (off > max(60, accuracy * 2.5) ? 2 : 3)
    }

    /// Without an answer, again in a few seconds.
    mutating func wait() { strays = -4 }
}

/// Follows a path: how far along the iPhone is, and what comes next. Pure.
struct RouteTrack {
    /// Apple's instruction of a step says what to do where the step ends.
    struct Step {
        let text: String
        let metres: Double
        var end: CLLocationCoordinate2D?
    }

    private let origin: CLLocationCoordinate2D
    private let points: [SIMD2<Double>]
    /// Metres from the start to each point.
    private let marks: [Double]
    /// Where each instruction is to be followed, in metres from the start.
    private let turns: [(at: Double, text: String)]
    private let duration: Double
    private(set) var along = 0.0

    var total: Double { marks.last ?? 0 }

    init?(path: [CLLocationCoordinate2D], steps: [Step], duration: Double) {
        guard let first = path.first, path.count > 1 else { return nil }
        origin = first
        self.duration = duration
        let scale = cos(first.latitude * .pi / 180)
        points = path.map { SIMD2(($0.longitude - first.longitude) * scale, $0.latitude - first.latitude) * 111_320 }
        var sum = 0.0
        marks = [0] + zip(points, points.dropFirst()).map { a, b in sum += Self.length(b - a); return sum }
        guard sum > 0 else { return nil }
        let stated = steps.reduce(0) { $0 + $1.metres }
        var done = 0.0
        let (points, marks) = (points, marks)
        turns = steps.compactMap { step in
            done += step.metres
            guard !step.text.isEmpty, stated > 0 else { return nil }
            let about = done / stated * sum
            guard let end = step.end else { return (about, step.text) }
            // The corner itself, not some metres away
            let place = SIMD2((end.longitude - first.longitude) * scale, end.latitude - first.latitude) * 111_320
            let near = marks.indices.filter { abs(marks[$0] - about) < 60 }.min { Self.length(points[$0] - place) < Self.length(points[$1] - place) }
            return (near.map { Self.length(points[$0] - place) < 15 ? marks[$0] : about } ?? about, step.text)
        }
    }

    private static func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }

    /// Nearest place of the path between two marks.
    private func nearest(_ here: SIMD2<Double>, from low: Double, to high: Double) -> (along: Double, off: Double)? {
        var best: (along: Double, off: Double)?
        for index in 1..<points.count where marks[index] >= low && marks[index - 1] <= high {
            let (a, b) = (points[index - 1], points[index])
            let size = marks[index] - marks[index - 1]
            let t = size > 0 ? max(0, min(1, ((here - a) * (b - a)).sum() / (size * size))) : 0
            let off = Self.length(here - (a + (b - a) * t))
            if off < best?.off ?? .infinity { best = (marks[index - 1] + size * t, off) }
        }
        return best
    }

    private func point(at mark: Double) -> SIMD2<Double> {
        let index = max(1, marks.firstIndex { $0 >= mark } ?? marks.count - 1)
        let size = marks[index] - marks[index - 1]
        return points[index - 1] + (points[index] - points[index - 1]) * (size > 0 ? min(1, max(0, (mark - marks[index - 1]) / size)) : 0)
    }

    func coordinate(at mark: Double) -> CLLocationCoordinate2D {
        let place = point(at: min(total, max(0, mark))) / 111_320
        return .init(latitude: origin.latitude + place.y, longitude: origin.longitude + place.x / cos(origin.latitude * .pi / 180))
    }

    func metres(from here: CLLocationCoordinate2D, to there: CLLocationCoordinate2D) -> SIMD2<Double> {
        SIMD2((there.longitude - here.longitude) * cos(here.latitude * .pi / 180), there.latitude - here.latitude) * 111_320
    }

    func bearing(from low: Double, to high: Double) -> Double {
        let way = point(at: min(total, high)) - point(at: max(0, low))
        return Self.bearing(way)
    }

    private static func bearing(_ way: SIMD2<Double>) -> Double { atan2(way.x, way.y) * 180 / .pi }

    /// The place this many metres east and north of another.
    func place(_ metres: SIMD2<Double>, from here: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        .init(latitude: here.latitude + metres.y / 111_320, longitude: here.longitude + metres.x / 111_320 / cos(here.latitude * .pi / 180))
    }

    /// The path between two marks with its real corners, in as many points as fit: only what cannot be seen is left out.
    private func shape(from low: Double, to high: Double, most: Int) -> [SIMD2<Double>] {
        let inside = marks.indices.filter { marks[$0] > low && marks[$0] < high }.map { points[$0] }
        let all = [point(at: low)] + inside + [point(at: high)]
        var tolerance = 1.0
        while true {
            let kept = Self.simplified(all, tolerance)
            if kept.count <= most { return kept }
            tolerance *= 1.6
        }
    }

    /// Douglas and Peucker: drops the points that are this close to the line without them.
    static func simplified(_ line: [SIMD2<Double>], _ tolerance: Double) -> [SIMD2<Double>] {
        guard line.count > 2 else { return line }
        var keep = [Bool](repeating: false, count: line.count)
        keep[0] = true
        keep[line.count - 1] = true
        var parts = [(0, line.count - 1)]
        while let (a, b) = parts.popLast() {
            var far = (at: 0, by: tolerance)
            let way = line[b] - line[a], size = (way * way).sum()
            for index in a + 1..<max(b, a + 1) {
                let t = size > 0 ? max(0, min(1, ((line[index] - line[a]) * way).sum() / size)) : 0
                let by = length(line[index] - (line[a] + way * t))
                if by > far.by { far = (index, by) }
            }
            if far.at > 0 {
                keep[far.at] = true
                parts += [(a, far.at), (far.at, b)]
            }
        }
        return zip(line, keep).filter(\.1).map(\.0)
    }

    /// `reach`: metres of path to show.
    mutating func guide(at place: CLLocationCoordinate2D, reach: Double = 800, speed: Double = 0) -> Guide {
        let scale = cos(origin.latitude * .pi / 180)
        let here = SIMD2((place.longitude - origin.longitude) * scale, place.latitude - origin.latitude) * 111_320
        // Close to the last place first: a path may cross itself
        var found = nearest(here, from: along - 100, to: along + 1_500) ?? (0, .infinity)
        if found.off > 60, let anywhere = nearest(here, from: 0, to: total), anywhere.off < found.off { found = anywhere }
        along = found.along
        let left = total - along
        let arrived = left < 25 && found.off < 60
        let next = turns.first { $0.at > along + 5 }
        let ahead = [here] + shape(from: along, to: along + min(left, reach), most: Guide.maxPoints - 1)
        let ends = next.map { $0.at > total - 5 } ?? true
        return Guide(turn: arrived || ends ? .arrive : .of(bearing(from: next!.at, to: next!.at + 25) - bearing(from: next!.at - 25, to: next!.at)).agreeing(with: next!.text),
                     text: arrived ? "You have arrived" : next?.text ?? "Your destination",
                     toTurn: (next?.at ?? total) - along, left: left, seconds: duration * left / total,
                     heading: found.off > 30 ? Self.bearing(point(at: min(total, along + 40)) - here) : bearing(from: along + min(speed, left), to: along + min(speed, left) + 30), ahead: ahead.map { $0 - here }, off: found.off, arrived: arrived, speed: speed)
    }
}
