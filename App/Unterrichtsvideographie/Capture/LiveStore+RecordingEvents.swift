import Foundation
import GuidanceEngine
import SessionCore
import UIKit

extension LiveStore {
    internal func handleRuntimeEvent(_ event: CaptureSessionController.CaptureRuntimeEvent) {
        if handleRuntimeLifecycleEvent(event) { return }
        if handleRuntimeRecordingEvent(event) { return }
        handleRuntimeSampleEvent(event)
    }

    private func handleRuntimeLifecycleEvent(_ event: CaptureSessionController.CaptureRuntimeEvent) -> Bool {
        if handleRuntimeStartupEvent(event) { return true }
        return handleRuntimeShutdownEvent(event)
    }

    private func handleRuntimeStartupEvent(_ event: CaptureSessionController.CaptureRuntimeEvent) -> Bool {
        if case let .sessionStarted(generation) = event {
            handleSessionStarted(generation: generation)
            return true
        }
        if case let .configuration(generation, videoConfiguration, audioRoute, audioInput) = event {
            guard liveIsActive, generation == lifecycleGeneration else { return true }
            runtimeStatus.videoConfiguration = videoConfiguration
            runtimeStatus.audioRoute = audioRoute
            adoptAudioInput(audioInput)
            return true
        }
        return false
    }

    private func handleRuntimeShutdownEvent(_ event: CaptureSessionController.CaptureRuntimeEvent) -> Bool {
        if case let .sessionStopped(generation) = event {
            handleSessionStopped(generation: generation)
            return true
        }
        if case let .fallback(generation, message) = event {
            startSimulatorFallback(reason: message, generation: generation)
            return true
        }
        return false
    }

    private func handleSessionStarted(generation: Int) {
        guard liveIsActive, generation == lifecycleGeneration else { return }
        isSessionRunning = true
        usingSimulatorFallback = false
        captureIsInterrupted = false
        lastError = nil
        updateIdleTimer()
        if recordStatusMessage == nil, UIDevice.current.userInterfaceIdiom == .pad {
            recordStatusMessage = "Öffnen Sie während der Aufnahme keine zweite App, sonst hält das System die Kamera an."
        }
    }

    private func handleSessionStopped(generation: Int) {
        guard generation == lifecycleGeneration else { return }
        isSessionRunning = false
        updateIdleTimer()
    }

    private func handleRuntimeRecordingEvent(_ event: CaptureSessionController.CaptureRuntimeEvent) -> Bool {
        if case let .recordingCapacityUpdated(transaction, availableBytes) = event {
            updateRecordingCapacity(availableBytes, for: transaction)
            return true
        }
        return false
    }

    private func updateRecordingCapacity(_ availableBytes: Int64?, for transaction: RecordingTransaction) {
        guard acceptsRecordingEvent(for: transaction) else { return }
        runtimeStatus.availableCapacityBytes = availableBytes
        // The capacity monitor is the ten second pulse of a take.
        refreshDeviceCondition()
    }

    private func handleRecordingStopRequest(_ transaction: RecordingTransaction, reason: TakeEndReason) {
        noteTakeEnd(reason, for: transaction)
        guard acceptsRecordingEvent(for: transaction) else { return }
        showFinalizing(transaction)
        persistOperationalObservation(kind: .transition, note: reason.textDE)
    }

    internal func noteTakeEnd(_ reason: TakeEndReason, for transaction: RecordingTransaction, reportedByWriter: Bool = false) {
        guard acceptsRecordingEvent(for: transaction) || deferredArtifactTransactions[transaction] != nil else { return }
        takeEndReasons[transaction] = takeEndReasons[transaction]?
            .merged(with: reason, reportedByWriter: reportedByWriter) ?? reason
    }

    private func showFinalizing(_ transaction: RecordingTransaction) {
        isStartingRecording = false
        isRecording = false
        isFinalizingRecording = true
        freezeTakeLength()
        recordStatusMessage = TakeOutcomeText.finalizing(takeEndReasons[transaction])
    }

    internal func freezeTakeLength() {
        guard finalRecordingSeconds == nil, recordingStartedAt != nil else { return }
        finalRecordingSeconds = takeSeconds
    }

    private func handleRuntimeSampleEvent(_ event: CaptureSessionController.CaptureRuntimeEvent) {
        if case let .frame(generation, analysis) = event {
            handleFrame(analysis, generation: generation)
            return
        }
        if case let .audio(generation, sample) = event {
            handleAudioSample(sample, generation: generation)
        }
    }

    private func handleFrame(_ analysis: LiveFrameAnalysis, generation: Int) {
        guard liveIsActive, generation == lifecycleGeneration else { return }
        if isSessionRunning { runtimeRecoveryAttempts = 0 }
        requiresFreshLiveSample = false
        if appIsActive, !captureIsInterrupted { privacyCoverIsVisible = false }
        frameMetrics = analysis.metrics
        cvFeatures = analysis.cv
        if analysis.cvWasRefreshed {
            recomputeGuidanceForNewFrame()
        } else {
            recomputeGuidance()
        }
    }

    private func handleAudioSample(_ sample: AudioLevelSample, generation: Int) {
        guard liveIsActive, generation == lifecycleGeneration else { return }
        audioWindow.append(sample)
        audioSample = audioWindow.current(at: Date())
    }

    internal func handleTransactionEvent(_ event: CaptureSessionController.CaptureTransactionEvent) {
        if case let .recordingStopRequested(transaction, reason) = event {
            handleRecordingStopRequest(transaction, reason: reason)
            return
        }
        if handleRecordingStateEvent(event) { return }
        if handleRecordingCompletionEvent(event) { return }
        if case let .recordingKeptUnverified(transaction, reason) = event {
            handleRecordingKeptUnverified(transaction, reason: reason)
            return
        }
        handleRecordingFailureEvent(event)
    }

    private func handleRecordingStateEvent(_ event: CaptureSessionController.CaptureTransactionEvent) -> Bool {
        if case let .recordingBegan(transaction) = event {
            handleRecordingBegan(transaction)
            return true
        }
        if case let .recordingFinalizing(transaction) = event {
            handleRecordingFinalizing(transaction)
            return true
        }
        if case let .recordingEndedUnexpectedly(transaction, reason, detail) = event {
            handleUnexpectedRecordingEnd(transaction, reason: reason, detail: detail)
            return true
        }
        return false
    }

    /// Nothing is recorded any more, so the screen must not keep saying so while the file is checked.
    private func handleUnexpectedRecordingEnd(_ transaction: RecordingTransaction, reason: TakeEndReason, detail: String?) {
        noteTakeEnd(reason, for: transaction, reportedByWriter: true)
        guard acceptsRecordingEvent(for: transaction) else { return }
        persistOperationalObservation(
            kind: .interruption,
            note: "Aufnahme unerwartet beendet. \(reason.textDE)" + (detail.map { " (\($0))" } ?? "")
        )
        handleRecordingFinalizing(transaction)
    }

    private func handleRecordingBegan(_ transaction: RecordingTransaction) {
        guard acceptsRecordingEvent(for: transaction) else { return }
        cancelWatchdog(.startAcknowledgement, for: transaction)
        Task { await appStore.markRecordingBegan(transaction) }
        let finalizationAlreadyRequested = stopRequestedDuringStart || isFinalizingRecording
        recordingStartedAt = .now
        isStartingRecording = false
        isRecording = !finalizationAlreadyRequested
        isFinalizingRecording = finalizationAlreadyRequested
        recordStatusMessage = finalizationAlreadyRequested
            ? TakeOutcomeText.finalizing(takeEndReasons[transaction])
            : "Aufnahme läuft."
        updateIdleTimer()
        recordResourceWarningChanges()
        persistCaptureObservation(
            from: rawGuidance,
            force: true,
            kind: .transition,
            note: "AVCaptureFileOutput hat den Aufnahmestart bestätigt."
        )
    }

    private func handleRecordingFinalizing(_ transaction: RecordingTransaction) {
        guard acceptsRecordingEvent(for: transaction) else { return }
        cancelWatchdog(.startAcknowledgement, for: transaction)
        armFinalizationWatchdog(for: transaction)
        showFinalizing(transaction)
    }

    private func handleRecordingCompletionEvent(_ event: CaptureSessionController.CaptureTransactionEvent) -> Bool {
        if case let .recordingFinished(transaction, url) = event {
            handleRecordingFinished(transaction, url: url)
            return true
        }
        if case let .recordingRollbackCompleted(transaction, rollbackError) = event {
            handleRecordingRollback(transaction, rollbackError: rollbackError)
            return true
        }
        return false
    }

    private func handleRecordingFinished(_ transaction: RecordingTransaction, url: URL) {
        cancelWatchdog(.startAcknowledgement, for: transaction)
        cancelWatchdog(.finalization, for: transaction)
        armMetadataAttachmentWatchdog(for: transaction, reading: url)
        Task { [weak self] in
            await self?.resolveFinishedRecording(transaction: transaction, url: url)
        }
    }

    private func handleRecordingRollback(_ transaction: RecordingTransaction, rollbackError: String?) {
        cancelWatchdog(.finalization, for: transaction)
        cancelWatchdog(.metadataAttachment, for: transaction)
        if acceptsRecordingEvent(for: transaction) {
            completeRecordingTransaction(transaction, .failed, message: rollbackStatus(rollbackError))
            return
        }
        guard closeDeferredTransaction(transaction, .failed, message: rollbackStatus(rollbackError)) else { return }
        if let rollbackError {
            artifactRecoveryDiagnostic = "Lokale Aufnahmebereinigung fehlgeschlagen: \(rollbackError). Beim nächsten App-Start wird sie erneut geprüft."
        }
    }

    private func rollbackStatus(_ rollbackError: String?) -> String {
        if let rollbackError {
            return "Aufnahme nicht übernommen. Die Datei konnte noch nicht gelöscht werden: \(rollbackError)"
        }
        return TakeOutcomeText.refused
    }

    private func handleRecordingFailureEvent(_ event: CaptureSessionController.CaptureTransactionEvent) {
        guard case let .recordingFailed(transaction, message) = event else { return }
        cancelWatchdog(.startAcknowledgement, for: transaction)
        cancelWatchdog(.finalization, for: transaction)
        cancelWatchdog(.metadataAttachment, for: transaction)
        let reason = takeEndReasons[transaction].flatMap { $0 == .operatorStop ? nil : $0.textDE }
        guard concludeTake(transaction, .failed, message: TakeOutcomeText.failed(reason ?? message)) else { return }
        Task { await appStore.recordingDidFail(transaction, reason: message) }
    }

    /// Written media that could not be secured is kept for an operator decision, never failed.
    private func handleRecordingKeptUnverified(_ transaction: RecordingTransaction, reason: String) {
        cancelWatchdog(.startAcknowledgement, for: transaction)
        cancelWatchdog(.finalization, for: transaction)
        cancelWatchdog(.metadataAttachment, for: transaction)
        guard concludeTake(transaction, .kept, message: TakeOutcomeText.kept(takeEndReasons[transaction])) else { return }
        Task {
            guard !(await appStore.keepUnresolvedTake(transaction, reason: reason)) else { return }
            publishOutcome(TakeOutcome(kind: .failed, messageDE: TakeOutcomeText.refused), of: transaction)
        }
    }

    internal func acceptsRecordingEvent(for transaction: RecordingTransaction) -> Bool {
        activeRecordingTransaction == transaction
    }

    internal func resolveFinishedRecording(transaction: RecordingTransaction, url: URL) async {
        guard acceptsRecordingEvent(for: transaction) || deferredArtifactTransactions[transaction] != nil else { return }
        let statusAtEnd = runtimeStatus
        guard system.protectedDataIsAvailable() else {
            postponeAttachment(PostponedAttachment(transaction: transaction, url: url, runtimeStatus: statusAtEnd))
            return
        }
        let lossesBefore = protectedDataLosses
        let outcome = await appStore.attachRecording(
            for: transaction,
            finalizedURL: url,
            runtimeStatus: statusAtEnd
        )
        if outcome == .kept, filesWereLocked(since: lossesBefore) {
            postponeAttachment(PostponedAttachment(
                transaction: transaction, url: url, runtimeStatus: statusAtEnd, storeError: appStore.lastStoreError
            ))
            await retryPostponedAttachments()
            return
        }
        concludeAttachment(transaction, url: url, outcome: outcome)
    }

    internal func concludeAttachment(_ transaction: RecordingTransaction, url: URL, outcome: RecordingAttachmentOutcome) {
        cancelWatchdog(.metadataAttachment, for: transaction)
        if acceptsRecordingEvent(for: transaction) {
            resolveActiveFinishedRecording(transaction, url: url, outcome: outcome)
            return
        }
        resolveDeferredFinishedRecording(transaction, url: url, outcome: outcome)
    }

    private func resolveActiveFinishedRecording(
        _ transaction: RecordingTransaction,
        url: URL,
        outcome: RecordingAttachmentOutcome
    ) {
        switch outcome {
        case .attached:
            break
        case .refused:
            isStartingRecording = false
            isRecording = false
            isFinalizingRecording = true
            recordStatusMessage = "Aufnahme wird nicht übernommen…"
            capture.rollbackPromotedRecording(url, for: transaction)
            return
        case .kept:
            capture.confirmPromotedRecording(for: transaction)
            completeRecordingTransaction(
                transaction, .kept, message: TakeOutcomeText.kept(takeEndReasons[transaction])
            )
            return
        }
        capture.confirmPromotedRecording(for: transaction)
        completeRecordingTransaction(
            transaction, .saved, message: TakeOutcomeText.saved(takeEndReasons[transaction])
        )
    }

    internal func resolveDeferredFinishedRecording(
        _ transaction: RecordingTransaction,
        url: URL,
        outcome: RecordingAttachmentOutcome
    ) {
        guard deferredArtifactTransactions[transaction] != nil else { return }
        switch outcome {
        case .attached:
            capture.confirmPromotedRecording(for: transaction)
            closeDeferredTransaction(
                transaction, .saved, message: TakeOutcomeText.saved(takeEndReasons[transaction])
            )
        case .refused:
            capture.rollbackPromotedRecording(url, for: transaction)
        case .kept:
            capture.confirmPromotedRecording(for: transaction)
            closeDeferredTransaction(
                transaction, .kept, message: TakeOutcomeText.kept(takeEndReasons[transaction])
            )
        }
    }

}
