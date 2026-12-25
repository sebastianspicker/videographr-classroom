import AVFoundation
import CoreGraphics
import ExperimentalResearch
import Foundation
import os
import SessionCore

struct GaussianFrameRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let sessionID: UUID
    let assetID: UUID
    let mediaURL: URL
    let time: CMTime
    let authorization: GaussianAuthorizationContext?

    init(sessionID: UUID, assetID: UUID, mediaURL: URL, time: CMTime,
         authorization: GaussianAuthorizationContext? = nil) {
        self.sessionID = sessionID
        self.assetID = assetID
        self.mediaURL = mediaURL
        self.time = time
        self.authorization = authorization
    }
}

/// Injectable seam verifies persistence and identity before freezing playback.
enum GaussianLaunchPreparation {
    struct Selection {
        let session: CaptureSession
        let assetID: UUID
        let mediaURL: URL
    }

    @MainActor
    static func prepare(
        selection: Selection,
        persist: () async -> Bool,
        currentSelection: () -> Selection?,
        freeze: () -> CMTime?
    ) async throws -> GaussianFrameRequest {
        try Task.checkCancellation()
        guard await persist() else { throw GaussianFrameError.persistenceUnavailable }
        try Task.checkCancellation()
        guard let current = currentSelection(),
              current.session.id == selection.session.id,
              current.assetID == selection.assetID, current.mediaURL == selection.mediaURL,
              current.session.mediaAssets.contains(where: { $0.id == current.assetID }),
              GaussianExplorationPolicy.permits(current.session)
        else { throw GaussianFrameError.staleRequest }
        guard let time = freeze() else { throw GaussianFrameError.playbackNotReady }
        return GaussianFrameRequest(
            sessionID: current.session.id, assetID: current.assetID,
            mediaURL: current.mediaURL, time: time,
            authorization: GaussianAuthorizationContext(session: current.session)
        )
    }
}

/// CGImage is immutable. This value only transfers a finished image and immutable geometry.
struct GaussianFrameResult: @unchecked Sendable {
    let id = UUID()
    let sourceImage: CGImage
    let actualTime: CMTime
    let scene: GaussianScene
    let model: GaussianModel
    /// Draw order for the recording camera, sorted here because it takes longer than a frame.
    let sourceOrder: [UInt32]

    var aspectRatio: Float { Float(sourceImage.width) / Float(sourceImage.height) }
}

enum GaussianFrameError: LocalizedError {
    case modelUnavailable
    case unsupportedModel
    case invalidFrame
    case invalidDepth
    case persistenceUnavailable
    case staleRequest
    case playbackNotReady
    case insufficientMemory

    var errorDescription: String? {
        switch self {
        case .modelUnavailable:
            return "Diese App-Version enthält kein lokales Modell. Die experimentelle Perspektivansicht ist deshalb nicht verfügbar."
        case .unsupportedModel:
            return "Das lokale Modell hat ein nicht unterstütztes Ein- oder Ausgabeformat."
        case .invalidFrame:
            return "Für diese Position konnte kein gültiges Videostandbild gelesen werden."
        case .invalidDepth:
            return "Das Modell hat für dieses Standbild keine nutzbare relative Tiefenstruktur geliefert."
        case .persistenceUnavailable:
            return "Protokoll und Freigaben konnten nicht lokal gesichert werden. Bitte den Speicherfehler beheben und erneut versuchen."
        case .staleRequest:
            return "Aufnahme, Sitzung oder Freigabe hat sich geändert. Bitte die Auswahl prüfen und erneut öffnen."
        case .playbackNotReady:
            return "Bitte warten, bis das Video und die gewählte Zeitposition bereit sind, und erneut versuchen."
        case .insufficientMemory:
            return "Zu wenig Arbeitsspeicher. Schließen Sie andere Apps und versuchen Sie es erneut."
        }
    }

    /// Whether the same still image can succeed without a new launch or another app version.
    var canRetry: Bool {
        switch self {
        case .invalidFrame, .invalidDepth, .insufficientMemory: return true
        case .modelUnavailable, .unsupportedModel, .persistenceUnavailable, .staleRequest, .playbackNotReady: return false
        }
    }
}

enum GaussianGenerationStage: Sendable {
    case waiting, extractingFrame, preparingModel, estimatingDepth, buildingScene

    var title: String {
        switch self {
        case .waiting: return "Lokale Berechnung wird vorbereitet …"
        case .extractingFrame: return "Standbild wird aus der Aufnahme gelesen …"
        case .preparingModel: return "Lokales Modell wird vorbereitet …"
        case .estimatingDepth: return "Räumliche Tiefe wird auf diesem Gerät geschätzt …"
        case .buildingScene: return "Perspektivansicht wird aufgebaut …"
        }
    }
}

enum GaussianFrameGenerator {
    private static let gate = GaussianGenerationGate()
    private static let logger = Logger(subsystem: "Videographr", category: "Perspective")
    /// Longer side of the frame. Recordings of this app are 1920 × 1080.
    private static let maximumFrameSize = CGSize(width: 1920, height: 1920)

    /// Releases the loaded model, also one that is still loading.
    static func discardCachedModel() {
        GaussianInference.discardCachedModel()
    }

    /// Extraction, model loading, inference and geometry execute outside the main actor.
    /// Cancellation suppresses results even when native Core ML work is in flight.
    static func generate(
        _ request: GaussianFrameRequest, models: GaussianModels,
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = { true },
        onProgress: @escaping @Sendable (GaussianGenerationStage) async -> Void = { _ in }
    ) async throws -> GaussianFrameResult {
        guard !models.isEmpty else { throw GaussianFrameError.modelUnavailable }
        await onProgress(.waiting)
        await gate.acquire()
        do {
            try Task.checkCancellation()
            guard await isAuthorized() else { throw CancellationError() }
            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                await onProgress(.extractingFrame)
                try Task.checkCancellation()
                guard await isAuthorized() else { throw CancellationError() }
                let asset = AVURLAsset(url: request.mediaURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.requestedTimeToleranceBefore = .zero
                generator.requestedTimeToleranceAfter = .zero
                generator.maximumSize = maximumFrameSize
                let frame = try await generator.image(at: request.time)
                try Task.checkCancellation()
                guard frame.image.width > 1, frame.image.height > 1,
                      (0.1...10).contains(Float(frame.image.width) / Float(frame.image.height)),
                      frame.actualTime.isNumeric, frame.actualTime.seconds.isFinite
                else { throw GaussianFrameError.invalidFrame }
                let focalLength = await focalLength35mm(of: asset)
                let (scene, model) = try await makeScene(from: frame.image, focalLength35mm: focalLength, models: models,
                                                         isAuthorized: isAuthorized, onProgress: onProgress)
                let order = scene.drawOrder(forward: SIMD3(0, 0, 1))
                try Task.checkCancellation()
                return GaussianFrameResult(sourceImage: frame.image, actualTime: frame.actualTime, scene: scene, model: model, sourceOrder: order)
            }
            let result = try await withTaskCancellationHandler {
                let result = try await worker.value
                try Task.checkCancellation()
                return result
            } onCancel: {
                worker.cancel()
            }
            await gate.release()
            return result
        } catch {
            await gate.release()
            throw error
        }
    }

    /// Uses the best model that this device can run now. If SHARP fails, the depth model still
    /// gives a view; a cancelled or no longer authorized request never falls back.
    static func makeScene(
        from image: CGImage, focalLength35mm: Float?, models: GaussianModels,
        availableMemory: UInt64 = GaussianModels.availableMemory(),
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = { true },
        onProgress: @escaping @Sendable (GaussianGenerationStage) async -> Void = { _ in }
    ) async throws -> (GaussianScene, GaussianModel) {
        let candidates = models.usable(availableMemory: availableMemory)
        guard !candidates.isEmpty else { throw GaussianFrameError.insufficientMemory }
        var failure: Error = GaussianFrameError.modelUnavailable
        for (model, url) in candidates {
            do {
                await onProgress(.preparingModel)
                try Task.checkCancellation()
                guard await isAuthorized() else { throw CancellationError() }
                return (try await GaussianInference.scene(from: image, focalLength35mm: focalLength35mm, model: model, url: url,
                                                          processorOnly: models.processorOnly, isAuthorized: isAuthorized, onProgress: onProgress), model)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Otherwise a failed SHARP run looks like one that was never tried.
                logger.error("\(model.resourceName, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                failure = error
            }
        }
        throw failure
    }

    /// The lens as 35 mm equivalent, which iPhone videos and this app's own recordings name.
    private static func focalLength35mm(of asset: AVAsset) async -> Float? {
        var items = (try? await asset.load(.metadata)) ?? []
        for track in (try? await asset.loadTracks(withMediaType: .video)) ?? [] { items += (try? await track.load(.metadata)) ?? [] }
        for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: AVMetadataIdentifier(GaussianLens.metadataIdentifier)) {
            if let value = try? await item.load(.numberValue) { return value.floatValue }
        }
        return nil
    }
}

/// One native pipeline at a time, including cancelled operations still finishing in Core ML.
/// Waiting cancellation is checked before starting work after the slot is granted.
private actor GaussianGenerationGate {
    private var occupied = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !occupied {
            occupied = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            occupied = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
