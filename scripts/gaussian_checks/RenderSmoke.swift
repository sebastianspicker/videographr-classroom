import CoreGraphics
import ExperimentalResearch
import Foundation
import Metal
import simd

/// Draws synthetic rooms with the production renderer and compares whole pictures with the CPU
/// reference: both models in landscape, the depth model also in portrait.
@main struct RenderSmoke {
    @MainActor static func main() async throws {
        let models = BenchModels(arguments: Array(CommandLine.arguments.dropFirst()))
        let landscape = try await BenchRoom(.seminar, models: models.models)
        for (model, scene) in landscape.scenes {
            try check(scene, name: "\(model)", frame: landscape.frame, width: 960, height: 540, out: models.output)
        }
        var depthOnly = models.models
        depthOnly.urls[.sharp] = nil
        let portrait = try await BenchRoom(.seminar, models: depthOnly, width: 1080, height: 1920)
        for (model, scene) in portrait.scenes {
            try check(scene, name: "\(model)-portrait", frame: portrait.frame, width: 540, height: 960, out: models.output)
        }
    }

    @MainActor private static func check(_ scene: SplatScene, name: String, frame source: CGImage, width: Int, height: Int, out: String?) throws {
        let renderer = try GaussianRenderer(), period: Float = 20
        try renderer.load(scene.splats, sourceImage: source, sourceOrder: scene.splats.drawOrder(forward: SIMD3(0, 0, 1)))
        func picture(_ camera: GaussianCamera, marks: Bool = false) throws -> [SIMD3<Float>] {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GaussianRenderer.targetFormat, width: width, height: height, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .renderTarget
            let target = renderer.device.makeTexture(descriptor: descriptor)!, frame = GaussianViewFrame(camera: camera)
            try renderer.setOrder(scene.splats.drawOrder(forward: frame.forward))
            let command = try renderer.draw(frame, marksUncertainty: marks, hatchPeriod: period, into: target)!
            command.commit()
            command.waitUntilCompleted()
            require(command.status == .completed, "Rendering failed: \(String(describing: command.error))")
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return (0..<width * height).map { index in
                SIMD3(Float(bytes[index * 4 + 2]), Float(bytes[index * 4 + 1]), Float(bytes[index * 4])) / 255
            }
        }
        var first: [SIMD3<Float>] = []
        for (label, camera, marks) in renderCameras {
            let drawn = try picture(camera, marks: marks)
            if let out { writeImage(makeImage(drawn, width: width, height: height), to: URL(fileURLWithPath: "\(out)/metal-\(name)-\(label).png")) }
            let view = FixtureCamera(camera)
            func reference(marks: Bool, testsRecording: Bool = true) -> [SIMD3<Float>] {
                scene.composed(view, width: width, height: height, hatchPeriod: period, marksUncertainty: marks, testsRecording: testsRecording).image
            }
            let expected = reference(marks: marks), difference = meanDifference(drawn, expected)
            require(difference < 0.01, "\(name) \(label): GPU differs from the CPU reference by \(difference)")
            print("PASS:", name, label, "matches the CPU reference; mean difference", difference)
            if label == "source" {
                first = drawn
                let error = meanDifference(drawn, pixels(of: source, width: width, height: height))
                require(error < 0.02, "\(name): the source view differs from the recorded frame by \(error)")
                print("PASS:", name, "source view shows the recorded frame; mean difference", error)
                continue
            }
            let recording = showsFeature(drawn, with: expected, without: reference(marks: marks, testsRecording: false))
            require(recording.passes, "\(name) \(label): unrecorded area is not hatched like the reference (\(recording.pixels) pixels)")
            print("PASS:", name, label, "hatches unrecorded area in", recording.pixels, "pixels")
            if marks {
                let marking = showsFeature(drawn, with: expected, without: reference(marks: false))
                require(marking.passes, "\(name) \(label): amber marking differs from the reference (\(marking.pixels) pixels)")
                print("PASS:", name, label, "shows the amber marking in", marking.pixels, "pixels")
            }
        }
        let reset = try picture(GaussianCamera())
        require(reset == first, "\(name): reset did not reproduce the original picture")
        print("PASS:", name, "reset reproduces the source view exactly")
    }
}
