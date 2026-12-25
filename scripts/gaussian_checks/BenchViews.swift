import CoreGraphics
import ExperimentalResearch
import Foundation
import simd

/// Command line of the checks: compiled depth model, compiled SHARP model or "-", output folder
/// or "-", and optionally "processor" where no accelerator is reachable.
struct BenchModels {
    let models: GaussianModels
    let output: String?

    init(arguments: [String]) {
        precondition(arguments.count >= 3, "Expected depth model, SHARP model or -, output folder or -")
        var urls = [GaussianModel.depth: URL(fileURLWithPath: arguments[0])]
        if arguments[1] != "-" { urls[.sharp] = URL(fileURLWithPath: arguments[1]) }
        models = GaussianModels(urls: urls, processorOnly: arguments.dropFirst(3).contains("processor"))
        output = arguments[2] == "-" ? nil : arguments[2]
    }
}

/// Ends a check with its reason. Optimized builds drop the message of a failed `precondition`.
func require(_ condition: Bool, _ message: @autoclosure () -> String) {
    guard !condition else { return }
    fflush(stdout)
    FileHandle.standardError.write(Data("FAILED: \(message())\n".utf8))
    exit(1)
}

/// Whether `drawn` shows a feature: where the reference pictures with and without it differ
/// visibly, it must be clearly closer to the one with it. Needs no limit tuned to a scene.
func showsFeature(_ drawn: [SIMD3<Float>], with: [SIMD3<Float>], without: [SIMD3<Float>]) -> (pixels: Int, passes: Bool) {
    var pixels = 0, own: Float = 0, other: Float = 0
    for index in drawn.indices where abs(with[index] - without[index]).max() > 0.05 {
        pixels += 1
        own += simd_reduce_add(abs(drawn[index] - with[index]))
        other += simd_reduce_add(abs(drawn[index] - without[index]))
    }
    return (pixels, pixels >= 100 && own < other / 3)
}

func meanDifference(_ first: [SIMD3<Float>], _ second: [SIMD3<Float>]) -> Double {
    zip(first, second).reduce(0.0) { $0 + Double(simd_reduce_add(abs($1.0 - $1.1))) } / Double(first.count * 3)
}

/// One synthetic room as a recorded frame, and what the production models make of it.
struct BenchRoom {
    /// 35 mm equivalent of the synthetic camera, close to a phone's main lens.
    static let focalLength35mm: Float = 27

    let fixture: ClassroomFixture
    let truth: FixtureView
    let frame: CGImage
    let scenes: [(model: GaussianModel, scene: SplatScene)]

    init(_ room: ClassroomFixture.Room, models: GaussianModels, width: Int = 1920, height: Int = 1080) async throws {
        let aspectRatio = Float(width) / Float(height)
        fixture = ClassroomFixture(tangent: GaussianLens(aspectRatio: aspectRatio, focalLength35mm: Self.focalLength35mm).tangent, room: room)
        truth = fixture.render(FixtureCamera(), width: width, height: height, samples: 2)
        frame = makeImage(truth.color, width: width, height: height)
        let light = SampledImage(width: width, height: height, pixels: truth.color.map {
            SIMD3(ClassroomFixture.decode($0.x), ClassroomFixture.decode($0.y), ClassroomFixture.decode($0.z))
        })
        var scenes: [(GaussianModel, SplatScene)] = []
        for (model, url) in models.urls.sorted(by: { $0.key == .depth && $1.key != .depth }) {
            let single = GaussianModels(urls: [model: url], processorOnly: models.processorOnly)
            let (scene, used) = try await GaussianFrameGenerator.makeScene(from: frame, focalLength35mm: Self.focalLength35mm, models: single)
            precondition(used == model)
            scenes.append((model, SplatScene(scene, source: light)))
        }
        self.scenes = scenes
    }
}

/// Cameras of the render check, and whether amber marking is on.
let renderCameras: [(label: String, camera: GaussianCamera, marks: Bool)] = [
    ("source", GaussianCamera(), false), ("side", GaussianCamera(horizontal: 0.1), false),
    ("orbit", GaussianCamera(dolly: 0.05, yawDegrees: 5, pitchDegrees: 4), false),
    ("marked", GaussianCamera(horizontal: -0.1, yawDegrees: -5), true)
]

extension FixtureCamera {
    init(_ camera: GaussianCamera) {
        let frame = GaussianViewFrame(camera: camera)
        self.init(position: frame.position, right: frame.right, up: frame.up, forward: frame.forward)
    }
}

/// Display colours of a picture scaled to `width` × `height`.
func pixels(of image: CGImage, width: Int, height: Int) -> [SIMD3<Float>] {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { target in
        let context = CGContext(data: target.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return (0..<width * height).map { SIMD3(Float(bytes[$0 * 4]), Float(bytes[$0 * 4 + 1]), Float(bytes[$0 * 4 + 2])) / 255 }
}

/// Physical camera moves in metres and degrees, the same for every method.
private let benchViews: [(name: String, move: SIMD3<Float>, yaw: Float, pitch: Float)] = [
    ("source", [0, 0, 0], 0, 0),
    ("left", [-0.35, 0, 0], 0, 0),
    ("right", [0.35, 0, 0], 0, 0),
    ("higher", [0, 0.3, 0], 0, 0),
    ("closer", [0, 0, 0.3], 0, 0),
    ("orbit", [0, 0, 0], 5, 4)
]

/// The ray-traced views, rendered once and shared by every method and setting.
struct BenchTruth {
    let views: [(name: String, camera: FixtureCamera, truth: FixtureView)]

    init(room: ClassroomFixture, width: Int = 960, height: Int = 540) {
        views = benchViews.map { view in
            let yaw = view.yaw * .pi / 180, pitch = view.pitch * .pi / 180, focus: Float = 4
            var camera = FixtureCamera()
            camera.right = SIMD3(cos(yaw), 0, sin(yaw))
            camera.up = SIMD3(-sin(yaw) * sin(pitch), cos(pitch), cos(yaw) * sin(pitch))
            camera.forward = SIMD3(-sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
            camera.position = SIMD3(0, 0, focus) - focus * camera.forward + view.move
            return (view.name, camera, room.render(camera, width: width, height: height, samples: 2))
        }
    }
}

/// Compares every view with the ray-traced room and prints one line per view, or only the mean.
/// `scale` converts metres to the units of the method, because depth from one image has no scale.
/// Returns the mean over the moved views.
@discardableResult
func runViews(
    _ truths: BenchTruth, scale: Float, label: String, out: String? = nil, verbose: Bool = true,
    render: (FixtureCamera, Int, Int) -> (image: [SIMD3<Float>], hatched: [Float])
) -> ViewQuality {
    var mean = ViewQuality()
    for (name, camera, truth) in truths.views {
        let width = truth.width, height = truth.height
        var scaled = camera
        scaled.position *= scale
        let result = render(scaled, width, height)
        let quality = measure(result.image, hatched: result.hatched, truth: truth)
        if verbose { printQuality(label, name, quality) }
        if name != "source" {
            mean.add(quality, share: 1 / Double(benchViews.count - 1))
        }
        if let out {
            let marked = zip(truth.color, truth.recorded).map { $1 ? $0 : SIMD3<Float>(1, 0, 1) }
            var pair = [SIMD3<Float>]()
            pair.reserveCapacity(width * height * 2)
            for row in 0..<height { pair += result.image[row * width..<(row + 1) * width] + marked[row * width..<(row + 1) * width] }
            writeImage(makeImage(pair, width: width * 2, height: height), to: URL(fileURLWithPath: "\(out)/\(label)-\(name).png"))
        }
    }
    printQuality(label, "MEAN", mean)
    return mean
}

func printQuality(_ label: String, _ name: String, _ quality: ViewQuality) {
    print(String(format: "%@ %@ PSNR %5.2f  SSIM %.4f  edges %5.2f  missed %5.1f%%  behind %5.1f%%  unmarked %4.1f%%  false %4.1f%%",
                 label.padding(toLength: 24, withPad: " ", startingAt: 0), name.padding(toLength: 7, withPad: " ", startingAt: 0),
                 quality.psnr, quality.ssim, quality.edgePSNR, quality.missedHatch * 100, quality.missedBehind * 100, quality.unmarked * 100, quality.falseHatch * 100))
}
