import AVFoundation
import Combine
import ExperimentalResearch
import Foundation
import GuidanceEngine
import QuartzCore
import SessionCore

/// Serial owner for AVFoundation capture objects. UI state is never mutated here; callers receive
/// value events and publish them on the main actor. The session, movie output, and their lifecycle
/// are confined to `sessionQueue`; Vision state is confined to `videoQueue`.
final class CaptureSessionController: NSObject {
    /// Coalescible, generation-scoped samples and negotiated runtime facts.
    enum CaptureRuntimeEvent: Sendable {
        case sessionStarted(Int)
        case sessionStopped(Int)
        case configuration(Int, videoConfiguration: String, audioRoute: String, audioInput: CaptureAudioInput? = nil)
        case fallback(Int, String)
        case frame(Int, LiveFrameAnalysis)
        case audio(Int, AudioLevelSample)
        case recordingCapacityUpdated(RecordingTransaction, Int64?)
    }

    /// Ordered recording lifecycle facts. These are never coalesced with preview samples.
    enum CaptureTransactionEvent: Sendable {
        case recordingBegan(RecordingTransaction)
        case recordingFinalizing(RecordingTransaction)
        /// The file ended without a stop request, or with an error after one.
        case recordingEndedUnexpectedly(RecordingTransaction, TakeEndReason, detail: String?)
        case recordingFinished(RecordingTransaction, URL)
        case recordingRollbackCompleted(RecordingTransaction, String?)
        case recordingFailed(RecordingTransaction, String)
        /// Written media whose securing or verification failed; it is kept staged, never deleted.
        case recordingKeptUnverified(RecordingTransaction, String)
        case recordingStopRequested(RecordingTransaction, TakeEndReason)
    }

    let session = AVCaptureSession()
    var runtimeEventSink: ((CaptureRuntimeEvent) -> Void)?
    var transactionEventSink: ((CaptureTransactionEvent) -> Void)?

    let sessionQueue = DispatchQueue(label: "uv.camera.session")
    let videoQueue = DispatchQueue(label: "uv.camera.video", qos: .userInitiated)
    let audioQueue = DispatchQueue(label: "uv.camera.audio", qos: .userInitiated)
    let sampler = FrameSampler()
    var videoOutput: AVCaptureVideoDataOutput?
    var movieOutput: AVCaptureMovieFileOutput?
    var activeGeneration: Int?
    var videoGeneration: Int?
    var audioGeneration: Int?
    var isActive = false
    var pendingStop = false
    var recording: Recording?
    var promotedArtifacts = RecordingArtifactOwnership<RecordingTransaction>()
    var queuedStart: StartRequest?
    var audioDeliveryScheduled = false
    var latestAudio: (generation: Int, sample: AudioLevelSample)?
    var lastAudioDeliveryTime: CFTimeInterval = 0
    let minimumAudioDeliveryInterval: CFTimeInterval = 0.1
    var audioUsesExternalMicrophone = false
    let reusableAudioBufferList = ReusableAudioBufferList(maximumBuffers: 8)
    var minimumObservedAudioAverage: Double?
    var expectedNextAudioPresentationTime: CMTime?
    var capacityMonitor: DispatchSourceTimer?
    var audioInputIDs: Set<String>?
    /// Gravity based, so it also works while the system rotation lock is on.
    var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    var rotationObservation: AnyCancellable?
    var rotation = CaptureRotation()
    var cameraIsReleased = false

    struct Recording {
        let transaction: RecordingTransaction
        let artifacts: any RecordingArtifactSecuring
        let temporaryURL: URL
        let destinationURL: URL
        var didStart: Bool
        var stopRequested: Bool
        var finalizing: Bool
    }

    struct RecordingStartRequest {
        let destinationURL: URL
        let stagedURL: URL
        let transaction: RecordingTransaction
        let artifacts: any RecordingArtifactSecuring
    }

    /// The planned duration is a planning value only; the free-capacity monitor is the single
    /// automatic stop. Clear both AVFoundation caps so no earlier configuration truncates a take.
    static func removeRecordingLimits(from output: AVCaptureMovieFileOutput) {
        output.maxRecordedDuration = .invalid
        output.maxRecordedFileSize = 0
    }

    /// The lens as 35 mm equivalent, as the iPhone camera writes it, so that the perspective view
    /// in Reflexion knows the field of view. It names no device, place or person.
    func lensMetadata() -> [AVMetadataItem]? {
        guard let device = session.inputs.lazy.compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first(where: { $0.hasMediaType(.video) })
        else { return nil }
        let format = device.activeFormat, size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        guard size.height > 0, let focalLength = GaussianLens.focalLength35mm(
            horizontalDegrees: device.isGeometricDistortionCorrectionEnabled ? format.geometricDistortionCorrectedVideoFieldOfView : format.videoFieldOfView,
            aspectRatio: Float(size.width) / Float(size.height)
        ) else { return nil }
        let item = AVMutableMetadataItem()
        item.identifier = AVMetadataIdentifier(GaussianLens.metadataIdentifier)
        item.dataType = kCMMetadataBaseDataType_Float32 as String
        item.value = NSNumber(value: focalLength)
        return [item]
    }

    struct StartRequest {
        let generation: Int
    }

    func prepareVision(generation: Int) {
        videoQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.videoGeneration = generation
            self.sampler.resetVisionTemporalState()
        })
    }

    func resetVisionTemporalState() {
        videoQueue.async(execute: DispatchWorkItem { [weak self] in self?.sampler.resetVisionTemporalState() })
    }

    /// Runs often enough for research windows in an experimental take, and slower in any other take.
    func setVisionPace(isRecordingInStandardMode: Bool) {
        videoQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.sampler.setVisionPace(isRecordingInStandardMode: isRecordingInStandardMode)
        })
    }

    func start(generation: Int) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.cameraIsReleased = false
            if self.recording != nil {
                self.isActive = true
                self.activeGeneration = generation
                self.queuedStart = StartRequest(generation: generation)
                return
            }
            self.activeGeneration = generation
            self.isActive = true
            self.pendingStop = false
            self.videoQueue.async(execute: DispatchWorkItem { [weak self] in self?.videoGeneration = generation })
            self.audioQueue.async(execute: DispatchWorkItem { [weak self] in
                self?.audioGeneration = generation
                self?.latestAudio = nil
                self?.audioDeliveryScheduled = false
                self?.lastAudioDeliveryTime = 0
                self?.minimumObservedAudioAverage = nil
                self?.expectedNextAudioPresentationTime = nil
            })
            self.configureSession(generation: generation)
        })
    }

    func stopAfterRecordingFinalizes(reason: TakeEndReason) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self else { return }
            let stoppingGeneration = self.activeGeneration
            self.isActive = false
            self.activeGeneration = nil
            self.queuedStart = nil
            self.videoQueue.async(execute: DispatchWorkItem { [weak self] in self?.videoGeneration = nil })
            self.audioQueue.async(execute: DispatchWorkItem { [weak self] in
                self?.audioGeneration = nil
                self?.latestAudio = nil
                self?.audioDeliveryScheduled = false
                self?.lastAudioDeliveryTime = 0
                self?.minimumObservedAudioAverage = nil
                self?.expectedNextAudioPresentationTime = nil
            })
            if self.recording != nil {
                self.pendingStop = true
                if let recording = self.recording {
                    self.requestStopOnSessionQueue(transaction: recording.transaction, reason: reason)
                }
            } else {
                self.stopSession(generation: stoppingGeneration)
            }
        })
    }

    /// Gives the camera up for good. AVFoundation restarts an interrupted session on its own once the
    /// interruption is over: welcome while the operator waits for the preview, but not after that.
    func releaseCamera() {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.cameraIsReleased = true
            guard self.recording == nil, !self.isActive, self.session.isInterrupted else { return }
            self.session.stopRunning()
        })
    }

    /// Answers once every stop requested before this call has been carried out, or with `false`
    /// when that takes longer than `timeout`.
    func whenStopped(timeout: TimeInterval, _ answer: @escaping @Sendable (Bool) -> Void) {
        let once = SingleAnswer(answer)
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            once.give(self?.session.isRunning != true)
        })
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.give(false) }
    }

    func startRecording(_ request: RecordingStartRequest) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self,
                  self.isActive,
                  self.activeGeneration == request.transaction.generation,
                  self.recording == nil,
                  self.session.isRunning,
                  let movieOutput = self.movieOutput,
                  // AVFoundation raises an exception for a start without an active connection.
                  movieOutput.connection(with: .video)?.isActive == true
            else {
                self?.emitTransaction(.recordingFailed(request.transaction, "Die Kamera war noch nicht bereit."))
                return
            }

            Self.removeRecordingLimits(from: movieOutput)
            movieOutput.metadata = self.lensMetadata()
            self.recording = Recording(
                transaction: request.transaction,
                artifacts: request.artifacts,
                temporaryURL: request.stagedURL,
                destinationURL: request.destinationURL,
                didStart: false,
                stopRequested: false,
                finalizing: false
            )
            self.rotation.takeStarted()
            movieOutput.startRecording(to: request.stagedURL, recordingDelegate: self)
        })
    }

    /// The one idempotent recording-stop request path. It emits at most one lifecycle event.
    func requestStop(transaction: RecordingTransaction, reason: TakeEndReason) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.requestStopOnSessionQueue(transaction: transaction, reason: reason)
        })
    }

    func requestStopOnSessionQueue(transaction: RecordingTransaction, reason: TakeEndReason) {
        guard var recording = recording, recording.transaction == transaction, !recording.stopRequested else { return }
        recording.stopRequested = true
        self.recording = recording
        emitTransaction(.recordingStopRequested(recording.transaction, reason))
        if recording.didStart { finishRecordingIfNeeded() }
    }

    func rollbackPromotedRecording(_ url: URL, for transaction: RecordingTransaction) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self,
                  let promotedURL = self.promotedArtifacts.validatedDestination(
                    for: transaction,
                    matching: url
                  )
            else {
                self?.emitTransaction(.recordingRollbackCompleted(
                    transaction,
                    "Die zugehörige Aufnahme konnte nicht eindeutig verifiziert werden."
                ))
                return
            }
            do {
                // After a withdrawal the store may have deleted it already.
                if FileManager.default.fileExists(atPath: promotedURL.path) { try FileManager.default.removeItem(at: promotedURL) }
                self.promotedArtifacts.confirm(transaction)
                self.emitTransaction(.recordingRollbackCompleted(transaction, nil))
            } catch {
                // Retain the transaction marker: a later start cannot mistake this canonical
                // artifact for a successful recording, and startup reconciliation can report it.
                self.emitTransaction(.recordingRollbackCompleted(transaction, error.localizedDescription))
            }
        })
    }

    func confirmPromotedRecording(for transaction: RecordingTransaction) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.promotedArtifacts.confirm(transaction)
        })
    }

    func updateVideoRotation(angle: CGFloat) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self, let angle = self.rotation.deviceTurned(to: angle) else { return }
            self.applyRotation(angle)
        })
    }

    func applyRotation(_ angle: CGFloat) {
        setRotation(angle, for: videoOutput?.connection(with: .video))
        setRotation(angle, for: movieOutput?.connection(with: .video))
    }

    func refreshAudioRouteCache() {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.cacheCurrentAudioRouteOnSessionQueue()
        })
    }

    func cacheCurrentAudioRouteOnSessionQueue() {
        let inputs = AVAudioSession.sharedInstance().currentRoute.inputs
        let external = CaptureCapacity.isExternalInput(portTypeRawValues: inputs.map(\.portType.rawValue))
        let inputIDs = Set(inputs.map(\.uid))
        let microphoneChanged = audioInputIDs.map { $0 != inputIDs } ?? false
        audioInputIDs = inputIDs
        audioQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.audioUsesExternalMicrophone = external
            guard microphoneChanged else { return }
            // The lowest level and the expected timestamp belong to the previous microphone.
            self?.latestAudio = nil
            self?.minimumObservedAudioAverage = nil
            self?.expectedNextAudioPresentationTime = nil
        })
    }

    func finishRecordingIfNeeded() {
        guard var recording else { return }
        guard recording.didStart else { return }
        guard !recording.finalizing else { return }
        recording.finalizing = true
        self.recording = recording
        stopCapacityMonitor()
        emitTransaction(.recordingFinalizing(recording.transaction))
        movieOutput?.stopRecording()
    }

    func stopSession(generation: Int?) {
        guard let generation else { return }
        if session.isRunning || (cameraIsReleased && session.isInterrupted) { session.stopRunning() }
        emitRuntime(.sessionStopped(generation))
    }

    func setRotation(_ angle: CGFloat, for connection: AVCaptureConnection?) {
        guard let connection, connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    /// The microphone the application's audio session currently listens to.
    static func currentAudioInput() -> CaptureAudioInput? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first.map {
            CaptureAudioInput(
                portType: $0.portType.rawValue,
                portID: $0.uid,
                dataSourceID: $0.selectedDataSource?.dataSourceID.stringValue
            )
        }
    }

    func emitRuntime(_ event: CaptureRuntimeEvent) {
        runtimeEventSink?(event)
    }

    func emitTransaction(_ event: CaptureTransactionEvent) {
        transactionEventSink?(event)
    }
}

/// Passes on the first of several competing answers.
private final class SingleAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var answer: (@Sendable (Bool) -> Void)?

    init(_ answer: @escaping @Sendable (Bool) -> Void) { self.answer = answer }

    func give(_ value: Bool) {
        let pending = lock.withLock {
            defer { answer = nil }
            return answer
        }
        pending?(value)
    }
}
