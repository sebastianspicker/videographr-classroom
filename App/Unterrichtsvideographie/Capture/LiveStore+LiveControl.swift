import AVFoundation
import Foundation
import ExperimentalResearch
import GuidanceEngine
import SessionCore
import UIKit

extension LiveStore {
    /// Synchronizes durable consent/protocol authority into the transient capture boundary.
    func synchronizeSession() {
        let session = appStore.session
        bind(to: session.id)
        teachingSituation = session.teachingSituation
        analysisFocus = session.analysisIntent
        operatingMode = session.operatingMode == .experimentalResearch
            && session.hasUsableExperimentalProtocol
            && session.experimentalProtocol?.protocolIdentifier != nil
            ? .experimentalResearch
            : .evidenceSafe
        let authorized = activePreparedRecording.map { appStore.recordingAuthorizationIsValid($0) }
            ?? (session.authorizes(ConsentScope.collection) && session.authorizes(ConsentScope.localReflection))
        enforceCaptureAuthorization(authorized, transactionID: activePreparedRecording?.transactionID)
    }

    /// The capture boundary prepares only the AVFoundation request after AppStore durably reserves it.
    /// The screen shows steadied values, so the decision evaluates the current measurement again.
    func beginRecording(
        readiness _: SessionReadiness,
        allowDespiteWarnings: Bool,
        overrideReason: String,
        operatorPseudonym: String
    ) async {
        guard !usingSimulatorFallback else {
            rejectSimulatorRecordingAttempt()
            return
        }
        guard !isPreparingRecording else { return }
        guard verifySpokenAudioCheck(against: system.audioInput()) || allowDespiteWarnings else { return }
        let readiness = appStore.evaluateReadiness(visual: rawGuidance, audio: audioSample)
        guard readiness.canRecord || allowDespiteWarnings else {
            recordStatusMessage = readiness.summaryDE
            return
        }
        isPreparingRecording = true
        defer { isPreparingRecording = false }
        let preparation = AppStore.RecordingPreparation(
            transactionID: UUID(),
            readiness: readiness,
            overrideReason: allowDespiteWarnings ? overrideReason : "",
            operatorPseudonym: operatorPseudonym,
            runtimeStatus: runtimeStatus
        )
        guard let prepared = await appStore.prepareSessionForRecording(preparation) else {
            showRecordingPreparationError(appStore.lastStoreError ?? "Die Sitzung konnte nicht für die Aufnahme vorbereitet werden.")
            return
        }
        guard appStore.recordingAuthorizationIsValid(prepared) else {
            await appStore.cancelPreparedRecording(prepared)
            showRecordingPreparationError("Aufnahme blockiert: die vorbereitende Freigabe ist nicht mehr aktiv.")
            return
        }
        // The microphone may have changed while the session was being saved.
        guard verifySpokenAudioCheck(against: system.audioInput()) else {
            await appStore.cancelPreparedRecording(prepared)
            return
        }
        let started = startRecording(RecordingStartRequest(
            url: prepared.url,
            stagedURL: prepared.stagedURL,
            allowDespiteWarnings: allowDespiteWarnings,
            readiness: readiness,
            sessionID: prepared.sessionID,
            transactionID: prepared.transactionID,
            artifacts: appStore.recordingArtifacts
        ))
        guard started else {
            await appStore.cancelPreparedRecording(prepared)
            return
        }
        activePreparedRecording = prepared
        scheduleAuthorizationDeadline(for: prepared)
    }

    private func scheduleAuthorizationDeadline(for prepared: AppStore.PreparedRecording) {
        captureAuthorizationDeadlineTask?.cancel()
        guard let expiry = prepared.authorization.effectiveExpiresAt else { return }
        let delay = CaptureAuthorizationDeadline.delay(until: expiry, from: Date())
        let nanoseconds = UInt64(min(delay, Double(UInt64.max) / 1_000_000_000) * 1_000_000_000)
        captureAuthorizationDeadlineTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: nanoseconds) } catch { return }
            guard self?.activePreparedRecording?.transactionID == prepared.transactionID else { return }
            self?.enforceCaptureAuthorization(
                false,
                transactionID: prepared.transactionID,
                reason: .authorizationExpiring
            )
        }
    }

    internal func clearPreparedRecording(_ transaction: RecordingTransaction) {
        guard activePreparedRecording?.transactionID == transaction.transactionID else { return }
        captureAuthorizationDeadlineTask?.cancel()
        captureAuthorizationDeadlineTask = nil
        activePreparedRecording = nil
    }

    func start() {
        viewWantsLive = true
        activateLive()
    }

    private func activateLive() {
        guard viewWantsLive else { return }
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        liveIsActive = true
        // Every activation tries again, because AVFoundation reports the end of an interruption only
        // to sessions that were not stopped. If it still holds, it is reported anew.
        captureIsInterrupted = false
        // Vision is configured by the serial capture owner only after this generation's
        // session has been configured and started. Retagging here could mislabel an old frame.
        isSessionRunning = false
        usingSimulatorFallback = false
        lastError = nil
        canRetryCapture = false
        // A capture transaction outlives preview generations. A foreground resume can arrive
        // before the serial capture queue emits `recordingFinalizing`; keep ownership until a
        // tagged terminal event closes it.
        if activeRecordingTransaction == nil {
            isStartingRecording = false
            isRecording = false
            isFinalizingRecording = false
            // How the last take ended must outlast a new preview. A take that waited for a decision
            // and got one is history.
            if lastTakeOutcome?.kind == .kept, latestTakeIsBound, appStore.unresolvedTakeIDs.isEmpty { lastTakeOutcome = nil }
            recordStatusMessage = latestTakeIsBound ? lastTakeOutcome?.messageDE : nil
        }
        invalidateDirectVisualSample()
        experimentalResult = nil
        latestCodingSnapshot = nil
        resetAudioEvidence()
        analysis.reset()
        windowedCoding = .empty()
        lastPersistedSnapshotAt = 0
        refreshFreeCapacity()
        motion.start()
        requestMicThenVideo(generation: generation)
    }

    private var latestTakeIsBound: Bool { latestTake.map { $0.sessionID == boundSessionID } ?? true }

    func bind(to sessionID: UUID) {
        guard boundSessionID != sessionID else { return }
        boundSessionID = sessionID
        latestCodingSnapshot = nil
        lastPersistedSnapshotAt = 0
        invalidateDirectVisualSample()
        resetAudioEvidence()
        invalidateSpokenAudioCheck()
        if activeRecordingTransaction == nil {
            recordingStartedAt = nil
            // Length, hints and outcome belong to the latest take. It may have ended while another session
            // was open, so they wait for the return to its own; screens ask whose take it was.
            if latestTake == nil {
                lastTakeOutcome = nil
                finalRecordingSeconds = nil
                resetTakeNotes()
            }
            recordStatusMessage = latestTakeIsBound ? lastTakeOutcome?.messageDE : nil
        }
        experimentalResult = nil
        windowedCoding = .empty()
        analysis.reset()
    }

    private func requestMicThenVideo(generation: Int) {
        let micStatus = system.authorizationStatus(.audio)
        microphoneAuthorizationStatus = micStatus
        if micStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    self?.microphoneAuthorizationStatus = granted ? .authorized : .denied
                    self?.requestVideo(generation: generation)
                }
            }
        } else {
            requestVideo(generation: generation)
        }
    }

    private func requestVideo(generation: Int) {
        guard liveIsActive, generation == lifecycleGeneration else { return }
        let micStatus = system.authorizationStatus(.audio)
        microphoneAuthorizationStatus = micStatus
        guard micStatus == .authorized else {
            startSimulatorFallback(
                reason: "Mikrofonzugriff ist nicht erlaubt.",
                generation: generation
            )
            return
        }
        let status = system.authorizationStatus(.video)
        authorizationStatus = status
        if status == .authorized {
            configureAndStartSession(generation: generation)
            return
        }
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    self?.handleVideoAuthorization(granted, generation: generation)
                }
            }
            return
        }
        startSimulatorFallback(
            reason: "Kamerazugriff ist nicht erlaubt.",
            generation: generation
        )
    }

    private func handleVideoAuthorization(_ granted: Bool, generation: Int) {
        authorizationStatus = granted ? .authorized : .denied
        guard liveIsActive, lifecycleGeneration == generation else { return }
        if granted {
            configureAndStartSession(generation: generation)
            return
        }
        startSimulatorFallback(reason: "Kamerazugriff ist nicht erlaubt.", generation: generation)
    }

    /// Tear down motion, timers, Vision state, and the capture session (stop recording first if needed).
    /// The result tells when the camera has really stopped, for whoever needs the microphone next.
    @discardableResult
    func stop() -> CaptureStop {
        viewWantsLive = false
        captureAuthorizationDeadlineTask?.cancel()
        captureAuthorizationDeadlineTask = nil
        suspend(reason: appIsActive ? .leftCapture : .background)
        capture.releaseCamera()
        return Task { [capture] in
            await withCheckedContinuation { continuation in
                capture.whenStopped(timeout: 5) { continuation.resume(returning: $0) }
            }
        }
    }

    internal func suspend(reason: TakeEndReason) {
        guard liveIsActive || isRecording || isFinalizingRecording else { return }
        liveIsActive = false
        isSessionRunning = false
        lifecycleGeneration &+= 1
        motion.stop()
        simulatorTimer?.invalidate()
        simulatorTimer = nil
        capture.resetVisionTemporalState()
        invalidateDirectVisualSample()
        if let transaction = activeRecordingTransaction {
            beginRecordingBackgroundTask(for: transaction)
        }
        for transaction in deferredArtifactTransactions.keys where !isAwaitingUnlock(transaction) {
            beginRecordingBackgroundTask(for: transaction)
        }
        updateIdleTimer()
        capture.stopAfterRecordingFinalizes(reason: reason)
    }

    internal func resumeIfDesired() {
        guard viewWantsLive, appIsActive, !captureIsInterrupted, !liveIsActive else { return }
        activateLive()
    }

    func retryCapture() {
        guard canRetryCapture, viewWantsLive, appIsActive, !isStartingRecording, !isRecording else { return }
        runtimeRecoveryAttempts = 0
        canRetryCapture = false
        captureIsInterrupted = false
        suspend(reason: .leftCapture)
        resumeIfDesired()
    }

    /// Surfaces a synchronous recording-preparation failure beside the Live controls.
    func showRecordingPreparationError(_ message: String) {
        guard !isStartingRecording, !isRecording, !isFinalizingRecording else { return }
        recordStatusMessage = "Aufnahme konnte nicht vorbereitet werden: \(message)"
    }

    /// The check has just confirmed that this is still the microphone it recorded with.
    func markSpokenAudioCheckCompleted() {
        checkedAudioInput = system.audioInput()
        runtimeStatus.spokenAudioCheckCompleted = true
    }

    func invalidateSpokenAudioCheck() {
        checkedAudioInput = nil
        runtimeStatus.spokenAudioCheckCompleted = false
    }

    /// Withdraws a completed check when the camera session listens to another microphone.
    @discardableResult
    internal func verifySpokenAudioCheck(against input: CaptureAudioInput?) -> Bool {
        guard runtimeStatus.spokenAudioCheckCompleted,
              !SpokenAudioCheckValidity.holds(checked: checkedAudioInput, current: input)
        else { return true }
        invalidateSpokenAudioCheck()
        if activeRecordingTransaction == nil {
            recordStatusMessage = SpokenAudioCheckValidity.microphoneChangedDE
        }
        return false
    }

    /// Live/UI callers should invoke this whenever local collection/reflection authority changes.
    /// A revoked or expired authority stops an active take rather than merely disabling the next one.
    func enforceCaptureAuthorization(
        _ isAuthorized: Bool,
        transactionID: UUID? = nil,
        reason: TakeEndReason = .authorizationInactive
    ) {
        guard !isAuthorized, let transaction = activeRecordingTransaction else { return }
        if let transactionID, transaction.transactionID != transactionID { return }
        requestRecordingStop(
            transaction: transaction,
            reason: reason
        )
    }

    /// Continuous classroom recording to a local movie file (Derry continuous take).
    /// - Parameters:
    ///   - url: Destination `.mp4`; the capture owner records to a temporary sibling first.
    ///   - allowDespiteWarnings: When true, start even if `readiness.canRecord` is false.
    ///   - readiness: Latest Setup+sensor gate from the Live view.
    @discardableResult
    func startRecording(_ request: RecordingStartRequest) -> Bool {
        guard canStartRecording(request) else { return false }
        let transaction = RecordingTransaction(
            sessionID: request.sessionID,
            transactionID: request.transactionID,
            generation: lifecycleGeneration
        )
        prepareRecordingStart(transaction, request: request)
        capture.startRecording(
            CaptureSessionController.RecordingStartRequest(
                destinationURL: request.url,
                stagedURL: request.stagedURL,
                transaction: transaction,
                artifacts: request.artifacts
            )
        )
        return true
    }

    private func canStartRecording(_ request: RecordingStartRequest) -> Bool {
        guard hasValidRecordingReadiness(request) else { return false }
        if usingSimulatorFallback {
            recordStatusMessage = "Demo-Modus zeigt Vorschau, erzeugt aber keine Medienaufnahme."
            return false
        }
        guard captureSessionIsReadyForRecording() else {
            recordStatusMessage = "Die Kamera ist noch nicht bereit, oder die letzte Aufnahme wird noch gesichert."
            return false
        }
        return true
    }

    private func hasValidRecordingReadiness(_ request: RecordingStartRequest) -> Bool {
        guard !requiresFreshLiveSample else {
            recordStatusMessage = "Aufnahme blockiert: aktuelles direktes Bildsignal fehlt noch."
            return false
        }
        if !request.readiness.canOverrideQualityWarnings {
            recordStatusMessage = "Aufnahme blockiert: aktiver lokaler Freigabedatensatz fehlt."
            return false
        }
        if !request.readiness.canRecord, !request.allowDespiteWarnings {
            recordStatusMessage = "Aufnahme blockiert: \(request.readiness.summaryDE)"
            return false
        }
        return true
    }

    /// A fresh capture generation must not inherit a prior preview's direct visual evidence.
    /// `currentFrame` is an internal readiness marker, replaced only by a generation-matched
    /// frame event in `handleFrame`.
    internal func invalidateDirectVisualSample() {
        requiresFreshLiveSample = true
        privacyCoverIsVisible = true
        frameMetrics = FrameMetrics()
        cvFeatures = .empty
        guidanceStabilizer.reset()
        rawGuidance = GuidanceResult(tips: [], observability: CaptureObservabilityAssessment(dimensions: [
            CaptureObservabilityDimension(.init(
                id: "currentFrame",
                labelDE: "Aktuelles Bildsignal",
                status: .unavailable
            ))
        ]))
        guidance = rawGuidance
    }

    private func captureSessionIsReadyForRecording() -> Bool {
        [
            liveIsActive,
            isSessionRunning,
            !isStartingRecording,
            !isRecording,
            !isFinalizingRecording
        ].allSatisfy { $0 }
    }

    private func prepareRecordingStart(_ transaction: RecordingTransaction, request: RecordingStartRequest) {
        activeRecordingTransaction = transaction
        latestTake = transaction
        lastTakeOutcome = nil
        recordingStartedAt = nil
        finalRecordingSeconds = nil
        canRetryCapture = false
        resetTakeNotes()
        resourceWarningLog = CaptureResourceWarningLog()
        // Levels from before the take do not belong into its first observation.
        _ = audioWindow.drainInterval()
        lastPersistedObservationAt = 0
        lastPersistedSnapshotAt = 0
        stopRequestedDuringStart = false
        isStartingRecording = true
        // `isRecording` becomes true exclusively in the AVFoundation didStart delegate event.
        isRecording = false
        isFinalizingRecording = false
        recordStatusMessage = request.allowDespiteWarnings && !request.readiness.canRecord
            ? "Aufnahme startet trotz technischer Warnungen…"
            : "Aufnahme startet…"
        armStartAcknowledgementWatchdog(for: transaction)
    }

    /// Simulator previews are intentionally non-recording; reject before callers create recording metadata.
    func rejectSimulatorRecordingAttempt() {
        guard usingSimulatorFallback else { return }
        recordStatusMessage = "Demo-Modus zeigt Vorschau, erzeugt aber keine Medienaufnahme."
    }

    /// End the continuous take; file finalize is handled by the movie-output delegate.
    func stopRecording() {
        if usingSimulatorFallback {
            isRecording = false
            recordStatusMessage = "Demo-Aufnahme beendet"
            return
        }
        guard let transaction = activeRecordingTransaction else { return }
        requestRecordingStop(transaction: transaction, reason: .operatorStop)
    }

    private func requestRecordingStop(transaction: RecordingTransaction, reason: TakeEndReason) {
        guard activeRecordingTransaction == transaction, !isFinalizingRecording else { return }
        noteTakeEnd(reason, for: transaction)
        persistCaptureObservation(from: rawGuidance, force: true, kind: .transition, note: reason.textDE)
        if isStartingRecording {
            stopRequestedDuringStart = true
            recordStatusMessage = "Stopp nach Startbestätigung wird angefordert…"
        } else if isRecording {
            isFinalizingRecording = true
            freezeTakeLength()
            recordStatusMessage = TakeOutcomeText.finalizing(takeEndReasons[transaction])
        } else {
            return
        }
        capture.requestStop(transaction: transaction, reason: reason)
    }
}
