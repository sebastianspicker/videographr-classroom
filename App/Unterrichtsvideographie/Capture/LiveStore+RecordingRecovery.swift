import Foundation
import SessionCore
import UIKit

/// A finished take waiting for the device to be unlocked.
struct PostponedAttachment {
    let transaction: RecordingTransaction
    let url: URL
    let runtimeStatus: CaptureRuntimeStatus
    /// What the failed attempt reported, to be withdrawn when the retry succeeds.
    var storeError: String?
}

extension LiveStore {
    // MARK: Locked files

    internal func filesWereLocked(since losses: Int) -> Bool {
        protectedDataLosses != losses || !system.protectedDataIsAvailable()
    }

    internal func isAwaitingUnlock(_ transaction: RecordingTransaction) -> Bool {
        postponedAttachments.contains { $0.transaction == transaction }
    }

    /// Session and media files cannot be read while the device is locked. The movie itself is
    /// complete, so its check waits instead of being put before the operator.
    internal func postponeAttachment(_ item: PostponedAttachment) {
        cancelWatchdog(.metadataAttachment, for: item.transaction)
        postponedAttachments.append(item)
        appStore.setTakeIsBeingSaved(true, item.transaction.transactionID)
        if activeRecordingTransaction == nil || acceptsRecordingEvent(for: item.transaction) {
            recordStatusMessage = TakeOutcomeText.waitingForUnlock
        }
        endRecordingBackgroundTask(for: item.transaction)
    }

    /// Each waiting take gets one attempt per unlock. A take waits again only if the device was
    /// locked during its attempt; if it is unlocked by now, no further event would start the next one.
    internal func retryPostponedAttachments() async {
        while !postponedAttachments.isEmpty, system.protectedDataIsAvailable() {
            let waiting = postponedAttachments
            postponedAttachments = []
            for item in waiting { await retryAttachment(item) }
        }
    }

    private func retryAttachment(_ item: PostponedAttachment) async {
        let transaction = item.transaction
        guard acceptsRecordingEvent(for: transaction) || deferredArtifactTransactions[transaction] != nil else {
            appStore.setTakeIsBeingSaved(false, transaction.transactionID)
            return
        }
        let lossesBefore = protectedDataLosses
        armMetadataAttachmentWatchdog(for: transaction, reading: item.url)
        beginRecordingBackgroundTask(for: transaction)
        var outcome = await attachPostponed(item)
        if outcome == .kept, filesWereLocked(since: lossesBefore) {
            postponeAttachment(item)
            return
        }
        if outcome == .attached, let storeError = item.storeError, appStore.lastStoreError == storeError {
            appStore.lastStoreError = nil
        }
        appStore.setTakeIsBeingSaved(false, transaction.transactionID)
        if outcome == .kept, await appStore.discardWithdrawnTakes(sessionID: transaction.sessionID).contains(transaction.transactionID) {
            outcome = .refused
        }
        concludeAttachment(transaction, url: item.url, outcome: outcome)
    }

    /// Waiting for the unlock may have outlasted the consent, and media that a locked device kept until
    /// now stays for the operator to decide. Only a withdrawn consent or a deleted session takes it along.
    private func attachPostponed(_ item: PostponedAttachment) async -> RecordingAttachmentOutcome {
        let transaction = item.transaction
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            // The first attempt already put the movie back into staging as an interrupted take.
            await appStore.recordingCompletionIsUnknown(transaction)
            guard appStore.session.id == transaction.sessionID else { return .kept }
            _ = await appStore.recoverInterruptedTake(transaction.transactionID, continuesSaving: true)
            let manifest = appStore.session.takeManifests.first { $0.id == transaction.transactionID }
            return manifest?.effectiveLifecycleState == .finalized ? .attached : .kept
        }
        do {
            try await appStore.attachFinalizedMedia(
                for: transaction, finalizedURL: item.url, runtimeStatus: item.runtimeStatus
            )
            return .attached
        } catch RecordingFinalizationError.sessionDeleted {
            return .refused
        } catch {
            return await appStore.keepUnresolvedTake(transaction, reason: error.localizedDescription) ? .kept : .refused
        }
    }

    // MARK: End of a take

    /// Closes the take whether it is still on screen or already released by a watchdog.
    @discardableResult
    internal func concludeTake(_ transaction: RecordingTransaction, _ kind: TakeOutcome.Kind, message: String) -> Bool {
        if acceptsRecordingEvent(for: transaction) {
            completeRecordingTransaction(transaction, kind, message: message)
            return true
        }
        return closeDeferredTransaction(transaction, kind, message: message)
    }

    @discardableResult
    internal func closeDeferredTransaction(
        _ transaction: RecordingTransaction, _ kind: TakeOutcome.Kind, message: String
    ) -> Bool {
        guard deferredArtifactTransactions.removeValue(forKey: transaction) != nil else { return false }
        takeEndReasons[transaction] = nil
        publishOutcome(TakeOutcome(kind: kind, messageDE: message), of: transaction)
        endRecordingBackgroundTask(for: transaction)
        return true
    }

    /// A late result must not replace what a newer take reports.
    internal func publishOutcome(_ outcome: TakeOutcome, of transaction: RecordingTransaction) {
        guard activeRecordingTransaction == nil, latestTake == nil || latestTake == transaction else { return }
        lastTakeOutcome = outcome
        recordStatusMessage = outcome.messageDE
    }

    internal func completeRecordingTransaction(
        _ transaction: RecordingTransaction, _ kind: TakeOutcome.Kind, message: String
    ) {
        guard acceptsRecordingEvent(for: transaction) else { return }
        isStartingRecording = false
        isRecording = false
        isFinalizingRecording = false
        stopRequestedDuringStart = false
        cancelWatchdog(.startAcknowledgement, for: transaction)
        cancelWatchdog(.finalization, for: transaction)
        cancelWatchdog(.metadataAttachment, for: transaction)
        expirationRecoveryWorkItem?.cancel()
        expirationRecoveryWorkItem = nil
        freezeTakeLength()
        activeRecordingTransaction = nil
        takeEndReasons[transaction] = nil
        publishOutcome(TakeOutcome(kind: kind, messageDE: message), of: transaction)
        clearPreparedRecording(transaction)
        updateIdleTimer()
        endRecordingBackgroundTask(for: transaction)
    }

    internal func beginRecordingBackgroundTask(for transaction: RecordingTransaction) {
        guard recordingBackgroundTasks[transaction] == nil else { return }
        let task = system.beginBackgroundTask { [weak self] in
            self?.handleBackgroundExpiration(for: transaction)
        }
        if task != .invalid {
            recordingBackgroundTasks[transaction] = task
        } else if expirationRecoveryWorkItem == nil {
            handleBackgroundExpiration(for: transaction)
        }
    }

    internal func handleBackgroundExpiration(for transaction: RecordingTransaction) {
        // Also for a take the screen has released: an expired task that is not ended kills the app.
        defer { endRecordingBackgroundTask(for: transaction) }
        guard acceptsRecordingEvent(for: transaction) else { return }
        noteTakeEnd(.backgroundTimeExpired, for: transaction)
        capture.requestStop(transaction: transaction, reason: .backgroundTimeExpired)
        isStartingRecording = false
        isRecording = false
        isFinalizingRecording = true
        freezeTakeLength()
        canRetryCapture = true
        recordStatusMessage = TakeOutcomeText.unconfirmed
        scheduleExpirationRecovery(for: transaction)
    }

    internal func scheduleExpirationRecovery(for transaction: RecordingTransaction) {
        expirationRecoveryWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.acceptsRecordingEvent(for: transaction) else { return }
            self.releaseExpiredTransactionUI(transaction)
            self.capture.abandonIfUnreported(transaction)
        }
        expirationRecoveryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: workItem)
    }

    /// Frees the screen only. The file may still be closing or being checked, so the background
    /// task stays until the take really ends or iOS withdraws the time.
    internal func releaseExpiredTransactionUI(_ transaction: RecordingTransaction) {
        guard acceptsRecordingEvent(for: transaction) else { return }
        cancelWatchdog(.startAcknowledgement, for: transaction)
        cancelWatchdog(.finalization, for: transaction)
        cancelWatchdog(.metadataAttachment, for: transaction)
        isStartingRecording = false
        isRecording = false
        isFinalizingRecording = false
        stopRequestedDuringStart = false
        freezeTakeLength()
        activeRecordingTransaction = nil
        publishOutcome(TakeOutcome(kind: .kept, messageDE: TakeOutcomeText.unconfirmed), of: transaction)
        updateIdleTimer()
        deferredArtifactTransactions[transaction] = ()
        clearPreparedRecording(transaction)
        Task { await appStore.recordingCompletionIsUnknown(transaction) }
        canRetryCapture = true
        expirationRecoveryWorkItem = nil
    }

    internal func armStartAcknowledgementWatchdog(for transaction: RecordingTransaction) {
        startAcknowledgementWatchdogWorkItem?.cancel()
        recordingWatchdogs.arm(.startAcknowledgement, for: transaction)
        let workItem = DispatchWorkItem { [weak self] in
            self?.expireStartAcknowledgementWatchdog(for: transaction)
        }
        startAcknowledgementWatchdogWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: workItem)
    }

    internal func armFinalizationWatchdog(for transaction: RecordingTransaction) {
        finalizationWatchdogWorkItem?.cancel()
        recordingWatchdogs.arm(.finalization, for: transaction)
        let workItem = DispatchWorkItem { [weak self] in
            self?.expireFinalizationWatchdog(for: transaction)
        }
        finalizationWatchdogWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: workItem)
    }

    internal func armMetadataAttachmentWatchdog(for transaction: RecordingTransaction, reading url: URL) {
        guard acceptsRecordingEvent(for: transaction) else { return }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // shortcut: assumes ≥250 MB/s read+hash on device, measure on the slowest supported device
        let timeout = 8 + Double(size) / 250_000_000
        metadataAttachmentWatchdogWorkItem?.cancel()
        recordingWatchdogs.arm(.metadataAttachment, for: transaction)
        let workItem = DispatchWorkItem { [weak self] in
            self?.expireMetadataAttachmentWatchdog(for: transaction)
        }
        metadataAttachmentWatchdogWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: workItem)
    }

    internal func cancelWatchdog(
        _ phase: RecordingTransactionWatchdogs<RecordingTransaction>.Phase,
        for transaction: RecordingTransaction
    ) {
        guard recordingWatchdogs.cancel(phase, for: transaction) else { return }
        if phase == .startAcknowledgement {
            startAcknowledgementWatchdogWorkItem?.cancel()
            startAcknowledgementWatchdogWorkItem = nil
            return
        }
        if phase == .finalization {
            finalizationWatchdogWorkItem?.cancel()
            finalizationWatchdogWorkItem = nil
            return
        }
        metadataAttachmentWatchdogWorkItem?.cancel()
        metadataAttachmentWatchdogWorkItem = nil
    }

    internal func expireStartAcknowledgementWatchdog(for transaction: RecordingTransaction) {
        guard recordingWatchdogs.expire(.startAcknowledgement, for: transaction), acceptsRecordingEvent(for: transaction) else { return }
        startAcknowledgementWatchdogWorkItem = nil
        noteTakeEnd(.startUnconfirmed, for: transaction)
        capture.requestStop(transaction: transaction, reason: .startUnconfirmed)
        releaseExpiredTransactionUI(transaction)
        capture.abandonIfUnreported(transaction)
    }

    internal func expireFinalizationWatchdog(for transaction: RecordingTransaction) {
        guard recordingWatchdogs.expire(.finalization, for: transaction), acceptsRecordingEvent(for: transaction) else { return }
        finalizationWatchdogWorkItem = nil
        releaseExpiredTransactionUI(transaction)
        capture.abandonIfUnreported(transaction)
    }

    internal func expireMetadataAttachmentWatchdog(for transaction: RecordingTransaction) {
        guard recordingWatchdogs.expire(.metadataAttachment, for: transaction), acceptsRecordingEvent(for: transaction) else { return }
        metadataAttachmentWatchdogWorkItem = nil
        releaseExpiredTransactionUI(transaction)
    }

    internal func endRecordingBackgroundTask(for transaction: RecordingTransaction) {
        guard let task = recordingBackgroundTasks.removeValue(forKey: transaction) else { return }
        system.endBackgroundTask(task)
    }
}
