import SwiftUI

// Everything painted in the app. Drawn once, by hand and from a seed: nothing here moves by itself.

/// Repeatable random numbers: the same stain every time.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A stain of paint in a square of side 1. Pure.
struct Blot: Equatable {
    struct Drop: Equatable {
        var center: CGPoint
        var radius: Double
    }

    private struct Wave {
        let count, start, height: Double
    }

    static let washes = 5
    /// Blur of the wet edge, as a part of the side.
    static let bleed = 0.02
    /// The text goes inside this circle, which every wash covers.
    static let core = 0.33

    let layers: [[CGPoint]]
    let drops: [Drop]
    /// Where a wetter drop pushed the pigment away, leaving a rim.
    let blooms: [[CGPoint]]
    /// Pigment caught in the hollows of the paper.
    let grain: [Drop]
    /// Where the second color was touched in.
    let second: CGPoint

    init(seed: UInt64, points: Int = 56) {
        var random = SeededGenerator(seed: seed)
        // The same slow waves for every layer, plus a little of its own: washes that almost match
        func waves(_ counts: ClosedRange<Int>, _ height: ClosedRange<Double>) -> [Wave] {
            var all: [Wave] = []
            for count in counts {
                let start = Double.random(in: 0...(2 * Double.pi), using: &random)
                all.append(Wave(count: Double(count), start: start, height: Double.random(in: height, using: &random)))
            }
            return all
        }
        let shared = waves(2...5, 0.006...0.02)
        layers = (0..<Self.washes).map { _ in
            let layer = shared + waves(3...8, 0.001...0.007)
            let base = Double.random(in: 0.405...0.42, using: &random)
            return (0..<points).map { index in
                let angle = Double(index) / Double(points) * 2 * .pi
                var wave = 0.0
                for one in layer { wave += one.height * sin(one.count * angle + one.start) }
                let radius = min(max(base + wave, Self.core + 0.01), 0.5 - 2 * Self.bleed)
                return CGPoint(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
            }
        }
        func around(_ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle)) }
        // A brush shaken once: most of the drops fall together
        let shake = Double.random(in: 0...(2 * .pi), using: &random)
        drops = (0..<9).map { index in
            let angle = index < 4 ? Double.random(in: 0...(2 * .pi), using: &random) : shake + Double.random(in: -0.45...0.45, using: &random)
            return Drop(center: around(0.475, angle), radius: Double.random(in: index < 4 ? 0.006...0.016 : 0.003...0.01, using: &random))
        }
        let touched = Double.random(in: 0...(2 * .pi), using: &random)
        second = around(0.3, touched)
        blooms = (0..<2).map { index in
            let center = around(0.24, touched + .pi * (0.75 + 0.55 * Double(index)))
            let size = Double.random(in: 0.075...0.12, using: &random), frill = waves(3...7, 0.02...0.06)
            return (0..<30).map { step in
                let angle = Double(step) / 30 * 2 * .pi
                var wave = 1.0
                for one in frill { wave += one.height * sin(one.count * angle + one.start) }
                return CGPoint(x: center.x + size * wave * cos(angle), y: center.y + size * wave * sin(angle))
            }
        }
        grain = (0..<90).map { _ in
            let far = 0.4 * Double.random(in: 0...1, using: &random).squareRoot()
            return Drop(center: around(far, Double.random(in: 0...(2 * .pi), using: &random)), radius: Double.random(in: 0.0015...0.004, using: &random))
        }
    }

    static func path(_ points: [CGPoint], side: Double, at origin: CGPoint = .zero) -> Path {
        func at(_ index: Int) -> CGPoint {
            let point = points[index % points.count]
            return CGPoint(x: origin.x + point.x * side, y: origin.y + point.y * side)
        }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = Path()
        path.move(to: middle(at(0), at(1)))
        for index in 1...points.count { path.addQuadCurve(to: middle(at(index), at(index + 1)), control: at(index)) }
        path.closeSubpath()
        return path
    }

    static func dots(_ drops: [Drop], side: Double, at origin: CGPoint = .zero) -> Path {
        var path = Path()
        for drop in drops {
            let radius = drop.radius * side
            path.addEllipse(in: CGRect(x: origin.x + drop.center.x * side - radius, y: origin.y + drop.center.y * side - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }
}

/// How strong the paint is, kept low enough for the text on it. Pure.
enum Wash {
    static func strength(dark: Bool) -> Double { dark ? 0.11 : 0.17 }
    /// The second color, where it is strongest.
    static func second(dark: Bool) -> Double { dark ? 0.12 : 0.3 }

    static func channels(_ rgb: UInt32) -> [Double] {
        let shifts: [UInt32] = [16, 8, 0]
        return shifts.map { (shift: UInt32) -> Double in
            let channel: UInt32 = (rgb >> shift) & 0xFF
            return Double(channel) / 255
        }
    }

    /// Where all the washes and the second color meet over the page: multiply on white, screen on dark.
    static func deepest(_ rgb: UInt32, dark: Bool) -> [Double] {
        func add(_ paint: UInt32, _ part: Double, over ground: [Double]) -> [Double] {
            zip(ground, channels(paint)).map { (color: Double, pigment: Double) -> Double in
                let product: Double = color * pigment
                let meeting: Double = dark ? color + pigment - product : product
                return color + (meeting - color) * part
            }
        }
        var first: [Double] = channels(Palette.page.hex(dark: dark))
        for _ in 0...Blot.washes { first = add(rgb, strength(dark: dark), over: first) }
        return add(Hue.companion(of: rgb), second(dark: dark), over: first)
    }

    static func mix(_ ground: [Double], _ paint: [Double], _ part: Double) -> [Double] {
        zip(ground, paint).map { (from: Double, to: Double) -> Double in from + (to - from) * part }
    }

    static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func light(_ color: [Double]) -> Double {
            let linear: [Double] = color.map { (value: Double) -> Double in
                if value <= 0.04045 { return value / 12.92 }
                return pow((value + 0.055) / 1.055, 2.4)
            }
            let red: Double = 0.2126 * linear[0], green: Double = 0.7152 * linear[1], blue: Double = 0.0722 * linear[2]
            return red + green + blue
        }
        let (first, second) = (light(a), light(b))
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}

extension Hue {
    /// The color that runs into this one while both are wet.
    var companion: Hue {
        switch self {
        case .rose: .violet
        case .coral: .amber
        case .amber: .coral
        case .olive: .green
        case .green: .teal
        case .teal: .sky
        case .sky: .indigo
        case .blue: .violet
        case .indigo: .sky
        case .violet: .rose
        case .slate: .blue
        case .sand: .coral
        }
    }

    static func companion(of pigment: UInt32) -> UInt32 { allCases.first { $0.pigment == pigment }?.companion.pigment ?? pigment }
}

struct BlotView: View {
    private let blot: Blot
    private let color, second: Color
    @Environment(\.colorScheme) private var scheme

    init(seed: UInt64, pigment: UInt32) {
        blot = Blot(seed: seed)
        color = Color(hex: pigment)
        second = Color(hex: Hue.companion(of: pigment))
    }

    var body: some View {
        let dark = scheme == .dark
        Canvas { context, size in
            let side = min(size.width, size.height), strength = Wash.strength(dark: dark)
            context.blendMode = dark ? .screen : .multiply
            // Wet paint running into the paper
            context.drawLayer { wet in
                wet.addFilter(.blur(radius: side * Blot.bleed))
                wet.fill(Blot.path(blot.layers[0], side: side), with: .color(color.opacity(strength)))
            }
            for (index, layer) in blot.layers.enumerated() {
                let path = Blot.path(layer, side: side)
                context.fill(path, with: .color(color.opacity(strength)))
                // Pigment gathers where the water dries, more on some washes than others
                context.stroke(path, with: .color(color.opacity(index.isMultiple(of: 2) ? 0.35 : 0.16)),
                               lineWidth: side * (index.isMultiple(of: 2) ? 0.008 : 0.016))
            }
            var inside = context
            inside.clip(to: Blot.path(blot.layers[1], side: side))
            let touched = CGPoint(x: blot.second.x * side, y: blot.second.y * side)
            inside.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [second.opacity(Wash.second(dark: dark)), second.opacity(0)]), center: touched, startRadius: 0, endRadius: side * 0.42))
            inside.fill(Blot.dots(blot.grain, side: side), with: .color(color.opacity(0.28)))
            // Water takes paint away, so the text on it only reads better
            var lifted = inside
            lifted.blendMode = .normal
            for bloom in blot.blooms {
                let path = Blot.path(bloom, side: side)
                lifted.fill(path, with: .color(Color.page.opacity(0.16)))
                inside.stroke(path, with: .color(color.opacity(0.26)), lineWidth: side * 0.007)
            }
            context.fill(Blot.dots(Array(blot.drops.prefix(5)), side: side), with: .color(color.opacity(0.45)))
            context.fill(Blot.dots(Array(blot.drops.dropFirst(5)), side: side), with: .color(second.opacity(0.45)))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A dab with torn edges, solid enough for a small icon.
struct DabShape: Shape {
    let seed: UInt64

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) / 0.88
        return Blot.path(Blot(seed: seed, points: 28).layers[0], side: side, at: CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2))
    }
}

/// One pass of a nearly dry brush, under a title.
struct BrushStroke: View {
    let hue: Hue

    var body: some View {
        Canvas { context, size in
            var random = SeededGenerator(seed: UInt64(Hue.allCases.firstIndex(of: hue) ?? 0) + 5)
            for hair in 0..<9 {
                let y = size.height * (0.14 + 0.72 * Double(hair) / 8)
                let from = size.width * Double.random(in: 0...0.05, using: &random), to = size.width * Double.random(in: 0.7...1, using: &random)
                var line = Path()
                line.move(to: CGPoint(x: from, y: y + 1))
                line.addCurve(to: CGPoint(x: to, y: y - 1.5), control1: CGPoint(x: size.width * 0.3, y: y - 2), control2: CGPoint(x: size.width * 0.6, y: y + 2))
                context.stroke(line, with: .linearGradient(Gradient(colors: [Color(hex: hue.pigment), Color(hex: hue.companion.pigment).opacity(0.55)]),
                                                          startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                               style: StrokeStyle(lineWidth: Double.random(in: 0.5...1.7, using: &random), lineCap: .round))
            }
        }
        .frame(width: 96, height: 9)
        .accessibilityHidden(true)
    }
}

// MARK: - Scenes

/// What is painted behind a tile, and again at the top of the screen it opens.
enum Motif: CaseIterable {
    case ripples, shutter, branch, sun, pulse, days, trail, bubbles, dabs, signal, rings

    /// Lines, and shapes, in a square of side 1. Pure.
    struct Drawing {
        var lines = Path()
        var shapes = Path()
        /// Touched with the second color.
        var accents = Path()
    }

    /// The color of its accents, when the subject has one of its own.
    var subject: Hue? { self == .sun ? .amber : nil }
    static let sunlight: UInt32 = 0xF5C04A

    var drawing: Drawing {
        var art = Drawing()
        func point(_ radius: Double, _ degrees: Double, _ x: Double = 0.5, _ y: Double = 0.5) -> CGPoint {
            CGPoint(x: x + radius * cos(degrees * .pi / 180), y: y + radius * sin(degrees * .pi / 180))
        }
        func circle(_ x: Double, _ y: Double, _ radius: Double) -> CGRect { CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2) }
        func loop(_ x: Double, _ y: Double, _ radius: Double, _ seed: UInt64) -> Path {
            Blot.path(Blot(seed: seed, points: 28).layers[0].map { CGPoint(x: x + ($0.x - 0.5) * radius / 0.41, y: y + ($0.y - 0.5) * radius / 0.41) }, side: 1)
        }
        /// A leaf from its stem to its tip.
        func leaf(_ from: CGPoint, _ degrees: Double, _ length: Double) -> Path {
            let tip = point(length, degrees, from.x, from.y), left = point(length * 0.55, degrees - 32, from.x, from.y), right = point(length * 0.55, degrees + 32, from.x, from.y)
            var path = Path()
            path.move(to: from)
            path.addQuadCurve(to: tip, control: left)
            path.addQuadCurve(to: from, control: right)
            return path
        }
        switch self {
        case .ripples:
            art.accents.addPath(loop(0.5, 0.5, 0.09, 3))
            for (index, radius) in [0.18, 0.27, 0.37, 0.48].enumerated() { art.lines.addPath(loop(0.5, 0.5, radius, UInt64(index) + 21)) }
        case .shutter:
            art.lines.addEllipse(in: circle(0.5, 0.5, 0.44))
            for blade in 0..<7 {
                let turn = Double(blade) * 360 / 7
                art.lines.move(to: point(0.44, turn))
                art.lines.addQuadCurve(to: point(0.17, turn + 118), control: point(0.26, turn + 50))
            }
            art.accents.addPath(loop(0.5, 0.5, 0.1, 8))
        case .branch:
            art.lines.move(to: CGPoint(x: 0.1, y: 0.98))
            art.lines.addCurve(to: CGPoint(x: 0.88, y: 0.06), control1: CGPoint(x: 0.3, y: 0.62), control2: CGPoint(x: 0.72, y: 0.5))
            let stems: [(Double, Double, Double, Double)] = [(0.24, 0.74, -118, 0.25), (0.33, 0.62, 2, 0.28), (0.45, 0.51, -128, 0.28), (0.55, 0.43, -8, 0.29),
                                                             (0.66, 0.33, -136, 0.25), (0.75, 0.24, -20, 0.23), (0.85, 0.1, -80, 0.14)]
            for (index, stem) in stems.enumerated() {
                let one = leaf(CGPoint(x: stem.0, y: stem.1), stem.2, stem.3)
                if index.isMultiple(of: 3) { art.accents.addPath(one) } else { art.shapes.addPath(one) }
            }
        case .sun:
            art.accents.addPath(loop(0.56, 0.42, 0.17, 4))
            for ray in 0..<14 {
                let turn = Double(ray) * 360 / 14
                art.lines.move(to: point(0.22, turn, 0.56, 0.42))
                art.lines.addLine(to: point(ray.isMultiple(of: 2) ? 0.38 : 0.3, turn + 3, 0.56, 0.42))
            }
            for (x, y, radius) in [(0.2, 0.72, 0.1), (0.35, 0.64, 0.14), (0.52, 0.68, 0.12), (0.64, 0.75, 0.08)] { art.shapes.addEllipse(in: circle(x, y, radius)) }
            art.shapes.addRoundedRect(in: CGRect(x: 0.12, y: 0.7, width: 0.58, height: 0.13), cornerSize: CGSize(width: 0.06, height: 0.06))
        case .pulse:
            art.lines.move(to: CGPoint(x: -0.1, y: 0.56))
            for (x, y) in [(0.16, 0.56), (0.24, 0.44), (0.32, 0.6), (0.4, 0.56), (0.47, 0.1), (0.57, 0.92), (0.65, 0.48), (0.72, 0.56), (0.8, 0.42), (0.88, 0.56), (1.1, 0.56)] {
                art.lines.addLine(to: CGPoint(x: x, y: y))
            }
            art.accents.move(to: CGPoint(x: 0.78, y: 0.34))
            art.accents.addCurve(to: CGPoint(x: 0.78, y: 0.12), control1: CGPoint(x: 0.56, y: 0.2), control2: CGPoint(x: 0.68, y: 0))
            art.accents.addCurve(to: CGPoint(x: 0.78, y: 0.34), control1: CGPoint(x: 0.88, y: 0), control2: CGPoint(x: 1, y: 0.2))
        case .days:
            for row in 0..<4 {
                for column in 0..<4 where row + column > 1 {
                    let one = loop(0.14 + 0.24 * Double(column), 0.14 + 0.24 * Double(row), 0.09, UInt64(row * 4 + column) + 50)
                    if [6, 9].contains(row * 4 + column) { art.accents.addPath(one) } else { art.shapes.addPath(one) }
                }
            }
        case .trail:
            for (index, radius) in [0.13, 0.23, 0.34, 0.46].enumerated() { art.lines.addPath(loop(0.6, 0.36, radius, UInt64(index) + 31)) }
            for step in 0..<9 {
                let part = Double(step) / 8
                art.shapes.addEllipse(in: circle(0.02 + 0.58 * part, 0.95 - 0.58 * part + 0.09 * sin(part * 7), 0.022))
            }
            art.accents.addPath(loop(0.6, 0.36, 0.06, 9))
        case .bubbles:
            art.shapes.addPath(loop(0.38, 0.36, 0.26, 12))
            art.shapes.move(to: CGPoint(x: 0.2, y: 0.5))
            art.shapes.addLine(to: CGPoint(x: 0.17, y: 0.68))
            art.shapes.addLine(to: CGPoint(x: 0.36, y: 0.58))
            art.accents.addPath(loop(0.72, 0.66, 0.19, 15))
            for index in 0..<3 { art.accents.addEllipse(in: circle(0.92, 0.2 + 0.08 * Double(index), 0.018 + 0.008 * Double(index))) }
        case .dabs:
            for (index, spot) in [(0.2, 0.2), (0.52, 0.16), (0.84, 0.22), (0.18, 0.52), (0.5, 0.5), (0.82, 0.54), (0.24, 0.84), (0.54, 0.82), (0.84, 0.86)].enumerated() {
                let one = loop(spot.0, spot.1, 0.13, UInt64(index) + 80)
                if index.isMultiple(of: 2) { art.shapes.addPath(one) } else { art.accents.addPath(one) }
            }
        case .signal:
            for radius in [0.24, 0.4, 0.56, 0.72] {
                art.lines.move(to: point(radius, 188, 0.92, 0.78))
                art.lines.addArc(center: CGPoint(x: 0.92, y: 0.78), radius: radius, startAngle: .degrees(188), endAngle: .degrees(276), clockwise: false)
            }
            art.accents.addPath(loop(0.86, 0.72, 0.1, 6))
        case .rings:
            for (index, radius) in [0.1, 0.17, 0.24, 0.31, 0.38, 0.46].enumerated() {
                art.lines.move(to: point(radius, Double(index) * 47))
                art.lines.addArc(center: CGPoint(x: 0.5, y: 0.5), radius: radius, startAngle: .degrees(Double(index) * 47), endAngle: .degrees(Double(index) * 47 + 290), clockwise: false)
            }
            art.accents.addPath(loop(0.5, 0.5, 0.05, 7))
        }
        return art
    }
}

/// A small painting over the fill of a hue, in its top right corner.
struct SceneView: View {
    let motif: Motif
    let hue: Hue
    @Environment(\.colorScheme) private var scheme

    /// The most each part covers. Text may fall on any of them: a test checks the worst.
    static func wash(dark: Bool) -> Double { dark ? 0.24 : 0.6 }
    static func accent(dark: Bool) -> Double { dark ? 0.24 : 0.7 }
    /// The paper left dry: always away from the color of the text.
    static func dry(dark: Bool) -> Double { dark ? 0.42 : 0.62 }

    static func worst(_ hue: Hue, _ motif: Motif, dark: Bool) -> [Double] {
        let ground = Wash.mix(Wash.channels(hue.fillTone.hex(dark: dark)), Wash.channels(hue.pigment), wash(dark: dark))
        return Wash.mix(ground, Wash.channels((motif.subject ?? hue.companion).pigment), accent(dark: dark))
    }

    var body: some View {
        let dark = scheme == .dark
        Canvas { context, size in
            let side = min(size.height * 1.02, size.width * 0.62), pigment = Color(hex: hue.pigment), second = Color(hex: hue.companion.pigment)
            let blot = Blot(seed: UInt64(Hue.allCases.firstIndex(of: hue) ?? 0) + 120)
            let big = side * 1.55, corner = CGPoint(x: size.width - big * 0.68, y: -big * 0.36)
            // Each group is one sheet with its own limit, however many strokes overlap in it
            var wet = context
            wet.opacity = Self.wash(dark: dark)
            wet.drawLayer { sheet in
                for (index, layer) in blot.layers.enumerated() {
                    let path = Blot.path(layer, side: big, at: corner)
                    sheet.fill(path, with: .color(pigment.opacity(0.24)))
                    sheet.stroke(path, with: .color(pigment.opacity(index.isMultiple(of: 2) ? 0.8 : 0.4)), lineWidth: index.isMultiple(of: 2) ? 1 : 2)
                }
                sheet.fill(Blot.path(blot.layers[2], side: big, at: corner), with: .radialGradient(
                    Gradient(colors: [second.opacity(0.75), second.opacity(0)]), center: CGPoint(x: size.width, y: size.height * 0.1), startRadius: 0, endRadius: side * 0.95))
                sheet.fill(Blot.dots(blot.grain, side: big, at: corner), with: .color(pigment.opacity(0.7)))
                sheet.fill(Blot.dots(blot.drops, side: big * 1.06, at: CGPoint(x: corner.x - big * 0.03, y: corner.y - big * 0.03)), with: .color(pigment))
            }
            let art = motif.drawing, place = CGAffineTransform(translationX: size.width - side * 0.97, y: size.height * 0.02).scaledBy(x: side * 0.9, y: side * 0.9)
            var dry = context
            dry.opacity = Self.dry(dark: dark)
            dry.drawLayer { sheet in
                let paper = Color(hex: dark ? Palette.page.dark : 0xFFFFFF)
                let lines = art.lines.applying(place)
                sheet.stroke(lines, with: .color(paper.opacity(0.9)), style: StrokeStyle(lineWidth: side * 0.022, lineCap: .round, lineJoin: .round))
                // The second pass of the hand is never on the first
                sheet.stroke(lines.offsetBy(dx: side * 0.012, dy: -side * 0.008), with: .color(paper.opacity(0.5)), style: StrokeStyle(lineWidth: side * 0.009, lineCap: .round, lineJoin: .round))
                sheet.fill(art.shapes.applying(place), with: .color(paper.opacity(0.8)))
            }
            var touch = context
            touch.opacity = Self.accent(dark: dark)
            touch.drawLayer { sheet in
                let shapes = art.accents.applying(place)
                // In light mode a clean yellow: lighter than the pigment, so the dark text on it reads better still
                let color = motif.subject != nil && !dark ? Color(hex: Motif.sunlight) : Color(hex: (motif.subject ?? hue.companion).pigment)
                sheet.fill(shapes, with: .color(color.opacity(0.9)))
                sheet.stroke(shapes, with: .color(color), lineWidth: 1.5)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The painting of a tile, at the top of the screen it opened.
struct FunctionBanner: View {
    let function: HomeFunction

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            Image(systemName: function.image).font(.title2.weight(.semibold)).accessibilityHidden(true)
            Text(function.purpose).font(.headline)
            Spacer(minLength: 90)
        }
        .foregroundStyle(Color.onTint)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .bottomLeading)
        .padding(16)
        .background { SceneView(motif: function.motif, hue: function.hue) }
        .background(function.hue.fill)
        .clipShape(RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The same as the first row of a list or a form.
struct BannerSection: View {
    let function: HomeFunction

    var body: some View {
        Section { FunctionBanner(function: function) }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
    }
}

// MARK: - The sky of the home

enum DaySky: CaseIterable {
    case dawn, day, dusk, night

    init(hour: Int) {
        switch hour {
        case 5..<8: self = .dawn
        case 8..<17: self = .day
        case 17..<20: self = .dusk
        default: self = .night
        }
    }

    init(_ date: Date, calendar: Calendar = .current) { self.init(hour: calendar.component(.hour, from: date)) }

    /// High in the sky, near the ground, and the far hills.
    var hues: (high: Hue, low: Hue, hills: Hue) {
        switch self {
        case .dawn: (.violet, .coral, .rose)
        case .day: (.sky, .blue, .teal)
        case .dusk: (.indigo, .rose, .violet)
        case .night: (.indigo, .violet, .blue)
        }
    }

    /// The most the paint covers the page, so gray text on it still reads.
    static func strength(dark: Bool) -> Double { dark ? 0.18 : 0.17 }
}

/// A landscape in thin washes behind the watch. Still: it is chosen when the screen appears.
struct SkyWash: View {
    let sky: DaySky
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Canvas { context, size in
            var random = SeededGenerator(seed: 77)
            let (width, height) = (size.width, size.height)
            let high = Color(hex: sky.hues.high.pigment), low = Color(hex: sky.hues.low.pigment), hills = Color(hex: sky.hues.hills.pigment)
            func ridge(_ y: Double, _ tall: Double, _ start: Double) -> Path {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: height))
                for step in 0...48 {
                    let part = Double(step) / 48
                    let rise = sin(part * 5.2 + start) * 0.55 + sin(part * 11 + start * 2.3) * 0.3 + sin(part * 23 + start * 4) * 0.1
                    path.addLine(to: CGPoint(x: width * part, y: height * (y - tall * rise)))
                }
                path.addLine(to: CGPoint(x: width, y: height))
                return path
            }
            context.opacity = DaySky.strength(dark: dark)
            context.drawLayer { sheet in
                sheet.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(stops: [.init(color: high.opacity(0.9), location: 0), .init(color: low.opacity(0.65), location: 0.5), .init(color: low.opacity(0), location: 0.8)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
                // Strokes of a wide brush that never closed
                sheet.drawLayer { clouds in
                    clouds.addFilter(.blur(radius: 9))
                    for _ in 0..<7 {
                        let long = width * Double.random(in: 0.3...0.7, using: &random), tall = Double.random(in: 14...34, using: &random)
                        let x = width * Double.random(in: -0.2...0.8, using: &random), y = height * Double.random(in: 0.16...0.6, using: &random)
                        clouds.fill(Path(ellipseIn: CGRect(x: x, y: y, width: long, height: tall)), with: .color(Color.page.opacity(0.6)))
                    }
                }
                for (index, line) in [(0.7, 0.07, 0.6), (0.77, 0.06, 2.9), (0.84, 0.05, 4.4)].enumerated() {
                    let path = ridge(line.0, line.1, line.2)
                    sheet.fill(path, with: .linearGradient(Gradient(colors: [hills.opacity(0.42 + 0.12 * Double(index)), hills.opacity(0)]),
                                                          startPoint: CGPoint(x: 0, y: height * (line.0 - line.1)), endPoint: CGPoint(x: 0, y: height * min(line.0 + 0.16, 1))))
                }
            }
            context.opacity = 1
            lights(in: &context, size: size, dark: dark, random: &random)
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// The sun or the moon, birds or stars. Beside the name of the app, where there is no other text.
    private func lights(in context: inout GraphicsContext, size: CGSize, dark: Bool, random: inout SeededGenerator) {
        let glow = dark ? Hue.amber.accent : Color(hex: Hue.amber.pigment), center = CGPoint(x: size.width * 0.84, y: size.height * 0.255)
        if sky == .night {
            let moon = Blot.path(Blot(seed: 14).layers[0], side: 52, at: CGPoint(x: center.x - 26, y: center.y - 26))
            let bite = Blot.path(Blot(seed: 15).layers[0], side: 50, at: CGPoint(x: center.x - 38, y: center.y - 34))
            context.fill(moon.subtracting(bite), with: .color(glow.opacity(dark ? 0.75 : 0.5)))
            for _ in 0..<34 {
                let x = size.width * Double.random(in: 0.02...0.98, using: &random), y = size.height * Double.random(in: 0.2...0.68, using: &random)
                let long = Double.random(in: 0.8...3.6, using: &random)
                var star = Path()
                star.move(to: CGPoint(x: x, y: y - long))
                for (dx, dy) in [(0.22, -0.22), (1, 0), (0.22, 0.22), (0, 1), (-0.22, 0.22), (-1, 0), (-0.22, -0.22)] { star.addLine(to: CGPoint(x: x + dx * long, y: y + dy * long)) }
                star.closeSubpath()
                context.fill(star, with: .color(glow.opacity(dark ? 0.6 : 0.45)))
            }
            return
        }
        let sun = Blot(seed: 9), color = Color(hex: (sky == .day ? Hue.amber : .coral).pigment)
        for layer in sun.layers { context.fill(Blot.path(layer, side: 62, at: CGPoint(x: center.x - 31, y: center.y - 31)), with: .color(color.opacity(0.13))) }
        for ray in 0..<16 {
            let turn = Double(ray) / 16 * 2 * .pi, far = ray.isMultiple(of: 2) ? 46.0 : 40
            var line = Path()
            line.move(to: CGPoint(x: center.x + 33 * cos(turn), y: center.y + 33 * sin(turn)))
            line.addLine(to: CGPoint(x: center.x + far * cos(turn + 0.05), y: center.y + far * sin(turn + 0.05)))
            context.stroke(line, with: .color(color.opacity(0.4)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        for (x, y, span) in [(0.62, 0.235, 9.0), (0.69, 0.222, 6.5), (0.65, 0.262, 5.5)] {
            let middle = CGPoint(x: size.width * x, y: size.height * y)
            var bird = Path()
            bird.move(to: CGPoint(x: middle.x - span, y: middle.y - span * 0.35))
            bird.addQuadCurve(to: middle, control: CGPoint(x: middle.x - span * 0.45, y: middle.y - span * 0.75))
            bird.addQuadCurve(to: CGPoint(x: middle.x + span, y: middle.y - span * 0.35), control: CGPoint(x: middle.x + span * 0.45, y: middle.y - span * 0.75))
            context.stroke(bird, with: .color(Color.quiet.opacity(0.55)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
    }
}
