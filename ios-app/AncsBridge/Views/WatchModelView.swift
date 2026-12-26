import RealityKit
import SwiftUI
import UIKit

/// Case colors sold for this watch. The band follows the case.
enum WatchColor: String, CaseIterable, Identifiable {
    case black, silver, pinkGold
    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: "Black"
        case .silver: "Silver"
        case .pinkGold: "Pink gold"
        }
    }

    var metal: UIColor {
        switch self {
        case .black: UIColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        case .silver: UIColor(red: 0.80, green: 0.81, blue: 0.83, alpha: 1)
        case .pinkGold: UIColor(red: 0.86, green: 0.66, blue: 0.58, alpha: 1)
        }
    }

    var band: UIColor {
        switch self {
        case .black: UIColor(red: 0.05, green: 0.05, blue: 0.055, alpha: 1)
        case .silver: UIColor(red: 0.88, green: 0.88, blue: 0.88, alpha: 1)
        case .pinkGold: UIColor(red: 0.87, green: 0.74, blue: 0.68, alpha: 1)
        }
    }
}

// MARK: - Shapes

/// A triangle mesh. Pure, so it can be checked without a screen.
struct WatchMesh {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var uvs: [SIMD2<Float>] = []
    var triangles: [UInt32] = []
}

/// The 40 mm aluminium watch, measured in case radii (1 = 20 mm). X is right, Y is up, Z faces the viewer.
enum WatchGeometry {
    static let screenRadius: Float = 0.78

    /// Rounded body, from the sensor side to the edge of the glass.
    static func body() -> WatchMesh {
        lathe([(0.001, -0.25), (0.55, -0.25), (0.78, -0.235), (0.90, -0.19), (0.97, -0.12), (1.0, -0.03),
               (1.0, 0.05), (0.985, 0.115), (0.96, 0.165), (0.935, 0.19), (0.92, 0.198)])
    }

    /// Black glass, flat with a soft edge.
    static func glass() -> WatchMesh {
        lathe([(0.925, 0.185), (0.922, 0.203), (0.905, 0.214), (0.87, 0.219), (0.80, 0.22), (0.4, 0.22), (0.001, 0.22)])
    }

    /// The lit part, with the texture the right way up.
    static func screen(segments: Int = 96) -> WatchMesh {
        var mesh = WatchMesh()
        let z: Float = 0.2225
        mesh.positions = [[0, 0, z]]
        mesh.uvs = [[0.5, 0.5]]
        for step in 0..<segments {
            let angle = Float(step) / Float(segments) * 2 * .pi
            mesh.positions.append([cos(angle) * screenRadius, sin(angle) * screenRadius, z])
            mesh.uvs.append([0.5 + cos(angle) / 2, 0.5 + sin(angle) / 2])
            mesh.triangles += [0, UInt32(step + 1), UInt32((step + 1) % segments + 1)]
        }
        mesh.normals = Array(repeating: [0, 0, 1], count: mesh.positions.count)
        return mesh
    }

    /// One of the four arms that carry the case into the band.
    static func lug(right: Bool, top: Bool) -> WatchMesh {
        let x: Float = right ? 1 : -1, y: Float = top ? 1 : -1
        let bend: [SIMD3<Float>] = [[0.68, 0.58, 0], [0.665, 0.86, 0.02], [0.57, 1.05, -0.05], [0.505, 1.13, -0.19]]
        let count = 24
        let centers = (0..<count).map { step -> SIMD3<Float> in
            let t = Float(step) / Float(count - 1), s = 1 - t
            var point: SIMD3<Float> = bend[0] * (s * s * s)
            point += bend[1] * (3 * s * s * t)
            point += bend[2] * (3 * s * t * t)
            point += bend[3] * (t * t * t)
            return SIMD3<Float>(point.x * x, point.y * y, point.z)
        }
        return sweep(centers, side: [1, 0, 0], exponent: 2.8) { t in
            let end = tip((t + 1) / 2)
            return ((0.13 - 0.06 * t) * end, (0.17 - 0.07 * t) * end)
        }
    }

    /// Silicone band, closed around an invisible wrist.
    static func band() -> WatchMesh {
        let start: Float = 0.747, count = 90
        let centers = (0..<count).map { step -> SIMD3<Float> in
            let t = start + (2 * Float.pi - 2 * start) * Float(step) / Float(count - 1)
            return [0, 1.4 * sin(t), -0.9 + 1.05 * cos(t)]
        }
        return sweep(centers, side: [1, 0, 0], exponent: 5) { t in
            let back = 1 - abs(2 * t - 1)
            return (0.47 - 0.07 * min(1, back * 2), 0.055)
        }
    }

    /// Long, flat button on the right side. `degrees` above or below three o'clock.
    static func button(degrees: Float) -> WatchMesh {
        arc(degrees: degrees, reach: 0.17) { ends in (0.078 * ends, 0.055 * ends) }
    }

    /// Red line along the upper button.
    static func accent(degrees: Float) -> WatchMesh {
        arc(degrees: degrees, reach: 0.15) { ends in (0.014 * ends, 0.0585 * ends) }
    }

    private static func arc(degrees: Float, reach: Float, half: (Float) -> (Float, Float)) -> WatchMesh {
        let middle = degrees / 180 * .pi, count = 28
        let centers = (0..<count).map { step -> SIMD3<Float> in
            let angle = middle + reach * (2 * Float(step) / Float(count - 1) - 1)
            return [cos(angle), sin(angle), 0.01]
        }
        return sweep(centers, side: [0, 0, 1], exponent: 3) { half(tip($0)) }
    }

    /// 1 along the length and round towards 0 at both ends.
    private static func tip(_ t: Float) -> Float { max(0.03, pow(1 - pow(abs(2 * t - 1), 5), 0.5)) }

    // MARK: Builders

    private static func lathe(_ profile: [(Float, Float)], segments: Int = 96) -> WatchMesh {
        let rows = profile.map { radius, z in
            (0..<segments).map { step -> SIMD3<Float> in
                let angle = Float(step) / Float(segments) * 2 * .pi
                return [cos(angle) * radius, sin(angle) * radius, z]
            }
        }
        return surface(rows) { _, point in point }
    }

    /// A rounded section carried along a path. `half` gives its half width and half thickness from 0 to 1.
    private static func sweep(_ centers: [SIMD3<Float>], side: SIMD3<Float>, exponent: Float, segments: Int = 32,
                              half: (Float) -> (Float, Float)) -> WatchMesh {
        let last = centers.count - 1
        let rows = centers.indices.map { index -> [SIMD3<Float>] in
            let along = simd_normalize(centers[min(index + 1, last)] - centers[max(index - 1, 0)])
            let up = simd_normalize(simd_cross(along, side))
            let (width, height) = half(Float(index) / Float(last))
            return (0..<segments).map { step in
                let angle = Float(step) / Float(segments) * 2 * .pi
                let u = rounded(cos(angle), exponent) * width, v = rounded(sin(angle), exponent) * height
                return centers[index] + side * u + up * v
            }
        }
        return surface(rows) { row, point in point - centers[row] }
    }

    private static func rounded(_ value: Float, _ exponent: Float) -> Float {
        (value < 0 ? -1 : 1) * pow(abs(value), 2 / exponent)
    }

    /// Joins closed rows into a skin. `outward` only decides which way each normal looks.
    private static func surface(_ rows: [[SIMD3<Float>]], outward: (Int, SIMD3<Float>) -> SIMD3<Float>) -> WatchMesh {
        var mesh = WatchMesh()
        let columns = rows[0].count
        for i in rows.indices {
            for j in 0..<columns {
                let point = rows[i][j]
                let down = rows[min(i + 1, rows.count - 1)][j] - rows[max(i - 1, 0)][j]
                let across = rows[i][(j + 1) % columns] - rows[i][(j + columns - 1) % columns]
                let out = outward(i, point)
                var normal = simd_cross(down, across)
                normal = simd_length(normal) > 1e-9 ? simd_normalize(normal) : simd_normalize(out + [0, 0, 1e-6])
                if simd_dot(normal, out) < 0 { normal = -normal }
                mesh.positions.append(point)
                mesh.normals.append(normal)
                mesh.uvs.append([Float(j) / Float(columns), Float(i) / Float(rows.count - 1)])
            }
        }
        for i in 0..<(rows.count - 1) {
            for j in 0..<columns {
                let a = i * columns + j, b = i * columns + (j + 1) % columns, c = a + columns, d = b + columns
                for corner in [[a, b, c], [b, d, c]] {
                    let p = corner.map { mesh.positions[$0] }
                    let face = simd_cross(p[1] - p[0], p[2] - p[0])
                    let look = mesh.normals[corner[0]] + mesh.normals[corner[1]] + mesh.normals[corner[2]]
                    let order = simd_dot(face, look) >= 0 ? corner : [corner[0], corner[2], corner[1]]
                    mesh.triangles += order.map { UInt32($0) }
                }
            }
        }
        return mesh
    }
}

// MARK: - The maker's model

/// Reads the maker's own 3D model, when this build has it. It is not part of the repository.
enum WatchModelFile {
    static let parts = 3 // body, screen, band

    /// `WMSH`, part count, then for each part: counts, positions, normals, texture points and triangles. Nil when malformed.
    static func decode(_ data: Data) -> [WatchMesh]? {
        var position = 4
        func values<T>(_ type: T.Type, _ count: Int) -> [T]? {
            let size = count * MemoryLayout<T>.stride
            guard count >= 0, size <= data.count - position else { return nil }
            defer { position += size }
            return [T](unsafeUninitializedCapacity: count) { target, used in
                data.copyBytes(to: UnsafeMutableRawBufferPointer(target), from: position..<(position + size))
                used = count
            }
        }
        let data = Data(data)
        guard data.count > 8, data.prefix(4) == Data("WMSH".utf8), let count = values(UInt32.self, 1)?.first, count == parts else { return nil }
        var meshes: [WatchMesh] = []
        for _ in 0..<count {
            guard let sizes = values(UInt32.self, 2), sizes.allSatisfy({ (1...1_000_000).contains($0) }), sizes[1] % 3 == 0,
                  let positions = values(Float.self, Int(sizes[0]) * 3), let normals = values(Float.self, Int(sizes[0]) * 3),
                  let uvs = values(Float.self, Int(sizes[0]) * 2), let triangles = values(UInt32.self, Int(sizes[1])),
                  triangles.allSatisfy({ $0 < sizes[0] }) else { return nil }
            func triples(_ flat: [Float]) -> [SIMD3<Float>] {
                stride(from: 0, to: flat.count, by: 3).map { [flat[$0], flat[$0 + 1], flat[$0 + 2]] }
            }
            meshes.append(WatchMesh(positions: triples(positions), normals: triples(normals),
                                    uvs: stride(from: 0, to: uvs.count, by: 2).map { [uvs[$0], uvs[$0 + 1]] }, triangles: triangles))
        }
        return position == data.count ? meshes : nil
    }

    static func load(from bundle: Bundle = .main) -> [WatchMesh]? {
        bundle.url(forResource: "watch", withExtension: "mesh").flatMap { try? Data(contentsOf: $0) }.flatMap(decode)
    }
}

// MARK: - Movement

/// How the watch is turned. Pure: dragging is limited, letting go brings it back, waiting makes it sway.
struct WatchTurn: Equatable {
    static let restYaw = -0.42, restPitch = 0.12
    static let maxPitch = 0.5
    private(set) var yaw = 0.0
    private(set) var pitch = 0.0
    private var yawSpeed = 0.0, pitchSpeed = 0.0, clock = 0.0
    private var dragging = false

    /// Points moved since the drag began.
    mutating func drag(x: Double, y: Double) {
        dragging = true
        yaw = x * 0.011
        pitch = min(max(y * 0.007, -Self.maxPitch), Self.maxPitch)
        (yawSpeed, pitchSpeed) = (0, 0)
    }

    mutating func release() {
        dragging = false
        yaw = yaw.remainder(dividingBy: 2 * .pi)
    }

    mutating func step(_ time: Double, sways: Bool) {
        guard !dragging else { return }
        // A long pause must not make the spring jump
        let time = min(max(time, 0), 1 / 30)
        yawSpeed += (-55 * yaw - 9 * yawSpeed) * time
        pitchSpeed += (-55 * pitch - 9 * pitchSpeed) * time
        yaw += yawSpeed * time
        pitch += pitchSpeed * time
        if sways { clock += time }
    }

    var angles: (yaw: Double, pitch: Double) {
        (Self.restYaw + yaw + 0.14 * sin(clock * 0.9), Self.restPitch + pitch + 0.03 * sin(clock * 0.6))
    }
}

// MARK: - Scene

@MainActor
final class WatchScene: ObservableObject {
    enum Failure: Error { case picture }

    private let root = Entity()
    private var metalParts: [ModelEntity] = []
    private var band: ModelEntity?
    private var screen: ModelEntity?
    private var updates: EventSubscription?
    /// Body and band of the maker's model, painted with its own pictures.
    private var original: [ModelEntity] = []
    /// How far the camera stands: the maker's model has its band closed and is deeper.
    var distance: Float { original.isEmpty ? 7.15 : 9.1 }
    private(set) var turn = WatchTurn()
    /// On screen, in front and allowed to move.
    var moves = false

    /// False while scrolled away: nothing is drawn then, and it is back at once.
    var shown: Bool {
        get { root.isEnabled }
        set { root.isEnabled = newValue }
    }

    /// Builds the watch once. Throws when this device cannot make a part of it.
    func build(color: WatchColor, showing face: WatchScreen) throws -> Entity {
        guard root.children.isEmpty else { return root }
        let body = Entity()
        root.addChild(body)

        func add(_ mesh: WatchMesh, _ material: any RealityKit.Material) throws -> ModelEntity {
            let part = ModelEntity(mesh: try Self.resource(mesh), materials: [material])
            body.addChild(part)
            return part
        }
        if let parts = WatchModelFile.load(), let paint = try? Self.original(color) {
            body.position.z = 1.4
            original = [try add(parts[0], paint), try add(parts[2], paint)]
            screen = try add(parts[1], try Self.lit(face))
            try light()
            root.orientation = orientation
            return root
        }
        // Turns around the middle of the band and not around the glass
        body.position.z = 0.45
        let metal = Self.metal(color)
        metalParts = [try add(WatchGeometry.body(), metal)]
        for right in [true, false] { for top in [true, false] { metalParts.append(try add(WatchGeometry.lug(right: right, top: top), metal)) } }
        for degrees in [Float(30), -30] { metalParts.append(try add(WatchGeometry.button(degrees: degrees), metal)) }
        band = try add(WatchGeometry.band(), Self.silicone(color))

        var red = PhysicallyBasedMaterial()
        red.baseColor = .init(tint: UIColor(red: 0.85, green: 0.10, blue: 0.12, alpha: 1))
        red.roughness = 0.4
        red.metallic = 0.2
        _ = try add(WatchGeometry.accent(degrees: 30), red)

        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: UIColor(white: 0.01, alpha: 1))
        glass.roughness = 0.08
        glass.metallic = 0.0
        glass.clearcoat = 1.0
        _ = try add(WatchGeometry.glass(), glass)
        screen = try add(WatchGeometry.screen(), try Self.lit(face))

        try light()
        root.orientation = orientation
        return root
    }

    func paint(_ color: WatchColor) {
        if !original.isEmpty, let paint = try? Self.original(color) {
            for part in original { part.model?.materials = [paint] }
            return
        }
        for part in metalParts { part.model?.materials = [Self.metal(color)] }
        band?.model?.materials = [Self.silicone(color)]
    }

    func show(_ face: WatchScreen) {
        guard let screen, let material = try? Self.lit(face) else { return }
        screen.model?.materials = [material]
    }

    func start(in content: RealityViewCameraContent) {
        updates = content.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            guard let self, self.shown else { return }
            self.turn.step(event.deltaTime, sways: self.moves)
            let next = self.orientation
            if self.root.orientation != next { self.root.orientation = next }
        }
    }

    func drag(_ move: CGPoint) { turn.drag(x: move.x, y: move.y) }
    func release() { turn.release() }

    private var orientation: simd_quatf {
        let angles = turn.angles
        return simd_quatf(angle: Float(angles.pitch), axis: [1, 0, 0]) * simd_quatf(angle: Float(angles.yaw), axis: [0, 1, 0])
    }

    /// A photo studio drawn in code: metal needs something to reflect.
    private func light() throws {
        let size = CGSize(width: 512, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let studio = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.20, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.42, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 70))
            UIColor.white.setFill()
            for box in [CGRect(x: 60, y: 40, width: 90, height: 95), CGRect(x: 300, y: 30, width: 50, height: 130),
                        CGRect(x: 210, y: 15, width: 60, height: 30), CGRect(x: 430, y: 60, width: 40, height: 80)] {
                UIBezierPath(roundedRect: box, cornerRadius: 12).fill()
            }
        }
        guard let picture = studio.cgImage else { throw Failure.picture }
        let lamp = Entity()
        lamp.components.set(ImageBasedLightComponent(source: .single(try EnvironmentResource(equirectangular: picture)), intensityExponent: 0.6))
        root.addChild(lamp)
        func receive(_ entity: Entity) {
            if entity is ModelEntity { entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: lamp)) }
            entity.children.forEach(receive)
        }
        receive(root)
        // The lamp turns with the watch unless told otherwise
        lamp.components[ImageBasedLightComponent.self]?.inheritsRotation = false
    }

    private static func resource(_ mesh: WatchMesh) throws -> MeshResource {
        var descriptor = MeshDescriptor(name: "watch")
        descriptor[MeshBuffers.positions] = MeshBuffer(mesh.positions)
        descriptor[MeshBuffers.normals] = MeshBuffer(mesh.normals)
        descriptor[MeshBuffers.textureCoordinates] = MeshBuffer(mesh.uvs)
        descriptor.primitives = .triangles(mesh.triangles)
        return try MeshResource.generate(from: [descriptor])
    }

    private static func original(_ color: WatchColor) throws -> PhysicallyBasedMaterial {
        func picture(_ name: String, _ semantic: TextureResource.Semantic) throws -> MaterialParameters.Texture {
            guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { throw Failure.picture }
            return .init(try TextureResource.load(contentsOf: url, options: .init(semantic: semantic)))
        }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(texture: try picture("watch-\(color.rawValue)", .color))
        material.metallic = .init(texture: try picture("watch-metal", .raw))
        material.roughness = .init(texture: try picture("watch-rough", .raw))
        return material
    }

    private static func metal(_ color: WatchColor) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color.metal)
        material.metallic = .init(floatLiteral: color == .black ? 0.75 : 0.95)
        material.roughness = .init(floatLiteral: color == .black ? 0.42 : 0.32)
        return material
    }

    private static func silicone(_ color: WatchColor) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color.band)
        material.metallic = 0.0
        material.roughness = 0.72
        return material
    }

    /// The screen gives its own light, so it is not shaded.
    private static func lit(_ face: WatchScreen) throws -> UnlitMaterial {
        let renderer = ImageRenderer(content: WatchFace(screen: face).frame(width: 396, height: 396))
        renderer.scale = 2
        renderer.isOpaque = true
        guard let picture = renderer.cgImage else { throw Failure.picture }
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(texture: .init(try TextureResource(image: picture, options: .init(semantic: .color))))
        return material
    }
}

// MARK: - Views

/// What the watch shows in the middle.
struct WatchScreen: Equatable {
    var time: Date
    var steps: Int?
    /// Weather outside, when known.
    var celsius: Double?
}

/// The home of the watch app, as it looks on the wrist: eight circles around a large one. Pure numbers, in parts of the screen.
enum WatchFaceLayout {
    static let radius = 0.372, circle = 0.25, middle = 0.45

    struct Action: Identifiable {
        let name: String
        let image: String
        let rgb: UInt32
        var id: String { name }
    }

    /// Clockwise from the top.
    static let actions = [
        Action(name: "Call", image: "phone.fill", rgb: 0x15803D), Action(name: "Music", image: "music.note", rgb: 0xBE185D),
        Action(name: "Weather", image: "cloud.sun.fill", rgb: 0x0369A1), Action(name: "Maps", image: "map.fill", rgb: 0x1D4ED8),
        Action(name: "Camera", image: "camera.fill", rgb: 0x7C3AED), Action(name: "Find", image: "iphone.radiowaves.left.and.right", rgb: 0xB45309),
        Action(name: "Calendar", image: "calendar", rgb: 0xB91C1C), Action(name: "More", image: "square.grid.2x2.fill", rgb: 0x52525B)
    ]

    /// From the center, down is positive.
    static func spot(_ index: Int) -> CGPoint {
        let angle = Double(index) / Double(actions.count) * 2 * .pi
        return CGPoint(x: radius * sin(angle), y: -radius * cos(angle))
    }
}

struct WatchFace: View {
    let screen: WatchScreen

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height), circle = side * WatchFaceLayout.circle, middle = side * WatchFaceLayout.middle
            ZStack {
                Color.black
                ForEach(Array(WatchFaceLayout.actions.enumerated()), id: \.element.id) { index, action in
                    let spot = WatchFaceLayout.spot(index)
                    VStack(spacing: circle * 0.04) {
                        Image(systemName: action.image).font(.system(size: circle * 0.34))
                        Text(action.name).font(.system(size: circle * 0.17, weight: .medium))
                    }
                    .frame(width: circle, height: circle)
                    .background(Color(hex: action.rgb), in: Circle())
                    .offset(x: side * spot.x, y: side * spot.y)
                }
                VStack(spacing: middle * 0.02) {
                    Text(screen.time, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute()).font(.system(size: middle * 0.29, weight: .bold))
                    Text("\(screen.steps.map { $0.formatted() } ?? "–") steps").font(.system(size: middle * 0.125, weight: .medium))
                    if let celsius = screen.celsius {
                        Text(HomeFunction.degrees(celsius)).font(.system(size: middle * 0.125, weight: .medium))
                    }
                }
                .frame(width: middle, height: middle)
                .background(Color(hex: 0x18181B), in: Circle())
                .overlay(Circle().strokeBorder(Color(hex: 0x22C55E), lineWidth: middle * 0.034))
            }
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(width: space.size.width, height: space.size.height)
        }
        .environment(\.dynamicTypeSize, .large)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The same watch seen from the front, while the 3D one loads or when it cannot.
struct FlatWatch: View {
    let screen: WatchScreen
    let color: WatchColor

    var body: some View {
        GeometryReader { space in
            // As large as the 3D one: the view is 3.1 case radii tall
            let unit = min(space.size.width, space.size.height) / 3.1
            ZStack {
                RoundedRectangle(cornerRadius: unit * 0.2).fill(Color(color.band)).frame(width: unit * 0.92, height: unit * 2.8)
                ForEach([1.0, -1.0], id: \.self) { side in
                    Capsule().fill(Color(color.metal)).frame(width: unit * 0.16, height: unit * 0.36)
                        .rotationEffect(.degrees(side * -30)).offset(x: unit * 0.9, y: unit * -0.52 * side)
                }
                Circle().fill(Color(color.metal).gradient).frame(width: unit * 2, height: unit * 2)
                Circle().fill(.black).frame(width: unit * 1.86, height: unit * 1.86)
                WatchFace(screen: screen).frame(width: unit * 1.56, height: unit * 1.56).clipShape(Circle())
            }
            .frame(width: space.size.width, height: space.size.height)
        }
    }
}

/// The watch in 3D. Drag sideways to turn it.
struct WatchModelView: View {
    let screen: WatchScreen
    let color: WatchColor
    @StateObject private var scene = WatchScene()
    @State private var failed = false
    @State private var visible = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if failed {
                FlatWatch(screen: screen, color: color)
            } else {
                RealityView { content in
                    do {
                        content.camera = .virtual
                        content.add(try scene.build(color: color, showing: screen))
                        let camera = PerspectiveCamera()
                        camera.camera.fieldOfViewInDegrees = 26
                        camera.position = [0, 0, scene.distance]
                        content.add(camera)
                        scene.start(in: content)
                    } catch {
                        failed = true
                    }
                } placeholder: {
                    FlatWatch(screen: screen, color: color)
                }
                .gesture(TurnGesture(changed: scene.drag, ended: scene.release))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Your watch, \(color.title.lowercased())")
        .accessibilityAddTraits(.isImage)
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0; scene.shown = $0 }
        .onAppear { visible = true; scene.shown = true }
        .onDisappear { visible = false }
        .onChange(of: visible && phase == .active && !still, initial: true) { _, moves in scene.moves = moves }
        .onChange(of: color) { _, color in scene.paint(color) }
        .onChange(of: screen) { _, screen in scene.show(screen) }
    }
}

/// Starts only with a sideways drag, so the page still scrolls from here.
private struct TurnGesture: UIGestureRecognizerRepresentable {
    let changed: (CGPoint) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: changed(recognizer.translation(in: recognizer.view))
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}
