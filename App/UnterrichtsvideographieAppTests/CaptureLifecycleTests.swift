import AVFoundation
import XCTest
import GuidanceEngine
import SessionCore

@testable import Unterrichtsvideographie

/// Everything that can end or outlast a take besides the operator's stop button.
@MainActor
final class CaptureLifecycleTests: XCTestCase {
    private final class SystemLog {
        var idleTimer: [Bool] = []
        var expirationHandlers: [() -> Void] = []
        var endedTasks: [UIBackgroundTaskIdentifier] = []
        var protectedDataIsAvailable = true
        var audioInput: CaptureAudioInput?
    }

    private let builtIn = CaptureAudioInput(portType: "MicrophoneBuiltIn", portID: "built-in", dataSourceID: "1")
    private let usb = CaptureAudioInput(portType: "USBAudio", portID: "usb", dataSourceID: nil)

    // MARK: Consent

    func testOnlyALostConsentOfTheRunningTakeStopsIt() {
        let (store, _) = makeStore()
        let take = runningTake(in: store)
        let stops = recordStops(of: store)

        store.enforceCaptureAuthorization(true, transactionID: take.transactionID)
        store.enforceCaptureAuthorization(false, transactionID: UUID())
        drain(store)
        XCTAssertEqual(stops(), [])
        XCTAssertTrue(store.isRecording)

        store.enforceCaptureAuthorization(false, transactionID: take.transactionID, reason: .authorizationExpiring)
        store.enforceCaptureAuthorization(false, transactionID: take.transactionID)
        drain(store)
        XCTAssertEqual(stops(), [.authorizationExpiring])
        XCTAssertTrue(store.isFinalizingRecording)
        XCTAssertEqual(store.takeEndReasons[take], .authorizationExpiring)
    }

    // MARK: Background, interruption, runtime error

    func testBackgroundEndsTheTakeOnceAndHoldsABackgroundTask() {
        let (store, log) = makeStore()
        let take = runningTake(in: store)
        let stops = recordStops(of: store)

        post(UIApplication.didEnterBackgroundNotification)
        post(UIApplication.didEnterBackgroundNotification)
        drain(store)

        XCTAssertEqual(stops(), [.background])
        XCTAssertTrue(store.privacyCoverIsVisible)
        XCTAssertFalse(store.liveIsActive)
        XCTAssertEqual(log.expirationHandlers.count, 1)
        XCTAssertNotNil(store.recordingBackgroundTasks[take])
        XCTAssertEqual(store.recordStatusMessage, TakeOutcomeText.finalizing(.background))
    }

    func testInterruptionNamesItsCauseUntilTheTakeIsClosedAndAfterANewStart() {
        let (store, _) = makeStore()
        let take = runningTake(in: store)
        let stops = recordStops(of: store)

        post(AVCaptureSession.wasInterruptedNotification, object: store.session, reason: 4)
        drain(store)
        XCTAssertEqual(stops(), [.interruption(.secondApp)])
        XCTAssertTrue(store.privacyCoverIsVisible)
        XCTAssertTrue(store.canRetryCapture)

        store.concludeAttachment(take, url: URL(fileURLWithPath: "/dev/null"), outcome: .attached)
        let text = TakeOutcomeText.saved(.interruption(.secondApp))
        XCTAssertEqual(store.lastTakeOutcome, TakeOutcome(kind: .saved, messageDE: text))
        store.start()
        XCTAssertEqual(store.lastTakeOutcome?.messageDE, text)
    }

    func testReturningToTheForegroundStartsAgainWithoutAnInterruptionEnd() {
        let (store, _) = makeStore()
        store.viewWantsLive = true
        store.liveIsActive = true

        post(AVCaptureSession.wasInterruptedNotification, object: store.session, reason: 1)
        XCTAssertFalse(store.liveIsActive)
        post(UIApplication.didBecomeActiveNotification)

        XCTAssertTrue(store.liveIsActive)
        XCTAssertFalse(store.captureIsInterrupted)
        store.handleRuntimeEvent(.frame(store.lifecycleGeneration, LiveFrameAnalysis(
            metrics: FrameMetrics(), cv: .empty
        )))
        XCTAssertFalse(store.privacyCoverIsVisible)
    }

    func testRuntimeErrorEndsTheTakeAndOffersARetry() {
        let (store, _) = makeStore()
        runningTake(in: store)
        let stops = recordStops(of: store)

        store.handleRuntimeError(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test."]))
        drain(store)

        XCTAssertEqual(stops(), [.captureError("Test.")])
        XCTAssertTrue(store.canRetryCapture)
        XCTAssertTrue(store.privacyCoverIsVisible)
        XCTAssertEqual(store.recordStatusMessage, TakeOutcomeText.finalizing(.captureError("Test.")))
    }

    func testRetryingTheCameraNeverEndsATake() {
        let (store, _) = makeStore()
        runningTake(in: store)
        let stops = recordStops(of: store)
        store.viewWantsLive = true
        store.canRetryCapture = true

        store.retryCapture()
        drain(store)

        XCTAssertEqual(stops(), [])
        XCTAssertTrue(store.isRecording)
    }

    func testAnUnrequestedEndStopsTheClockAndIsNamedInTheOutcome() {
        let (store, _) = makeStore()
        let take = runningTake(in: store)
        store.handleTransactionEvent(.recordingBegan(take))
        XCTAssertNotNil(store.recordingStartedAt)

        store.handleTransactionEvent(.recordingEndedUnexpectedly(take, .storageFull, detail: nil))
        XCTAssertFalse(store.isRecording)
        XCTAssertTrue(store.isFinalizingRecording)
        XCTAssertNotNil(store.finalRecordingSeconds)

        store.handleTransactionEvent(.recordingKeptUnverified(take, "test"))
        XCTAssertEqual(store.lastTakeOutcome, TakeOutcome(kind: .kept, messageDE: TakeOutcomeText.kept(.storageFull)))
        XCTAssertNil(store.takeEndReasons[take])
    }

    // MARK: Watchdogs

    func testEachWatchdogReleasesOnlyItsOwnTakeAndKeepsTheBackgroundTask() {
        let phases: [(RecordingTransactionWatchdogs<RecordingTransaction>.Phase, (LiveStore, RecordingTransaction) -> Void)] = [
            (.startAcknowledgement, { $0.expireStartAcknowledgementWatchdog(for: $1) }),
            (.finalization, { $0.expireFinalizationWatchdog(for: $1) }),
            (.metadataAttachment, { $0.expireMetadataAttachmentWatchdog(for: $1) })
        ]
        for (phase, expire) in phases {
            let (store, log) = makeStore()
            let take = runningTake(in: store)
            store.beginRecordingBackgroundTask(for: take)
            store.recordingWatchdogs.arm(phase, for: take)

            expire(store, transaction())
            XCTAssertEqual(store.activeRecordingTransaction, take)

            expire(store, take)
            XCTAssertNil(store.activeRecordingTransaction)
            XCTAssertFalse(store.isRecording)
            XCTAssertNotNil(store.deferredArtifactTransactions[take])
            XCTAssertEqual(store.recordStatusMessage, TakeOutcomeText.unconfirmed)
            XCTAssertEqual(log.endedTasks, [], "The file may still be closing")

            store.handleTransactionEvent(.recordingKeptUnverified(take, "test"))
            XCTAssertEqual(log.endedTasks.count, 1)
            XCTAssertNil(store.deferredArtifactTransactions[take])
        }
    }

    func testExpiredBackgroundTimeAlwaysEndsItsTask() {
        let (store, log) = makeStore()
        let take = runningTake(in: store)
        store.beginRecordingBackgroundTask(for: take)
        store.releaseExpiredTransactionUI(take)
        XCTAssertEqual(log.endedTasks, [])
        log.expirationHandlers[0]()
        XCTAssertEqual(log.endedTasks.count, 1)
        XCTAssertNotNil(store.deferredArtifactTransactions[take])
    }

    // MARK: Locked files

    func testATakeFinishedOnALockedDeviceIsCheckedAfterTheUnlockAndNeverDeleted() async throws {
        for consentStillGranted in [true, false] {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("LockedAttachment-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            addTeardownBlock { try? FileManager.default.removeItem(at: root) }
            let sessions = SessionStore(rootDirectory: root)
            let appStore = AppStore(store: sessions, bootstrapMode: .deferred)
            await appStore.bootstrap()
            let (store, log) = makeStore(appStore)
            let (take, url) = try InterruptedTakeRecoveryAppTests.recordingTake(
                in: sessions, consentStillGranted: consentStillGranted
            )
            store.activeRecordingTransaction = take
            store.latestTake = take
            store.isFinalizingRecording = true

            log.protectedDataIsAvailable = false
            await store.resolveFinishedRecording(transaction: take, url: url)
            await store.retryPostponedAttachments()
            XCTAssertTrue(store.isAwaitingUnlock(take))
            XCTAssertEqual(store.recordStatusMessage, TakeOutcomeText.waitingForUnlock)
            XCTAssertTrue(appStore.recordingTransactionsOfThisLaunch.contains(take.transactionID), "Not offered while it waits")
            XCTAssertEqual(try sessions.load(id: take.sessionID)?.takeManifests.first?.effectiveLifecycleState, .recording)

            log.protectedDataIsAvailable = true
            await store.retryPostponedAttachments()
            XCTAssertFalse(store.isAwaitingUnlock(take))
            XCTAssertFalse(appStore.recordingTransactionsOfThisLaunch.contains(take.transactionID), "Offered once it is kept")
            XCTAssertEqual(store.lastTakeOutcome?.kind, .kept)
            XCTAssertEqual(
                try sessions.load(id: take.sessionID)?.takeManifests.first?.effectiveLifecycleState, .completionUnknown
            )
            let staged = try sessions.interruptedTakeURL(sessionID: take.sessionID, transactionID: take.transactionID)
            XCTAssertTrue(staged != nil || FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testAWithdrawalWhileATakeWaitsForTheUnlockDeletesIt() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("LockedWithdrawal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let sessions = SessionStore(rootDirectory: root)
        let appStore = AppStore(store: sessions, bootstrapMode: .deferred)
        await appStore.bootstrap()
        let (store, log) = makeStore(appStore)
        let (take, url) = try InterruptedTakeRecoveryAppTests.recordingTake(in: sessions, consentStillGranted: true)
        store.activeRecordingTransaction = take
        store.latestTake = take
        store.isFinalizingRecording = true
        log.protectedDataIsAvailable = false
        await store.resolveFinishedRecording(transaction: take, url: url)
        XCTAssertTrue(store.isAwaitingUnlock(take))

        var session = try XCTUnwrap(sessions.load(id: take.sessionID))
        session.withdrawConsentGrants(at: Date())
        try sessions.save(session)
        log.protectedDataIsAvailable = true
        await store.retryPostponedAttachments()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(try sessions.interruptedTakeURL(sessionID: take.sessionID, transactionID: take.transactionID))
        XCTAssertEqual(try sessions.load(id: take.sessionID)?.takeManifests.first?.effectiveLifecycleState, .failed)
        XCTAssertNotEqual(store.lastTakeOutcome?.kind, .kept)
    }

    // MARK: Outcome

    func testAnotherSessionDoesNotInheritTheLastOutcome() {
        let (store, _) = makeStore()
        store.synchronizeSession()
        store.lastTakeOutcome = TakeOutcome(kind: .saved, messageDE: TakeOutcomeText.saved(.operatorStop))
        store.recordStatusMessage = store.lastTakeOutcome?.messageDE
        store.start()
        XCTAssertEqual(store.lastTakeOutcome?.kind, .saved, "It outlasts a new preview")
        store.stop()
        store.bind(to: UUID())
        XCTAssertNil(store.lastTakeOutcome)
        XCTAssertNil(store.recordStatusMessage)
    }

    func testAnOutcomeWaitsForTheReturnToItsOwnSession() {
        let (store, _) = makeStore()
        let take = transaction(), message = TakeOutcomeText.failed("Der Speicher ist voll.")
        store.latestTake = take
        store.bind(to: UUID())
        // The take ends while another session is open.
        store.lastTakeOutcome = TakeOutcome(kind: .failed, messageDE: message)
        store.finalRecordingSeconds = 12
        store.bind(to: UUID())
        XCTAssertNil(store.recordStatusMessage)
        store.bind(to: take.sessionID)
        XCTAssertEqual(store.lastTakeOutcome?.kind, .failed)
        XCTAssertEqual(store.recordStatusMessage, message)
        XCTAssertEqual(store.finalRecordingSeconds, 12)
    }

    func testATakeThatWasDecidedIsNoLongerReportedAsKept() {
        let (store, _) = makeStore()
        store.synchronizeSession()
        store.lastTakeOutcome = TakeOutcome(kind: .kept, messageDE: TakeOutcomeText.kept(.operatorStop))
        XCTAssertTrue(store.appStore.unresolvedTakeIDs.isEmpty)
        store.start()
        XCTAssertNil(store.lastTakeOutcome)
        store.stop()
    }

    // MARK: Device

    func testDeviceStaysAwakeFromThePreviewToTheClosedTake() {
        let (store, log) = makeStore()
        store.liveIsActive = true
        store.handleRuntimeEvent(.sessionStarted(store.lifecycleGeneration))
        XCTAssertEqual(log.idleTimer, [true])
        let take = runningTake(in: store)
        store.handleTransactionEvent(.recordingBegan(take))
        store.stop()
        XCTAssertEqual(log.idleTimer, [true], "The file is still being closed")
        store.handleTransactionEvent(.recordingKeptUnverified(take, "test"))
        XCTAssertEqual(log.idleTimer, [true, false])
    }

    func testFreeStorageIsKnownBeforeATake() {
        let (store, _) = makeStore()
        store.system.freeCapacity = { 123 }
        let known = expectation(description: "capacity published")
        let observation = store.$runtimeStatus
            .first { $0.availableCapacityBytes == 123 }
            .sink { _ in known.fulfill() }
        store.refreshFreeCapacity()
        wait(for: [known], timeout: 5)
        observation.cancel()
    }

    // MARK: Spoken check

    func testSpokenCheckCountsOnlyForTheMicrophoneOfTheTake() {
        let (store, log) = makeStore()
        store.liveIsActive = true
        log.audioInput = builtIn
        store.markSpokenAudioCheckCompleted()

        configure(store, input: nil)
        configure(store, input: builtIn)
        XCTAssertTrue(store.runtimeStatus.spokenAudioCheckCompleted)

        configure(store, input: usb)
        XCTAssertFalse(store.runtimeStatus.spokenAudioCheckCompleted)
        XCTAssertEqual(store.recordStatusMessage, SpokenAudioCheckValidity.microphoneChangedDE)
    }

    func testSpokenCheckWaitsForTheCameraAndFailsWhenItDoesNotStop() async {
        let model = SpokenAudioCheckModel()
        var answer: CheckedContinuation<Bool, Never>?
        let stop = CaptureStop { await withCheckedContinuation { answer = $0 } }
        model.phase = .preparing
        model.scheduleRecordingStart(after: stop)
        while answer == nil { await Task.yield() }
        XCTAssertEqual(model.phase, .preparing)
        answer?.resume(returning: false)
        await model.preparationTask?.value
        XCTAssertEqual(model.phase, .failed("Kamera konnte nicht pausiert werden."))
    }

    // MARK: Helpers

    private func makeStore(_ appStore: AppStore? = nil) -> (LiveStore, SystemLog) {
        let log = SystemLog()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureLifecycle-\(UUID().uuidString)", isDirectory: true)
        let store = LiveStore(appStore: appStore ?? AppStore(
            store: SessionStore(rootDirectory: root), bootstrapMode: .deferred
        ))
        store.system.authorizationStatus = { _ in .denied }
        store.system.audioInput = { log.audioInput }
        store.system.freeCapacity = { nil }
        store.system.protectedDataIsAvailable = { log.protectedDataIsAvailable }
        store.system.isIdleTimerDisabled = { false }
        store.system.setIdleTimerDisabled = { log.idleTimer.append($0) }
        store.system.beginBackgroundTask = { handler in
            log.expirationHandlers.append(handler)
            return UIBackgroundTaskIdentifier(rawValue: log.expirationHandlers.count + 1_000)
        }
        store.system.endBackgroundTask = { log.endedTasks.append($0) }
        return (store, log)
    }

    private func transaction() -> RecordingTransaction {
        RecordingTransaction(sessionID: UUID(), transactionID: UUID(), generation: 1)
    }

    /// A take the controller owns but AVFoundation never started, so a stop only emits its request.
    @discardableResult
    private func runningTake(in store: LiveStore) -> RecordingTransaction {
        let take = transaction()
        store.liveIsActive = true
        store.activeRecordingTransaction = take
        store.latestTake = take
        store.isRecording = true
        store.capture.recording = CaptureSessionController.Recording(
            transaction: take,
            artifacts: RecordingArtifactStub(),
            temporaryURL: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov"),
            destinationURL: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov"),
            didStart: false,
            stopRequested: false,
            finalizing: false
        )
        return take
    }

    /// Counts stop requests while the store still receives every event.
    private func recordStops(of store: LiveStore) -> () -> [TakeEndReason] {
        let deliver = store.capture.transactionEventSink
        var stops: [TakeEndReason] = []
        store.capture.transactionEventSink = { event in
            if case let .recordingStopRequested(_, reason) = event {
                DispatchQueue.main.async { stops.append(reason) }
            }
            deliver?(event)
        }
        return { stops }
    }

    private func configure(_ store: LiveStore, input: CaptureAudioInput?) {
        store.handleRuntimeEvent(.configuration(
            store.lifecycleGeneration, videoConfiguration: "test", audioRoute: "test", audioInput: input
        ))
    }

    private func post(_ name: Notification.Name, object: Any? = nil, reason: Int? = nil) {
        let userInfo = reason.map { [AVCaptureSessionInterruptionReasonKey: $0] }
        NotificationCenter.default.post(name: name, object: object, userInfo: userInfo)
        drainMain()
    }

    private func drain(_ store: LiveStore) {
        let drained = expectation(description: "session queue drained")
        store.capture.sessionQueue.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        drainMain()
    }

    private func drainMain() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}

private struct RecordingArtifactStub: RecordingArtifactSecuring {
    func secureFinalizedRecording(at url: URL) throws {}
    func discardStagedRecording(at url: URL) throws {}
}

/// How the capture owner closes a file, with synthetic files instead of a camera.
final class RecordingFinalizationTests: XCTestCase {
    private var directory: URL!
    private var events: [String] = []

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecordingFinalization-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testAFinishedFileGetsItsFinalName() throws {
        let (controller, recording) = try makeController(content: "movie", finalizing: true)
        controller.finalizeRecording(outputURL: recording.temporaryURL, error: nil)
        XCTAssertEqual(events, ["finished"])
        XCTAssertNil(controller.recording)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recording.destinationURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: recording.temporaryURL.path))
    }

    func testAnOccupiedDestinationKeepsBothFiles() throws {
        let (controller, recording) = try makeController(content: "movie", finalizing: true)
        try Data("other".utf8).write(to: recording.destinationURL)
        controller.finalizeRecording(outputURL: recording.temporaryURL, error: nil)
        XCTAssertEqual(events, ["kept"])
        XCTAssertEqual(try Data(contentsOf: recording.destinationURL), Data("other".utf8))
        XCTAssertEqual(try Data(contentsOf: recording.temporaryURL), Data("movie".utf8))
    }

    func testAMissingFileIsNeverReportedAsFinished() throws {
        let (controller, recording) = try makeController(content: nil, finalizing: true)
        controller.finalizeRecording(outputURL: recording.temporaryURL, error: nil)
        XCTAssertEqual(events, ["kept"])
    }

    func testAnEndWithoutAStopRequestIsAnnouncedFirst() throws {
        let (controller, recording) = try makeController(content: "movie", finalizing: false)
        controller.finalizeRecording(outputURL: recording.temporaryURL, error: AVError(.diskFull))
        XCTAssertEqual(events, ["ended", "kept"])
        XCTAssertEqual(CaptureSessionController.endReason(for: AVError(.diskFull)), .storageFull)
    }

    func testALateReportOfAnotherTakeDoesNotCloseThisOne() throws {
        let (controller, _) = try makeController(content: "movie", finalizing: false)
        controller.finalizeRecording(outputURL: directory.appendingPathComponent("other.mov"), error: nil)
        XCTAssertEqual(events, [])
        XCTAssertNotNil(controller.recording)
    }

    func testAnUnreportedTakeIsReleasedOnlyWhenItsFileIsAtRest() throws {
        let (controller, recording) = try makeController(content: "movie", finalizing: true)
        controller.abandonOnSessionQueue(recording.transaction)
        XCTAssertNotNil(controller.recording, "The file has just been written")

        controller.abandonOnSessionQueue(recording.transaction, now: Date().addingTimeInterval(3_600))
        XCTAssertNil(controller.recording)
        XCTAssertEqual(events, ["kept"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: recording.temporaryURL.path))

        events = []
        let (empty, unstarted) = try makeController(content: nil, finalizing: false, didStart: false)
        empty.abandonOnSessionQueue(unstarted.transaction)
        XCTAssertNil(empty.recording)
        XCTAssertEqual(events, ["failed"])
    }

    private func makeController(
        content: String?, finalizing: Bool, didStart: Bool = true
    ) throws -> (CaptureSessionController, CaptureSessionController.Recording) {
        let controller = CaptureSessionController()
        let name = UUID().uuidString
        let recording = CaptureSessionController.Recording(
            transaction: RecordingTransaction(sessionID: UUID(), transactionID: UUID(), generation: 1),
            artifacts: RecordingArtifactStub(),
            temporaryURL: directory.appendingPathComponent("\(name).staged.mov"),
            destinationURL: directory.appendingPathComponent("\(name).mov"),
            didStart: didStart,
            stopRequested: finalizing,
            finalizing: finalizing
        )
        if let content { try Data(content.utf8).write(to: recording.temporaryURL) }
        controller.recording = recording
        controller.transactionEventSink = { [weak self] event in
            switch event {
            case .recordingFinished: self?.events.append("finished")
            case .recordingKeptUnverified: self?.events.append("kept")
            case .recordingFailed: self?.events.append("failed")
            case .recordingEndedUnexpectedly: self?.events.append("ended")
            default: self?.events.append("other")
            }
        }
        return (controller, recording)
    }
}
