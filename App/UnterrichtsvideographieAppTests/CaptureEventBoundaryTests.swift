import AVFoundation
import XCTest
import ExperimentalResearch
import GuidanceEngine
import SessionCore

@testable import Unterrichtsvideographie

final class CaptureEventBoundaryTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnterrichtsvideographieAppTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    /// The planned duration is a planning value; only the free-capacity reserve may stop a take.
    func testRemoveRecordingLimitsClearsAnyDurationOrFileSizeCap() {
        let output = AVCaptureMovieFileOutput()
        output.maxRecordedDuration = CMTime(seconds: 45 * 60, preferredTimescale: 1_000)
        output.maxRecordedFileSize = 45 * 60 * 1_500_000

        CaptureSessionController.removeRecordingLimits(from: output)

        XCTAssertFalse(output.maxRecordedDuration.isValid)
        XCTAssertEqual(output.maxRecordedFileSize, 0)
    }

    @MainActor
    func testLiveStoreIgnoresStaleGenerationRuntimeEvents() {
        let store = makeLiveStore()
        store.liveIsActive = true
        store.lifecycleGeneration = 42

        store.handleRuntimeEvent(.sessionStarted(41))
        store.handleRuntimeEvent(.configuration(41, videoConfiguration: "stale video", audioRoute: "stale audio"))

        XCTAssertFalse(store.isSessionRunning)
        XCTAssertEqual(store.runtimeStatus.videoConfiguration, "Noch nicht ausgehandelt")
        XCTAssertEqual(store.runtimeStatus.audioRoute, "Keine Audioroute")

        store.handleRuntimeEvent(.sessionStarted(42))
        store.handleRuntimeEvent(.configuration(42, videoConfiguration: "active video", audioRoute: "active audio"))

        XCTAssertTrue(store.isSessionRunning)
        XCTAssertEqual(store.runtimeStatus.videoConfiguration, "active video")
        XCTAssertEqual(store.runtimeStatus.audioRoute, "active audio")
    }

    @MainActor
    func testLiveStoreFiltersCapacityAndStopFactsByExactTransactionIdentity() {
        let store = makeLiveStore()
        let active = transaction(generation: 7)
        let stale = RecordingTransaction(
            sessionID: active.sessionID,
            transactionID: UUID(),
            generation: active.generation
        )
        store.activeRecordingTransaction = active
        store.isRecording = true
        store.runtimeStatus.availableCapacityBytes = 800

        store.handleRuntimeEvent(.recordingCapacityUpdated(stale, 100))
        store.handleTransactionEvent(.recordingStopRequested(stale, .storageLow))

        XCTAssertEqual(store.runtimeStatus.availableCapacityBytes, 800)
        XCTAssertTrue(store.isRecording)
        XCTAssertFalse(store.isFinalizingRecording)
        XCTAssertNil(store.recordStatusMessage)

        store.handleRuntimeEvent(.recordingCapacityUpdated(active, 200))
        store.handleTransactionEvent(.recordingStopRequested(active, .storageLow))

        XCTAssertEqual(store.runtimeStatus.availableCapacityBytes, 200)
        XCTAssertFalse(store.isRecording)
        XCTAssertTrue(store.isFinalizingRecording)
        XCTAssertEqual(store.recordStatusMessage, TakeOutcomeText.finalizing(.storageLow))
    }

    func testDuplicateStopRequestsEmitOneTransactionStopEventWithoutStartingCapture() {
        let controller = CaptureSessionController()
        let transaction = transaction(generation: 11)
        let stagingURL = temporaryDirectory.appendingPathComponent("staging.mov")
        let destinationURL = temporaryDirectory.appendingPathComponent("recording.mov")
        controller.recording = CaptureSessionController.Recording(
            transaction: transaction,
            artifacts: SessionStore(rootDirectory: temporaryDirectory),
            temporaryURL: stagingURL,
            destinationURL: destinationURL,
            didStart: false,
            stopRequested: false,
            finalizing: false
        )

        let stopEvent = expectation(description: "one typed stop request")
        stopEvent.assertForOverFulfill = true
        let sessionQueueDrained = expectation(description: "stop requests drained")
        var receivedStops: [(RecordingTransaction, TakeEndReason)] = []
        controller.transactionEventSink = { event in
            guard case let .recordingStopRequested(receivedTransaction, reason) = event else { return }
            receivedStops.append((receivedTransaction, reason))
            stopEvent.fulfill()
        }

        controller.requestStop(transaction: transaction, reason: .operatorStop)
        controller.requestStop(transaction: transaction, reason: .background)
        controller.sessionQueue.async {
            sessionQueueDrained.fulfill()
        }

        wait(for: [stopEvent, sessionQueueDrained], timeout: 1)
        XCTAssertEqual(receivedStops.count, 1)
        XCTAssertEqual(receivedStops.first?.0, transaction)
        XCTAssertEqual(receivedStops.first?.1, .operatorStop)
        XCTAssertTrue(controller.recording?.stopRequested == true)
        XCTAssertFalse(controller.recording?.didStart == true)
        XCTAssertFalse(controller.recording?.finalizing == true)
    }

    @MainActor
    func testReadinessAndStartRequireACurrentGenerationFrame() {
        let store = makeLiveStore()
        configureReadySession(for: store.appStore)
        store.liveIsActive = true
        store.isSessionRunning = true
        store.lifecycleGeneration = 42
        store.audioSample = readyAudioSample()
        store.invalidateDirectVisualSample()

        let noFrameReadiness = store.appStore.evaluateReadiness(
            visual: store.guidance,
            audio: store.audioSample
        )
        XCTAssertFalse(noFrameReadiness.canRecord)
        XCTAssertEqual(noFrameReadiness.blockers, [.visualSampleMissing])
        XCTAssertFalse(noFrameReadiness.canOverrideQualityWarnings)
        XCTAssertFalse(store.startRecording(recordingStartRequest(for: store, readiness: noFrameReadiness)))
        XCTAssertEqual(store.recordStatusMessage, "Aufnahme blockiert: aktuelles direktes Bildsignal fehlt noch.")

        store.handleRuntimeEvent(.frame(41, directFrameAnalysis()))
        let staleFrameReadiness = store.appStore.evaluateReadiness(
            visual: store.guidance,
            audio: store.audioSample
        )
        XCTAssertFalse(staleFrameReadiness.canRecord)
        XCTAssertEqual(staleFrameReadiness.blockers, [.visualSampleMissing])
        XCTAssertTrue(store.requiresFreshLiveSample)

        store.handleRuntimeEvent(.frame(42, directFrameAnalysis()))
        let currentFrameReadiness = store.appStore.evaluateReadiness(
            visual: store.guidance,
            audio: store.audioSample
        )
        XCTAssertTrue(currentFrameReadiness.canRecord)
        XCTAssertFalse(store.requiresFreshLiveSample)
        XCTAssertTrue(store.startRecording(recordingStartRequest(for: store, readiness: currentFrameReadiness)))
    }

    @MainActor
    func testControllerTransactionSinkDeliversRapidLifecycleFactsInFIFOOrder() {
        let store = makeLiveStore()
        let transaction = transaction(generation: 9)
        store.activeRecordingTransaction = transaction
        store.isStartingRecording = true
        let controller = store.capture
        let finishedURL = temporaryDirectory.appendingPathComponent("finished.mp4")
        // Keeps the take open: its attachment waits, so only the three events change the state.
        store.system.protectedDataIsAvailable = { false }
        let deliver = controller.transactionEventSink
        var order: [String] = []
        controller.transactionEventSink = { event in
            deliver?(event)
            DispatchQueue.main.async {
                switch event {
                case .recordingBegan: order.append("began \(store.isRecording)")
                case .recordingFinalizing: order.append("finalizing \(store.isRecording)")
                case .recordingFinished: order.append("finished")
                default: order.append("other")
                }
            }
        }

        let reduced = expectation(description: "transaction events reach the main-actor reducer")
        controller.emitTransaction(.recordingBegan(transaction))
        controller.emitTransaction(.recordingFinalizing(transaction))
        controller.emitTransaction(.recordingFinished(transaction, finishedURL))
        DispatchQueue.main.async { reduced.fulfill() }
        wait(for: [reduced], timeout: 1)

        XCTAssertFalse(store.isStartingRecording)
        XCTAssertFalse(store.isRecording)
        XCTAssertTrue(store.isFinalizingRecording)
        // The state right after each event proves its place; `finished` disarms the watchdog.
        XCTAssertEqual(order, ["began true", "finalizing false", "finished"])
        XCTAssertFalse(store.recordingWatchdogs.expire(.finalization, for: transaction))
    }

    @MainActor
    func testOnlyFreshVisionFramesAdvanceExperimentalWindows() throws {
        let store = makeLiveStore()
        store.liveIsActive = true
        store.lifecycleGeneration = 42
        store.operatingMode = .experimentalResearch

        // Reference session advanced exactly once per fresh frame with the same research results.
        var expected = ExperimentalAnalysisSession()

        store.handleRuntimeEvent(.frame(42, directFrameAnalysis(cvWasRefreshed: true)))
        let firstExperimentalResult = try XCTUnwrap(store.experimentalResult)
        _ = expected.advance(
            with: firstExperimentalResult,
            analysisFocus: store.analysisFocus,
            provenance: BuildProvenanceFactory.researchArtifact
        )
        XCTAssertNotEqual(store.analysis, ExperimentalAnalysisSession())
        XCTAssertEqual(store.analysis, expected)
        let afterFirstFrame = store.analysis

        store.handleRuntimeEvent(.frame(42, directFrameAnalysis(cvWasRefreshed: false)))
        store.recomputeGuidance()
        XCTAssertEqual(store.analysis, afterFirstFrame)
        XCTAssertEqual(store.experimentalResult, firstExperimentalResult)

        store.handleRuntimeEvent(.frame(42, directFrameAnalysis(cvWasRefreshed: true)))
        let secondExperimentalResult = try XCTUnwrap(store.experimentalResult)
        _ = expected.advance(
            with: secondExperimentalResult,
            analysisFocus: store.analysisFocus,
            provenance: BuildProvenanceFactory.researchArtifact
        )
        XCTAssertNotEqual(store.analysis, afterFirstFrame)
        XCTAssertEqual(store.analysis, expected)

        store.teachingSituation = .partnerWork
        XCTAssertEqual(store.analysis, ExperimentalAnalysisSession())
        XCTAssertNil(store.experimentalResult)
    }

    func testMotionGuidanceCadenceBoundsRoutineRefreshesAndPreservesBoundaryChanges() {
        var cadence = MotionGuidanceCadence(minimumInterval: 0.2)
        let acceptable = MotionGuidanceCadence.Boundary(
            orientationIsCritical: false,
            motionIsAcceptable: true
        )
        let critical = MotionGuidanceCadence.Boundary(
            orientationIsCritical: true,
            motionIsAcceptable: true
        )
        let unstable = MotionGuidanceCadence.Boundary(
            orientationIsCritical: true,
            motionIsAcceptable: false
        )

        XCTAssertTrue(cadence.shouldRefresh(at: 10, boundary: acceptable))
        XCTAssertFalse(cadence.shouldRefresh(at: 10.05, boundary: acceptable))
        XCTAssertTrue(cadence.shouldRefresh(at: 10.06, boundary: critical))
        XCTAssertTrue(cadence.shouldRefresh(at: 10.07, boundary: unstable))
        XCTAssertFalse(cadence.shouldRefresh(at: 10.08, boundary: unstable))
        XCTAssertTrue(cadence.shouldRefresh(at: 10.28, boundary: unstable))
    }

    func testVisionFallbackCoverageExcludesResultsFromRicherPreviousRuns() {
        XCTAssertFalse(VisionRequestCoverage.core.includesDocumentsAndText)
        XCTAssertFalse(VisionRequestCoverage.core.includesSaliencyAndPose)
        XCTAssertTrue(VisionRequestCoverage.mid.includesDocumentsAndText)
        XCTAssertFalse(VisionRequestCoverage.mid.includesSaliencyAndPose)
        XCTAssertTrue(VisionRequestCoverage.full.includesDocumentsAndText)
        XCTAssertTrue(VisionRequestCoverage.full.includesSaliencyAndPose)
    }

    func testReusableAudioBufferListGrowsForMoreThanEightNonInterleavedBuffers() {
        let storage = ReusableAudioBufferList(maximumBuffers: 8)
        let initialPointer = storage.pointer
        let required = ReusableAudioBufferList.requiredByteCount(maximumBuffers: 12)

        storage.ensureCapacity(byteCount: required)

        XCTAssertGreaterThanOrEqual(storage.byteCount, required)
        XCTAssertNotEqual(storage.pointer, initialPointer)
        let grownPointer = storage.pointer
        storage.ensureCapacity(byteCount: required - 1)
        XCTAssertEqual(storage.pointer, grownPointer)
    }

    func testThrottledAudioMergeRetainsPeakClippingAndDropoutEvidence() {
        let first = makeAudioSample { values in
            values.peakLevel = 0.92
            values.averageLevel = 0.18
            values.clippingFraction = 0.12
            values.baselineLevelEstimate = 0.08
            values.dropoutDetected = true
        }
        let latest = makeAudioSample { values in
            values.peakLevel = 0.35
            values.averageLevel = 0.24
            values.clippingFraction = 0.01
            values.baselineLevelEstimate = 0.05
        }

        let merged = mergedAudioSample(first, latest)

        XCTAssertEqual(merged.peakLevel, 0.92)
        XCTAssertEqual(merged.averageLevel, 0.24)
        XCTAssertEqual(merged.clippingFraction, 0.12)
        XCTAssertEqual(merged.baselineLevelEstimate, 0.05)
        XCTAssertTrue(merged.dropoutDetected)
    }

    /// A transient resign-active (Control Center, alerts, Siri) only covers the preview.
    @MainActor
    func testResignActiveDuringATakeShowsThePrivacyCoverWithoutStoppingIt() {
        let store = makeLiveStore()
        let active = transaction(generation: 3)
        store.liveIsActive = true
        store.activeRecordingTransaction = active
        store.isRecording = true
        store.capture.recording = CaptureSessionController.Recording(
            transaction: active,
            artifacts: SessionStore(rootDirectory: temporaryDirectory),
            temporaryURL: temporaryDirectory.appendingPathComponent("staging.mov"),
            destinationURL: temporaryDirectory.appendingPathComponent("recording.mov"),
            didStart: false,
            stopRequested: false,
            finalizing: false
        )
        var stopEvents = 0
        store.capture.transactionEventSink = { event in
            if case .recordingStopRequested = event { stopEvents += 1 }
        }

        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        let mainDrained = expectation(description: "main queue drained")
        DispatchQueue.main.async { mainDrained.fulfill() }
        wait(for: [mainDrained], timeout: 1)
        let sessionQueueDrained = expectation(description: "session queue drained")
        store.capture.sessionQueue.async { sessionQueueDrained.fulfill() }
        wait(for: [sessionQueueDrained], timeout: 1)

        XCTAssertFalse(store.appIsActive)
        XCTAssertTrue(store.privacyCoverIsVisible)
        XCTAssertTrue(store.isRecording)
        XCTAssertTrue(store.liveIsActive)
        XCTAssertEqual(store.activeRecordingTransaction, active)
        XCTAssertEqual(store.capture.recording?.stopRequested, false)
        XCTAssertEqual(stopEvents, 0)
    }

    @MainActor
    func testKeptUnverifiedRecordingCompletesTheTakeWithoutRollback() {
        let store = makeLiveStore()
        let active = transaction(generation: 5)
        store.activeRecordingTransaction = active
        store.isFinalizingRecording = true
        var rollbackEvents = 0
        store.capture.transactionEventSink = { event in
            if case .recordingRollbackCompleted = event { rollbackEvents += 1 }
        }

        store.handleTransactionEvent(.recordingKeptUnverified(active, "synthetic policy failure"))
        let sessionQueueDrained = expectation(description: "session queue drained")
        store.capture.sessionQueue.async { sessionQueueDrained.fulfill() }
        wait(for: [sessionQueueDrained], timeout: 1)

        XCTAssertNil(store.activeRecordingTransaction)
        XCTAssertFalse(store.isFinalizingRecording)
        XCTAssertFalse(store.isRecording)
        XCTAssertEqual(store.recordStatusMessage, TakeOutcomeText.kept(nil))
        XCTAssertEqual(rollbackEvents, 0)
    }

    /// A late attachment after the watchdog fired replaces its "not confirmed" status.
    @MainActor
    func testDeferredSuccessfulAttachmentReportsTheSavedTake() {
        let store = makeLiveStore()
        let deferred = transaction(generation: 8)
        let url = temporaryDirectory.appendingPathComponent("recording.mov")
        store.deferredArtifactTransactions[deferred] = ()
        store.recordStatusMessage = TakeOutcomeText.unconfirmed

        store.resolveDeferredFinishedRecording(deferred, url: url, outcome: .attached)

        XCTAssertNil(store.deferredArtifactTransactions[deferred])
        XCTAssertEqual(store.recordStatusMessage, "Aufnahme gespeichert.")
        XCTAssertEqual(store.lastTakeOutcome, TakeOutcome(kind: .saved, messageDE: "Aufnahme gespeichert."))

        // A newer take owns the status line; the late success must not overwrite it.
        let older = transaction(generation: 9)
        store.deferredArtifactTransactions[older] = ()
        store.activeRecordingTransaction = transaction(generation: 10)
        store.recordStatusMessage = "Aufnahme läuft."
        store.resolveDeferredFinishedRecording(older, url: url, outcome: .attached)
        XCTAssertEqual(store.recordStatusMessage, "Aufnahme läuft.")
    }

    @MainActor
    private func makeLiveStore() -> LiveStore {
        LiveStore(appStore: AppStore(
            store: SessionStore(rootDirectory: temporaryDirectory),
            bootstrapMode: .deferred
        ))
    }

    private func transaction(generation: Int) -> RecordingTransaction {
        RecordingTransaction(sessionID: UUID(), transactionID: UUID(), generation: generation)
    }

    @MainActor
    private func configureReadySession(for appStore: AppStore) {
        var contextValues = SessionContext.Values()
        contextValues.subject = "Mathematik"
        contextValues.lessonGoal = "Brueche vergleichen"
        var grantValues = ConsentGrant.Values()
        grantValues.scopes = [.collection, .localReflection]
        grantValues.documentIdentifier = "local-test"
        grantValues.documentVersion = "1"
        grantValues.participantGroupPseudonym = "test-group"
        grantValues.expiresAt = Date().addingTimeInterval(3_600)
        var sessionValues = CaptureSession.Values()
        sessionValues.context = SessionContext(contextValues)
        sessionValues.consentGrants = [ConsentGrant(grantValues)]
        appStore.replaceSession(CaptureSession(sessionValues))
    }

    private func readyAudioSample() -> AudioLevelSample {
        AudioLevelSample({
            var values = AudioLevelSample.Values()
            values.peakLevel = 0.25
            values.averageLevel = 0.2
            values.channelCount = 1
            values.sampleRate = 48_000
            return values
        }())
    }

    private func directFrameAnalysis(cvWasRefreshed: Bool = true) -> LiveFrameAnalysis {
        LiveFrameAnalysis(
            metrics: FrameAnalyzer().analyze(luminance: Array(repeating: 0.5, count: 16), width: 4, height: 4),
            cv: .fixtureClassroomPresent(),
            cvWasRefreshed: cvWasRefreshed
        )
    }

    @MainActor
    private func recordingStartRequest(for store: LiveStore, readiness: SessionReadiness) -> RecordingStartRequest {
        RecordingStartRequest(
            url: temporaryDirectory.appendingPathComponent("recording.mp4"),
            stagedURL: temporaryDirectory.appendingPathComponent("recording.staging.mp4"),
            allowDespiteWarnings: false,
            readiness: readiness,
            sessionID: store.appStore.session.id,
            transactionID: UUID(),
            artifacts: store.appStore.recordingArtifacts
        )
    }
}

/// A spoken-audio check pauses Live capture. If the app leaves the foreground mid-check,
/// capture must stay off while inactive and restart once the app is active again.
@MainActor
final class SpokenAudioCheckInactivityTests: XCTestCase {
    func testInactivityDuringACheckDefersTheCaptureResumeUntilActive() {
        let model = SpokenAudioCheckModel()
        var resumeCount = 0
        model.resumeCapture = { resumeCount += 1 }
        model.phase = .recording

        model.cancelForInactivity()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(resumeCount, 0)

        // inactive → background → inactive must not lose the pending resume.
        model.cancelForInactivity()
        XCTAssertEqual(resumeCount, 0)

        model.resumeAfterInactivity()
        XCTAssertEqual(resumeCount, 1)
        model.resumeAfterInactivity()
        XCTAssertEqual(resumeCount, 1)
    }

    func testInactivityWithoutARunningCheckDoesNotStartCapture() {
        let model = SpokenAudioCheckModel()
        var resumeCount = 0
        model.resumeCapture = { resumeCount += 1 }
        model.phase = .completed

        model.cancelForInactivity()
        model.resumeAfterInactivity()
        XCTAssertEqual(resumeCount, 0)
    }

    /// The camera records through the same audio session; a system overlay must not cut its sound.
    func testOnlyACheckThatUsesTheAudioSessionSwitchesItOff() {
        let model = SpokenAudioCheckModel()
        var changes: [Bool] = []
        model.setAudioSessionActive = { changes.append($0) }

        model.cancelForInactivity()
        model.cancel(resumeCapture: false)
        XCTAssertEqual(changes, [])

        model.usesAudioSession = true
        model.phase = .recording
        model.cancelForInactivity()
        model.cancelForInactivity()
        XCTAssertEqual(changes, [false])
    }

    func testStartupRemovesAVoiceRecordingLeftByACutOffCheck() async throws {
        let folder = FileManager.default.temporaryDirectory
        let left = folder.appendingPathComponent("Videographr-SpokenCheck-\(UUID().uuidString).m4a")
        let other = folder.appendingPathComponent("Andere-\(UUID().uuidString).m4a")
        try Data([1]).write(to: left)
        try Data([1]).write(to: other)
        addTeardownBlock { try? FileManager.default.removeItem(at: other) }
        let root = folder.appendingPathComponent("SpokenCheckCleanup-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        await AppStore(store: SessionStore(rootDirectory: root), bootstrapMode: .deferred).bootstrap()

        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testAnExplicitCancelDropsADeferredResume() {
        let model = SpokenAudioCheckModel()
        var resumeCount = 0
        model.resumeCapture = { resumeCount += 1 }
        model.phase = .playing

        model.cancelForInactivity()
        model.cancel(resumeCapture: false) // leaving Live or switching sessions
        model.resumeAfterInactivity()
        XCTAssertEqual(resumeCount, 0)
    }
}

/// A take cut off by app termination stays preserved until the operator decides.
@MainActor
final class InterruptedTakeRecoveryAppTests: XCTestCase {
    func testInterruptedTakeIsOfferedNeverDeletedImplicitlyAndDiscardedOnlyOnRequest() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("InterruptedTake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(rootDirectory: root)
        var session = CaptureSession()
        let transactionID = UUID()
        var assetValues = SessionMediaAsset.Values()
        assetValues.role = .ownRecorded
        assetValues.relativePath = "\(session.id.uuidString).mp4"
        let asset = SessionMediaAsset(assetValues)
        var manifestValues = CaptureTakeManifest.Values()
        manifestValues.id = transactionID
        manifestValues.sessionID = session.id
        manifestValues.mediaAssetID = asset.id
        manifestValues.lifecycleState = .prepared
        XCTAssertTrue(RecordingStateMachine.prepare(PreparedRecordingMutation(
            transactionID: transactionID,
            asset: asset,
            decision: CaptureDecision(),
            manifest: CaptureTakeManifest(manifestValues),
            provenance: BuildProvenanceFactory.capture(for: .evidenceSafe),
            preparedAt: Date()
        ), in: &session))
        XCTAssertTrue(RecordingStateMachine.began(transactionID: transactionID, in: &session, at: Date()))
        try store.save(session)
        let staged = try store.prepareStagedRecordingURL(for: session.id, transactionID: transactionID)
        try Data("synthetic partial take".utf8).write(to: staged)

        let appStore = AppStore(store: store, bootstrapMode: .deferred)
        await appStore.bootstrap()
        XCTAssertEqual(appStore.bootstrapState, .ready)
        let pending = await appStore.pendingInterruptedTakeIDs()
        XCTAssertEqual(pending, [transactionID])
        XCTAssertEqual(appStore.session.takeManifests.first?.effectiveLifecycleState, .completionUnknown)

        // This synthetic take carries no frozen authorization, so recovery refuses and keeps the media.
        _ = await appStore.recoverInterruptedTake(transactionID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertEqual(appStore.session.takeManifests.first?.effectiveLifecycleState, .completionUnknown)

        // Still pending after the refused recovery; Live refuses a new take on this condition.
        let stillPending = await appStore.pendingInterruptedTakeIDs()
        XCTAssertEqual(stillPending, [transactionID])

        let outcome = await appStore.discardInterruptedTake(transactionID)
        XCTAssertEqual(outcome, "Unterbrochene Aufnahme verworfen.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertEqual(appStore.session.takeManifests.first?.effectiveLifecycleState, .failed)
        let remaining = await appStore.pendingInterruptedTakeIDs()
        XCTAssertTrue(remaining.isEmpty)
    }

    /// Only a refused frozen consent fails a written take; any other failure keeps its media.
    func testAttachmentKeepsMediaOnNonConsentFailureAndFailsOnlyOnRefusedConsent() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AttachmentOutcome-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(rootDirectory: root)
        let appStore = AppStore(store: store, bootstrapMode: .deferred)
        await appStore.bootstrap()
        XCTAssertEqual(appStore.bootstrapState, .ready)
        let runtimeStatus = CaptureRuntimeStatus(audioRoute: "Test")

        // The canonical file is no playable movie: inspection fails, consent is still valid.
        let kept = try Self.recordingTake(in: store, consentStillGranted: true)
        appStore.recordingTransactionsOfThisLaunch.insert(kept.transaction.transactionID)
        let keptOutcome = await appStore.attachRecording(
            for: kept.transaction, finalizedURL: kept.canonicalURL, runtimeStatus: runtimeStatus
        )
        XCTAssertEqual(keptOutcome, .kept)
        let staged = try store.interruptedTakeURL(
            sessionID: kept.transaction.sessionID, transactionID: kept.transaction.transactionID
        )
        let keptMediaExists = staged.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            || FileManager.default.fileExists(atPath: kept.canonicalURL.path)
        XCTAssertTrue(keptMediaExists)
        let keptSession = try XCTUnwrap(try store.load(id: kept.transaction.sessionID))
        XCTAssertEqual(keptSession.takeManifests.first?.effectiveLifecycleState, .completionUnknown)
        XCTAssertEqual(appStore.interruptedTakeCandidateIDs(in: keptSession), [kept.transaction.transactionID])

        // The frozen grant is gone: the take fails and LiveStore rolls its media back.
        let refused = try Self.recordingTake(in: store, consentStillGranted: false)
        let refusedOutcome = await appStore.attachRecording(
            for: refused.transaction, finalizedURL: refused.canonicalURL, runtimeStatus: runtimeStatus
        )
        XCTAssertEqual(refusedOutcome, .refused)
        let refusedSession = try XCTUnwrap(try store.load(id: refused.transaction.sessionID))
        XCTAssertEqual(refusedSession.takeManifests.first?.effectiveLifecycleState, .failed)
    }

    /// Consent covered the take, but its end date passed before the take was saved: the operator decides.
    func testATakeWhoseConsentExpiredAfterItsEndIsKeptUntilTheOperatorDecides() async throws {
        let (appStore, store) = try await emptyStore()
        let take = try Self.recordingTake(in: store, consentStillGranted: true, began: -100, consentEnds: -50)
        try FileManager.default.removeItem(at: take.canonicalURL)
        try await Self.writeUncompressedMovie(to: take.canonicalURL)
        appStore.select(take.transaction.sessionID)
        try await eventually { appStore.session.id == take.transaction.sessionID }
        appStore.recordingTransactionsOfThisLaunch.insert(take.transaction.transactionID)

        let outcome = await appStore.attachRecording(
            for: take.transaction, finalizedURL: take.canonicalURL, runtimeStatus: CaptureRuntimeStatus(audioRoute: "Test")
        )
        XCTAssertEqual(outcome, .kept)
        XCTAssertEqual(appStore.unresolvedTakeIDs, [take.transaction.transactionID])
        XCTAssertEqual(appStore.session.takeManifests.first?.effectiveLifecycleState, .completionUnknown)

        let message = await appStore.recoverInterruptedTake(take.transaction.transactionID)
        XCTAssertEqual(message, "Unterbrochene Aufnahme geprüft und übernommen.")
        XCTAssertEqual(appStore.session.takeManifests.first?.effectiveLifecycleState, .finalized)
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.canonicalURL.path))
    }

    func testWithdrawingConsentDeletesAnInterruptedTakeAndNothingElse() async throws {
        let (appStore, store) = try await emptyStore()
        let take = try Self.recordingTake(in: store, consentStillGranted: true)
        let other = try Self.recordingTake(in: store, consentStillGranted: true)
        await appStore.bootstrap()
        appStore.select(take.transaction.sessionID)
        try await eventually { appStore.unresolvedTakeIDs == [take.transaction.transactionID] }

        appStore.withdrawConsent()
        try await eventually { appStore.session.takeManifests.first?.effectiveLifecycleState == .failed && appStore.unresolvedTakeIDs.isEmpty }

        XCTAssertFalse(FileManager.default.fileExists(atPath: take.canonicalURL.path))
        XCTAssertNil(try store.interruptedTakeURL(sessionID: take.transaction.sessionID, transactionID: take.transaction.transactionID))
        XCTAssertEqual(try store.load(id: take.transaction.sessionID)?.takeManifests.first?.effectiveLifecycleState, .failed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.canonicalURL.path))
    }

    /// The app ended between storing a withdrawal and deleting its take.
    func testAWithdrawnTakeIsDeletedWhenItsSessionOpensAndAReplacedConsentKeepsIt() async throws {
        for withdrawn in [true, false] {
            let (_, store) = try await emptyStore()
            let take = try Self.recordingTake(in: store, consentStillGranted: true, began: -100)
            var session = try XCTUnwrap(store.load(id: take.transaction.sessionID))
            if withdrawn {
                session.withdrawConsentGrants(at: Date())
            } else {
                session.replaceConsentGrants(with: ConsentGrantDraft(
                    scopes: [.collection, .localReflection], documentIdentifier: "new", documentVersion: "2",
                    participantGroupPseudonym: "test-group", expiresAt: nil
                ), at: Date())
            }
            try store.save(session)
            let appStore = AppStore(store: store, bootstrapMode: .deferred)
            await appStore.bootstrap()
            appStore.select(session.id)
            try await eventually { appStore.session.id == session.id }
            let expected: CaptureTakeLifecycleState = withdrawn ? .failed : .completionUnknown
            try await eventually { appStore.session.takeManifests.first?.effectiveLifecycleState == expected }
            XCTAssertEqual(FileManager.default.fileExists(atPath: take.canonicalURL.path), !withdrawn)
        }
    }

    private func eventually(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<1_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition was not met in time", line: line)
    }

    /// Two seconds of QuickTime under an MP4 name, like a recording of the app. Without a codec it can
    /// also be written where no video encoder is available.
    private static func writeUncompressedMovie(to url: URL) async throws {
        var pixels: CVPixelBuffer?, format: CMVideoFormatDescription?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, 64, 36, kCVPixelFormatType_32BGRA, attributes, &pixels)
        let image = try XCTUnwrap(pixels)
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        let description = try XCTUnwrap(format)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: description)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData, writer.status == .writing { try await Task.sleep(for: .milliseconds(1)) }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 5), presentationTimeStamp: CMTime(value: Int64(frame), timescale: 5),
                decodeTimeStamp: .invalid
            )
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: image, formatDescription: description, sampleTiming: &timing, sampleBufferOut: &sample
            )
            XCTAssertTrue(input.append(try XCTUnwrap(sample)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    private func emptyStore() async throws -> (AppStore, SessionStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("KeptTake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(rootDirectory: root)
        let appStore = AppStore(store: store, bootstrapMode: .deferred)
        await appStore.bootstrap()
        XCTAssertEqual(appStore.bootstrapState, .ready)
        return (appStore, store)
    }

    /// Saves a recording take with a frozen consent snapshot and writes a non-movie file at its
    /// canonical URL inside the test's store root.
    static func recordingTake(
        in store: SessionStore,
        consentStillGranted: Bool,
        began: TimeInterval = 0,
        consentEnds: TimeInterval = 3_600
    ) throws -> (transaction: RecordingTransaction, canonicalURL: URL) {
        var grantValues = ConsentGrant.Values()
        grantValues.scopes = [.collection, .localReflection]
        grantValues.documentIdentifier = "local-test"
        grantValues.documentVersion = "1"
        grantValues.participantGroupPseudonym = "test-group"
        let beganAt = Date().addingTimeInterval(began)
        grantValues.grantedAt = beganAt.addingTimeInterval(-1)
        grantValues.expiresAt = Date().addingTimeInterval(consentEnds)
        var sessionValues = CaptureSession.Values()
        sessionValues.consentGrants = [ConsentGrant(grantValues)]
        var session = CaptureSession(sessionValues)
        let authorization = try XCTUnwrap(session.captureAuthorizationSnapshot(at: beganAt))
        let transactionID = UUID()
        var assetValues = SessionMediaAsset.Values()
        assetValues.role = .ownRecorded
        assetValues.relativePath = "\(session.id.uuidString).mp4"
        let asset = SessionMediaAsset(assetValues)
        var manifestValues = CaptureTakeManifest.Values()
        manifestValues.id = transactionID
        manifestValues.sessionID = session.id
        manifestValues.mediaAssetID = asset.id
        manifestValues.lifecycleState = .prepared
        manifestValues.authorization = authorization
        XCTAssertTrue(RecordingStateMachine.prepare(PreparedRecordingMutation(
            transactionID: transactionID,
            asset: asset,
            decision: CaptureDecision(),
            manifest: CaptureTakeManifest(manifestValues),
            provenance: BuildProvenanceFactory.capture(for: .evidenceSafe),
            preparedAt: beganAt
        ), in: &session))
        XCTAssertTrue(RecordingStateMachine.began(transactionID: transactionID, in: &session, at: beganAt))
        if !consentStillGranted { session.consentGrants = [] }
        try store.save(session)
        let canonicalURL = try store.prepareRecordingURL(for: session)
        try Data("synthetic unplayable take".utf8).write(to: canonicalURL)
        return (RecordingTransaction(sessionID: session.id, transactionID: transactionID, generation: 1), canonicalURL)
    }
}
