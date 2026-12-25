import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

/// Shares a preallocated buffer between rows that never write the same element.
struct SharedBuffer<Element>: @unchecked Sendable {
    let base: UnsafeMutablePointer<Element>
    let count: Int

    init(repeating value: Element, count: Int) {
        base = .allocate(capacity: count)
        base.initialize(repeating: value, count: count)
        self.count = count
    }

    var array: [Element] { Array(UnsafeBufferPointer(start: base, count: count)) }

    func release() {
        base.deinitialize(count: count)
        base.deallocate()
    }
}

/// Pinhole camera in the app's axes: x right, y up, z away from the recording camera.
struct FixtureCamera {
    var position = SIMD3<Float>()
    var right = SIMD3<Float>(1, 0, 0)
    var up = SIMD3<Float>(0, 1, 0)
    var forward = SIMD3<Float>(0, 0, 1)
}

struct FixtureView {
    let width: Int
    let height: Int
    /// Display colours (non-linear sRGB) in 0...1.
    let color: [SIMD3<Float>]
    /// Distance along the viewing direction, in metres.
    let depth: [Float]
    /// Whether the recording camera at the origin saw the surface of this pixel.
    let recorded: [Bool]
    /// Whether that surface lies inside the recorded frame, seen or hidden behind something.
    let framed: [Bool]
}

/// A synthetic classroom without people. Every surface is known exactly, so moved views, depth
/// and the areas the recording never saw are ground truth instead of estimates.
struct ClassroomFixture: Sendable {
    /// Rooms of different depth, so that no fixed depth assumption fits all of them.
    enum Room: String, CaseIterable, Sendable {
        case classroom, seminar, hall

        /// Half the width, distance of the front wall, and the first edge of each desk row.
        var plan: (halfWidth: Float, wall: Float, rows: [Float], columns: [Float]) {
            switch self {
            case .classroom: return (3.5, 8, [2.5, 3.9, 5.3], [-2.15, 0.05, 2.2])
            case .seminar: return (2.7, 5, [1.9, 3.1], [-1.5, 0.1, 1.65])
            case .hall: return (5, 13, [3.2, 4.8, 6.4, 8, 9.6], [-3.6, -1.7, 0.2, 2.1, 4])
            }
        }
    }

    /// Boxes that stand together, tested through their common bounds first.
    private struct Group: Sendable {
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        var boxes: [Box] = []
    }

    private struct Box: Sendable {
        let low: SIMD3<Float>
        let high: SIMD3<Float>
        let material: Int
    }

    private struct Hit {
        var distance = Float.infinity
        var normal = SIMD3<Float>()
        var material = 0
    }

    let tangent: SIMD2<Float>
    private let groups: [Group]
    private let globe: SIMD4<Float>
    private let lights: [SIMD3<Float>]
    private let halfWidth: Float
    private let wall: Float

    /// `tangent` holds the tangents of half the horizontal and vertical field of view.
    init(tangent: SIMD2<Float>, room: Room = .classroom) {
        self.tangent = tangent
        let plan = room.plan, wall = plan.wall, side = plan.halfWidth
        halfWidth = side
        self.wall = wall
        globe = SIMD4(1.15, -0.55, wall - 1.5, 0.2)
        lights = [SIMD3(-0.45 * side, 1.42, wall * 0.375), SIMD3(0.48 * side, 1.42, wall * 0.65)]
        var groups: [Group] = []
        func add(_ low: SIMD3<Float>, _ high: SIMD3<Float>, _ material: Int) {
            groups[groups.count - 1].boxes.append(Box(low: low, high: high, material: material))
            groups[groups.count - 1].low = simd_min(groups[groups.count - 1].low, low)
            groups[groups.count - 1].high = simd_max(groups[groups.count - 1].high, high)
        }
        func furniture(x: Float, z: Float, index: Int) {
            groups.append(Group())
            add([x - 0.65, -0.8, z], [x + 0.65, -0.75, z + 0.55], 1)
            for (dx, dz) in [(-0.62, 0.03), (0.58, 0.03), (-0.62, 0.48), (0.58, 0.48)] as [(Float, Float)] {
                add([x + dx, -1.5, z + dz], [x + dx + 0.04, -0.8, z + dz + 0.04], 2)
            }
            for (side, dx) in [(0, -0.33), (1, 0.33)] as [(Int, Float)] where (index + side) % 4 != 3 {
                let cx = x + dx
                add([cx - 0.2, -1.07, z - 0.38], [cx + 0.2, -1.03, z], 3 + (index + side) % 2)
                add([cx - 0.2, -0.95, z - 0.42], [cx + 0.2, -0.62, z - 0.38], 3 + (index + side) % 2)
                for (lx, lz) in [(-0.19, -0.4), (0.16, -0.4), (-0.19, -0.04), (0.16, -0.04)] as [(Float, Float)] {
                    add([cx + lx, -1.5, z + lz], [cx + lx + 0.03, -1.07, z + lz + 0.03], 2)
                }
            }
            add([x - 0.42, -0.75, z + 0.15], [x - 0.18, -0.71, z + 0.45], 5 + index % 3)
            if index % 2 == 0 { add([x + 0.2, -0.75, z + 0.25], [x + 0.27, -0.54, z + 0.32], 6) }
        }
        var index = 0
        for z in plan.rows {
            for x in plan.columns {
                furniture(x: x, z: z, index: index)
                index += 1
            }
        }
        groups.append(Group())
        add([-2.1, -0.35, wall - 0.07], [1.9, 0.95, wall], 8)
        add([-2.15, -0.42, wall - 0.15], [1.95, -0.35, wall], 2)
        groups.append(Group())
        add([0.7, -1.5, wall - 1.7], [2.2, -0.75, wall - 1.15], 1)
        groups.append(Group())
        add([-side, -1.5, wall * 0.575], [-side + 0.55, 0.55, wall * 0.825], 9)
        groups.append(Group())
        add([side - 0.75, -1.5, wall - 0.7], [side, 0.3, wall], 9)
        if room != .hall {
            // A chair back close to the camera opens the largest unrecorded area.
            groups.append(Group())
            add([-0.95, -0.72, 1.5], [-0.5, -0.36, 1.54], 4)
            add([-0.95, -1.5, 1.5], [-0.91, -0.72, 1.54], 2)
            add([-0.54, -1.5, 1.5], [-0.5, -0.72, 1.54], 2)
        }
        self.groups = groups
    }

    // MARK: Views

    func render(_ camera: FixtureCamera, width: Int, height: Int, samples: Int) -> FixtureView {
        let color = SharedBuffer(repeating: SIMD3<Float>(), count: width * height)
        let depth = SharedBuffer(repeating: Float(0), count: width * height)
        let recorded = SharedBuffer(repeating: false, count: width * height), framed = SharedBuffer(repeating: false, count: width * height)
        defer { color.release(); depth.release(); recorded.release(); framed.release() }
        DispatchQueue.concurrentPerform(iterations: height) { row in
            for column in 0..<width {
                var sum = SIMD3<Float>()
                for sampleRow in 0..<samples {
                    for sampleColumn in 0..<samples {
                        let offset = SIMD2(Float(sampleColumn) + 0.5, Float(sampleRow) + 0.5) / Float(samples)
                        let ray = direction(camera, column: Float(column) + offset.x, row: Float(row) + offset.y,
                                            width: width, height: height)
                        let hit = nearest(from: camera.position, along: ray)
                        sum += shade(camera.position + hit.distance * ray, hit: hit, jitter: offset)
                    }
                }
                let index = row * width + column
                color.base[index] = Self.encode(sum / Float(samples * samples))
                let ray = direction(camera, column: Float(column) + 0.5, row: Float(row) + 0.5, width: width, height: height)
                let hit = nearest(from: camera.position, along: ray)
                // Rays have unit length along `forward`, so the distance is the camera depth.
                depth.base[index] = hit.distance
                let point = camera.position + hit.distance * ray
                framed.base[index] = isFramed(point)
                recorded.base[index] = framed.base[index] && isUnobstructed(point)
            }
        }
        return FixtureView(width: width, height: height, color: color.array, depth: depth.array, recorded: recorded.array, framed: framed.array)
    }

    private func direction(_ camera: FixtureCamera, column: Float, row: Float, width: Int, height: Int) -> SIMD3<Float> {
        let x = (2 * column / Float(width) - 1) * tangent.x
        let y = (1 - 2 * row / Float(height)) * tangent.y
        return camera.forward + x * camera.right + y * camera.up
    }

    private func isFramed(_ point: SIMD3<Float>) -> Bool {
        point.z > 0.05 && abs(point.x) <= point.z * tangent.x && abs(point.y) <= point.z * tangent.y
    }

    private func isUnobstructed(_ point: SIMD3<Float>) -> Bool {
        nearest(from: SIMD3(), along: point / point.z).distance > point.z * 0.998
    }

    // MARK: Surfaces

    private func nearest(from origin: SIMD3<Float>, along ray: SIMD3<Float>) -> Hit {
        var best = Hit()
        let inverse = 1 / ray
        // The room itself is a box seen from inside.
        let wallDistances = simd_max((SIMD3<Float>(-halfWidth, -1.5, -1) - origin) * inverse, (SIMD3<Float>(halfWidth, 1.5, wall) - origin) * inverse)
        let shell = wallDistances.min()
        best.distance = shell
        if shell == wallDistances.x {
            best.normal = SIMD3(ray.x > 0 ? -1 : 1, 0, 0)
            best.material = ray.x > 0 ? 12 : 11
        } else if shell == wallDistances.y {
            best.normal = SIMD3(0, ray.y > 0 ? -1 : 1, 0)
            best.material = ray.y > 0 ? 13 : 10
        } else {
            best.normal = SIMD3(0, 0, ray.z > 0 ? -1 : 1)
            best.material = 11
        }
        for group in groups {
            let a = (group.low - origin) * inverse, b = (group.high - origin) * inverse
            guard simd_max(simd_min(a, b).max(), 0) <= min(best.distance, simd_max(a, b).min()) else { continue }
            for box in group.boxes {
                let a = (box.low - origin) * inverse, b = (box.high - origin) * inverse
                let near = simd_min(a, b), entry = near.max()
                guard entry <= simd_max(a, b).min(), entry > 0.0005, entry < best.distance else { continue }
                best.distance = entry
                best.material = box.material
                if entry == near.x {
                    best.normal = SIMD3(ray.x > 0 ? -1 : 1, 0, 0)
                } else {
                    best.normal = entry == near.y ? SIMD3(0, ray.y > 0 ? -1 : 1, 0) : SIMD3(0, 0, ray.z > 0 ? -1 : 1)
                }
            }
        }
        let center = SIMD3(globe.x, globe.y, globe.z), offset = origin - center
        let a = simd_dot(ray, ray), b = simd_dot(offset, ray), c = simd_dot(offset, offset) - globe.w * globe.w
        let discriminant = b * b - a * c
        if discriminant > 0 {
            let distance = (-b - discriminant.squareRoot()) / a
            if distance > 0.0005, distance < best.distance {
                best = Hit(distance: distance, normal: (offset + distance * ray) / globe.w, material: 7)
            }
        }
        return best
    }

    /// Linear light. Two soft ceiling lights, window light from the right, bounced ambient light.
    private func shade(_ point: SIMD3<Float>, hit: Hit, jitter: SIMD2<Float>) -> SIMD3<Float> {
        let albedo = texture(point, normal: hit.normal, material: hit.material)
        if hit.material == 12, albedo.x > 1 { return albedo }
        var light = SIMD3<Float>(0.30, 0.31, 0.33) * (0.75 + 0.25 * hit.normal.y)
        light += SIMD3(0.20, 0.23, 0.28) * max(0, hit.normal.x)
        for center in lights {
            let target = center + SIMD3(jitter.x - 0.5, 0, jitter.y - 0.5) * SIMD3(1.1, 0, 0.5)
            let path = target - point, distance = simd_length(path), towards = path / distance
            let facing = simd_dot(hit.normal, towards)
            guard facing > 0, nearest(from: point + hit.normal * 0.002, along: towards).distance > distance * 0.995 else { continue }
            light += SIMD3(1, 0.95, 0.86) * facing * 3.2 / (1.2 + distance * distance)
        }
        return albedo * light
    }

    private func texture(_ point: SIMD3<Float>, normal: SIMD3<Float>, material: Int) -> SIMD3<Float> {
        let grain = Self.noise(point * 40) * 0.5 + Self.noise(point * 9) * 0.5
        switch material {
        case 1: // Wood
            let rings = sin(point.x * 7 + Self.noise(point * SIMD3(3, 20, 26)) * 7) * 0.5 + 0.5
            return SIMD3(0.52, 0.36, 0.20) * (0.72 + 0.35 * rings + 0.15 * grain)
        case 2: return SIMD3(repeating: 0.16) * (0.9 + 0.2 * grain)
        case 3: return SIMD3(0.12, 0.25, 0.46) * (0.85 + 0.3 * grain)
        case 4: return SIMD3(0.55, 0.16, 0.12) * (0.85 + 0.3 * grain)
        case 5: return (fract(point.z * 28) < 0.3 ? SIMD3(0.75, 0.72, 0.62) : SIMD3(0.65, 0.42, 0.10)) * (0.9 + 0.2 * grain)
        case 6: return SIMD3(0.12, 0.42, 0.28) * (0.8 + 0.4 * grain)
        case 7:
            return Self.noise(point * 9 + 4) > 0.52 ? SIMD3(0.28, 0.42, 0.16) : SIMD3(0.10, 0.24, 0.48)
        case 8: // Chalk on a board
            let line = fract(point.y * 6.5), word = Self.noise(SIMD3(point.x * 24, floor(point.y * 6.5) * 9, 1))
            let chalk = line > 0.35 && line < 0.62 && word > 0.5 && abs(point.x + 0.2) < 1.5
            return chalk ? SIMD3(0.72, 0.74, 0.70) : SIMD3(0.045, 0.13, 0.085) * (0.8 + 0.5 * grain)
        case 9:
            let gap = min(fract(point.z * 1.5), fract(point.y * 1.45 + 0.2)) < 0.025
            return (gap ? SIMD3(repeating: 0.12) : SIMD3(0.50, 0.47, 0.40)) * (0.88 + 0.24 * grain)
        case 10: // Tiled floor
            let tile = SIMD2(point.x, point.z) / 0.5, cell = floor(tile), within = tile - cell
            let joint = min(within.x, within.y) < 0.025
            let tone = 0.85 + 0.3 * Self.noise(SIMD3(cell.x * 3.7, cell.y * 5.3, 2))
            return joint ? SIMD3(repeating: 0.17) : SIMD3(0.36, 0.37, 0.35) * tone * (0.85 + 0.3 * grain)
        case 11: // Wall with posters
            if normal.x > 0, point.y > -0.2, point.y < 0.9, fract(point.z / 1.3) > 0.25 {
                let sheet = floor(point.z / 1.3)
                let stripes = fract(point.y * 9 + sheet * 0.3) < 0.4 && Self.noise(SIMD3(point.z * 18, sheet, 3)) > 0.35
                return stripes ? SIMD3(0.12, 0.13, 0.18) : SIMD3(0.72, 0.55 + 0.05 * sheet, 0.32)
            }
            return SIMD3(0.66, 0.65, 0.60) * (0.93 + 0.14 * grain)
        case 12: // Windows
            let pane = fract(point.z / 1.6)
            if point.y > -0.45, point.y < 1.15, pane > 0.1, abs(pane - 0.55) > 0.02 {
                return SIMD3(1.15, 1.25, 1.35) * (0.86 + 0.3 * Self.noise(SIMD3(point.y * 2.5, point.z * 2, 7)))
            }
            return SIMD3(0.66, 0.65, 0.60) * (0.93 + 0.14 * grain)
        default: return SIMD3(repeating: 0.74) * (0.95 + 0.1 * grain)
        }
    }

    private static func noise(_ point: SIMD3<Float>) -> Float {
        let cell = floor(point), t = point - cell, blend = t * t * (3 - 2 * t)
        func corner(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
            var hash = UInt32(bitPattern: (Int32(cell.x) &+ x) &* 374_761_393 &+ (Int32(cell.y) &+ y) &* 668_265_263 &+ (Int32(cell.z) &+ z) &* 1_274_126_177)
            hash = (hash ^ (hash >> 13)) &* 1_103_515_245
            return Float((hash ^ (hash >> 16)) & 0xFFFF) / 65_535
        }
        func mix(_ a: Float, _ b: Float, _ amount: Float) -> Float { a + (b - a) * amount }
        let near = mix(mix(corner(0, 0, 0), corner(1, 0, 0), blend.x), mix(corner(0, 1, 0), corner(1, 1, 0), blend.x), blend.y)
        let far = mix(mix(corner(0, 0, 1), corner(1, 0, 1), blend.x), mix(corner(0, 1, 1), corner(1, 1, 1), blend.x), blend.y)
        return mix(near, far, blend.z)
    }

    private static func encode(_ linear: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(encode(linear.x), encode(linear.y), encode(linear.z))
    }

    static func encode(_ linear: Float) -> Float {
        let value = min(1, max(0, linear))
        return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    static func decode(_ display: Float) -> Float {
        display <= 0.04045 ? display / 12.92 : pow((display + 0.055) / 1.055, 2.4)
    }
}

private func fract(_ value: Float) -> Float { value - value.rounded(.down) }

// MARK: Images

func makeImage(_ color: [SIMD3<Float>], width: Int, height: Int) -> CGImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for (index, value) in color.enumerated() {
        for channel in 0..<3 { bytes[index * 4 + channel] = UInt8(min(255, max(0, value[channel] * 255 + 0.5))) }
    }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                   bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func writeImage(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination), "Could not write \(url.lastPathComponent)")
}
