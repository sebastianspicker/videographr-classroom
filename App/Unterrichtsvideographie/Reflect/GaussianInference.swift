import CoreGraphics
import CoreML
import CoreVideo
import ExperimentalResearch
import Foundation
import os

/// The two local models, best first.
enum GaussianModel: CaseIterable, Sendable {
    /// SHARP predicts complete splats from one picture. Research licence, needs iOS 18.
    case sharp
    /// Depth Anything V2 Small estimates relative depth, from which the app builds a surface.
    case depth

    var resourceName: String {
        switch self {
        case .sharp: return "SharpMobile"
        case .depth: return "DepthAnythingV2SmallF16"
        }
    }

    var title: String {
        switch self {
        case .sharp: return "SHARP (kompakte Fassung)"
        case .depth: return "Depth Anything V2 Small"
        }
    }
}

/// Where the models of this build are. The build compiles what is installed; both are optional.
struct GaussianModels: Sendable {
    /// Provisional: SHARP peaked at 1.6 GB on a Mac processor. No phone has been measured yet.
    static let sharpMemory: UInt64 = 1_800_000_000

    var urls: [GaussianModel: URL]
    var processorOnly = false

    var isEmpty: Bool { urls.isEmpty }

    static var bundled: GaussianModels {
        func url(_ model: GaussianModel) -> URL? { Bundle.main.url(forResource: model.resourceName, withExtension: "mlmodelc") }
        var models = GaussianModels(urls: [:])
        models.urls[.depth] = url(.depth)
        #if targetEnvironment(simulator)
        // Simulator accelerator backends can return a zero depth image without an inference
        // error, and on the processor SHARP takes too long.
        models.processorOnly = true
        #else
        if #available(iOS 18, macOS 15, *) { models.urls[.sharp] = url(.sharp) }
        #endif
        return models
    }

    /// Without SHARP, unless it is the only model of this build.
    var savingMemory: GaussianModels {
        var models = self
        if models.urls[.depth] != nil { models.urls[.sharp] = nil }
        return models
    }

    /// Models to try in this order.
    func usable(availableMemory: UInt64) -> [(GaussianModel, URL)] {
        GaussianModel.allCases.compactMap { model in
            guard let url = urls[model], model != .sharp || availableMemory >= Self.sharpMemory else { return nil }
            return (model, url)
        }
    }

    static func availableMemory() -> UInt64 {
        #if os(iOS)
        return UInt64(os_proc_available_memory())
        #else
        return ProcessInfo.processInfo.physicalMemory
        #endif
    }
}

/// Runs one model on one upright picture.
enum GaussianInference {
    private static let models = GaussianModelCache<GaussianLoadedModel>()

    static func discardCachedModel() {
        models.discard()
    }

    static func scene(
        from image: CGImage, focalLength35mm: Float?, model: GaussianModel, url: URL, processorOnly: Bool,
        isAuthorized: @escaping @MainActor @Sendable () -> Bool,
        onProgress: @escaping @Sendable (GaussianGenerationStage) async -> Void
    ) async throws -> GaussianScene {
        let aspectRatio = Float(image.width) / Float(image.height)
        switch model {
        case .sharp:
            let lens = GaussianLens(aspectRatio: aspectRatio, focalLength35mm: focalLength35mm)
            // The model leaves memory at the end of this call, before splats and buffers exist.
            let output = try await sharpOutput(image, lens: lens, url: url, processorOnly: processorOnly,
                                              isAuthorized: isAuthorized, onProgress: onProgress)
            try Task.checkCancellation()
            await onProgress(.buildingScene)
            return .cloud(try makeCloud(output, lens: lens))
        case .depth:
            let depth = try await depthOutput(image, url: url, processorOnly: processorOnly, isAuthorized: isAuthorized, onProgress: onProgress)
            await onProgress(.buildingScene)
            let (width, height, samples) = try readDepth(depth)
            let colors = try pixels(of: image, width: width, height: height)
            try Task.checkCancellation()
            do {
                return .surface(try GaussianDepthSurface.make(width: width, height: height, rgba: colors, inverseDepth: samples,
                                                              aspectRatio: aspectRatio, focalLength35mm: focalLength35mm))
            } catch { throw GaussianFrameError.invalidDepth }
        }
    }

    // MARK: SHARP

    private static let sharpSize = 1536

    private static func sharpOutput(
        _ image: CGImage, lens: GaussianLens, url: URL, processorOnly: Bool, isAuthorized: @escaping @MainActor @Sendable () -> Bool,
        onProgress: @escaping @Sendable (GaussianGenerationStage) async -> Void
    ) async throws -> MLFeatureProvider {
        let model = try await loadModel(at: url, processorOnly: processorOnly, keepsInMemory: false).model
        try Task.checkCancellation()
        let size = sharpSize, count = size * size
        guard model.modelDescription.inputDescriptionsByName["image"]?.multiArrayConstraint?.shape == [1, 3, size, size] as [NSNumber],
              let picture = try? MLMultiArray(shape: [1, 3, size, size] as [NSNumber], dataType: .float32),
              let factor = try? MLMultiArray(shape: [1], dataType: .float32)
        else { throw GaussianFrameError.unsupportedModel }
        // The model expects the whole picture stretched to a square, colour planes one after another.
        let rgba = try pixels(of: image, width: size, height: size)
        picture.withUnsafeMutableBufferPointer(ofType: Float.self) { planes, _ in
            for index in 0..<count {
                planes[index] = Float(rgba[index * 4]) / 255
                planes[count + index] = Float(rgba[index * 4 + 1]) / 255
                planes[count * 2 + index] = Float(rgba[index * 4 + 2]) / 255
            }
        }
        factor[0] = NSNumber(value: lens.focalLengthPerWidth)
        await onProgress(.estimatingDepth)
        try Task.checkCancellation()
        guard await isAuthorized() else { throw CancellationError() }
        return try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(multiArray: picture), "disparity_factor": MLFeatureValue(multiArray: factor)
        ]))
    }

    private static func makeCloud(_ output: MLFeatureProvider, lens: GaussianLens) throws -> GaussianCloud {
        /// Float values in reading order without gaps, or an error.
        func read<Result>(_ name: String, _ body: (UnsafeBufferPointer<Float>) throws -> Result) throws -> Result {
            guard let array = output.featureValue(for: name)?.multiArrayValue, array.dataType == .float32 else {
                throw GaussianFrameError.unsupportedModel
            }
            var step = 1
            for (size, stride) in zip(array.shape, array.strides).reversed() {
                guard size.intValue == 1 || stride.intValue == step else { throw GaussianFrameError.unsupportedModel }
                step *= size.intValue
            }
            return try array.withUnsafeBufferPointer(ofType: Float.self, body)
        }
        do {
            return try read("mean_vectors_3d_positions") { positions in
                try read("singular_values_scales") { scales in
                    try read("quaternions_rotations") { rotations in
                        try read("colors_rgb_linear") { colors in
                            try read("opacities_alpha_channel") { opacities in
                                try GaussianCloud.make(.init(positions: positions, scales: scales, rotations: rotations,
                                                             colors: colors, opacities: opacities), lens: lens)
                            }
                        }
                    }
                }
            }
        } catch let error as GaussianCloud.InputError {
            throw error == .invalidDimensions ? GaussianFrameError.unsupportedModel : GaussianFrameError.invalidDepth
        }
    }

    // MARK: Depth

    private static func depthOutput(
        _ image: CGImage, url: URL, processorOnly: Bool, isAuthorized: @escaping @MainActor @Sendable () -> Bool,
        onProgress: @escaping @Sendable (GaussianGenerationStage) async -> Void
    ) async throws -> CVPixelBuffer {
        let model = try await loadModel(at: url, processorOnly: processorOnly, keepsInMemory: true).model
        try Task.checkCancellation()
        guard let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
              constraint.pixelsWide > 1, constraint.pixelsHigh > 1,
              constraint.pixelsWide <= 4096, constraint.pixelsHigh <= 4096,
              constraint.pixelFormatType == kCVPixelFormatType_32BGRA
        else { throw GaussianFrameError.unsupportedModel }
        let input = try makeImageBuffer(image, constraint: constraint)
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)])
        await onProgress(.estimatingDepth)
        try Task.checkCancellation()
        guard await isAuthorized() else { throw CancellationError() }
        let prediction = try await model.prediction(from: features)
        try Task.checkCancellation()
        guard let depth = prediction.featureValue(for: "depth")?.imageBufferValue else { throw GaussianFrameError.unsupportedModel }
        return depth
    }

    private static func makeImageBuffer(_ image: CGImage, constraint: MLImageConstraint) throws -> CVPixelBuffer {
        var optionalBuffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, constraint.pixelsWide, constraint.pixelsHigh,
            constraint.pixelFormatType, attributes, &optionalBuffer
        ) == kCVReturnSuccess, let buffer = optionalBuffer
        else { throw GaussianFrameError.invalidFrame }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        // Explicit stretch: depth UVs and colour UVs always refer to the entire same frame.
        try draw(image, into: CVPixelBufferGetBaseAddress(buffer), width: constraint.pixelsWide, height: constraint.pixelsHigh,
                 bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                 layout: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        return buffer
    }

    /// Every value of the depth map; each becomes one splat.
    private static func readDepth(_ buffer: CVPixelBuffer) throws -> (width: Int, height: Int, samples: [Float]) {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard format == kCVPixelFormatType_OneComponent16Half || format == kCVPixelFormatType_OneComponent32Float,
              width > 1, height > 1, width <= GaussianDepthSurface.maximumPointCount / height, !CVPixelBufferIsPlanar(buffer)
        else { throw GaussianFrameError.unsupportedModel }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw GaussianFrameError.invalidDepth }
        var samples: [Float] = []
        samples.reserveCapacity(width * height)
        for row in 0..<height {
            let rowBase = base + row * CVPixelBufferGetBytesPerRow(buffer)
            if format == kCVPixelFormatType_OneComponent16Half {
                let values = rowBase.assumingMemoryBound(to: Float16.self)
                for column in 0..<width { samples.append(Float(values[column])) }
            } else {
                samples.append(contentsOf: UnsafeBufferPointer(start: rowBase.assumingMemoryBound(to: Float.self), count: width))
            }
        }
        return (width, height, samples)
    }

    // MARK: Shared

    /// The whole picture stretched to `width` × `height`, as sRGB bytes.
    private static func pixels(of image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        try rgba.withUnsafeMutableBytes { bytes in
            try draw(image, into: bytes.baseAddress, width: width, height: height, bytesPerRow: width * 4,
                     layout: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        return rgba
    }

    private static func draw(_ image: CGImage, into data: UnsafeMutableRawPointer?, width: Int, height: Int, bytesPerRow: Int, layout: UInt32) throws {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: space, bitmapInfo: layout
        ) else { throw GaussianFrameError.invalidFrame }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Core ML loading ignores cancellation; the small model then stays cached for a retry.
    private static func loadModel(at modelURL: URL, processorOnly: Bool, keepsInMemory: Bool) async throws -> GaussianLoadedModel {
        if let cached = models.model(for: modelURL) { return cached }
        let token = models.beginLoading()
        let configuration = MLModelConfiguration()
        configuration.computeUnits = processorOnly ? .cpuOnly : .all
        let loaded = GaussianLoadedModel(model: try await MLModel.load(contentsOf: modelURL, configuration: configuration))
        if keepsInMemory { models.insert(loaded, for: modelURL, token: token) }
        return loaded
    }
}

/// The generation gate admits one pipeline at a time, so a cached model is never
/// used concurrently even though Core ML types are not declared Sendable.
private struct GaussianLoadedModel: @unchecked Sendable {
    let model: MLModel
}
