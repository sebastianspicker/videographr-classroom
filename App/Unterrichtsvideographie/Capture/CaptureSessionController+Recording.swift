import AVFoundation
import Foundation
import SessionCore

extension CaptureSessionController: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            guard let self, var recording = self.recording,
                  recording.temporaryURL.standardizedFileURL == fileURL.standardizedFileURL
            else { return }
            recording.didStart = true
            self.recording = recording
            self.emitTransaction(.recordingBegan(recording.transaction))
            self.startCapacityMonitor(for: recording)
            if recording.stopRequested {
                self.finishRecordingIfNeeded()
            }
        })
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        sessionQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.finalizeRecording(outputURL: outputFileURL, error: error)
        })
    }

    func finalizeRecording(outputURL: URL, error: Error?) {
        // The staging name carries the transaction: a late report for an abandoned take must not
        // close the one that is running now.
        guard let recording, recording.temporaryURL.lastPathComponent == outputURL.lastPathComponent else { return }
        if recording.didStart, !recording.finalizing || error != nil {
            emitTransaction(.recordingEndedUnexpectedly(
                recording.transaction,
                Self.endReason(for: error),
                detail: (error as NSError?).map { "\($0.domain) \($0.code)" }
            ))
        }
        releaseRecording()
        if recordingSucceeded(error) {
            finalizeSuccessfulRecording(recording, outputURL: outputURL)
        } else {
            discardFailedRecording(recording, error: error)
        }
        stopPendingSessionIfNeeded(for: recording)
        startQueuedSessionIfNeeded()
    }

    private func releaseRecording() {
        stopCapacityMonitor()
        recording = nil
        if let angle = rotation.takeEnded() { applyRotation(angle) }
    }

    static func endReason(for error: Error?) -> TakeEndReason {
        guard let error else { return .interruption(.unspecified) }
        switch (error as? AVError)?.code {
        case .diskFull: return .storageFull
        case .sessionWasInterrupted: return .interruption(.unspecified)
        case .mediaServicesWereReset: return .cameraServiceReset
        case .deviceWasDisconnected: return .deviceDisconnected
        case .deviceInUseByAnotherApplication: return .interruption(.cameraInUse)
        default: return .captureError(error.localizedDescription)
        }
    }

    /// Seconds between the checks whether a silent file writer has given up.
    static let abandonCheckInterval: TimeInterval = 60

    /// Frees the controller when AVFoundation never reports the end of a take; without this every
    /// later start would be refused until the next launch. A file that is still being written or
    /// closed is left alone, however long that takes.
    func abandonIfUnreported(_ transaction: RecordingTransaction, after delay: TimeInterval = 5) {
        sessionQueue.asyncAfter(deadline: .now() + delay, execute: DispatchWorkItem { [weak self] in
            guard let self, self.recording?.transaction == transaction else { return }
            if self.movieOutput?.isRecording == true { self.movieOutput?.stopRecording() }
            self.scheduleAbandonCheck(transaction)
        })
    }

    private func scheduleAbandonCheck(_ transaction: RecordingTransaction) {
        sessionQueue.asyncAfter(deadline: .now() + Self.abandonCheckInterval, execute: DispatchWorkItem { [weak self] in
            self?.abandonOnSessionQueue(transaction)
        })
    }

    func abandonOnSessionQueue(_ transaction: RecordingTransaction, now: Date = Date()) {
        guard let recording, recording.transaction == transaction else { return }
        guard !stagedRecordingIsInUse(recording.temporaryURL, now: now) else {
            scheduleAbandonCheck(transaction)
            return
        }
        releaseRecording()
        discardFailedRecording(recording, error: nil)
        stopPendingSessionIfNeeded(for: recording)
        startQueuedSessionIfNeeded()
    }

    private func stagedRecordingIsInUse(_ url: URL, now: Date) -> Bool {
        guard stagedRecordingHasContent(url) else { return false }
        if movieOutput?.isRecording == true { return true }
        let changedAt = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return changedAt.map { now.timeIntervalSince($0) < Self.abandonCheckInterval } ?? false
    }

    private func finalizeSuccessfulRecording(_ recording: Recording, outputURL: URL) {
        var promoted = false
        do {
            try recording.artifacts.secureFinalizedRecording(at: outputURL)
            guard !promotedArtifacts.isDestinationOwned(recording.destinationURL) else {
                throw CocoaError(.fileWriteFileExists)
            }
            try promoteTemporaryMovie(from: outputURL, to: recording.destinationURL)
            promoted = true
            // Re-verify the local artifact policy under the canonical name.
            try recording.artifacts.secureFinalizedRecording(at: recording.destinationURL)
            guard promotedArtifacts.register(recording.transaction, at: recording.destinationURL) else {
                throw CocoaError(.fileWriteFileExists)
            }
            emitTransaction(.recordingFinished(recording.transaction, recording.destinationURL))
        } catch {
            keepUnverifiedRecording(recording, promoted: promoted, failure: error)
        }
    }

    private func discardFailedRecording(_ recording: Recording, error: Error?) {
        // A non-empty partial movie is often playable; keep it like a take cut off by termination.
        if stagedRecordingHasContent(recording.temporaryURL) {
            emitTransaction(.recordingKeptUnverified(
                recording.transaction,
                error?.localizedDescription ?? "Die Datei wurde nicht abgeschlossen."
            ))
            return
        }
        try? recording.artifacts.discardStagedRecording(at: recording.temporaryURL)
        emitTransaction(.recordingFailed(
            recording.transaction,
            error?.localizedDescription ?? "Die Datei wurde nicht abgeschlossen."
        ))
    }

    private func keepUnverifiedRecording(_ recording: Recording, promoted: Bool, failure: Error) {
        if promoted {
            // Only this transaction promoted the canonical path: stage it again so it is never
            // mistaken for a saved take. If the move fails it stays canonical, which is offered too.
            try? FileManager.default.moveItem(at: recording.destinationURL, to: recording.temporaryURL)
        }
        emitTransaction(.recordingKeptUnverified(
            recording.transaction,
            "Die Datei konnte nicht gesichert werden: \(failure.localizedDescription)"
        ))
    }

    private func stagedRecordingHasContent(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
        return values.isRegularFile == true && (values.fileSize ?? 0) > 0
    }

    private func stopPendingSessionIfNeeded(for recording: Recording) {
        guard pendingStop else { return }
        pendingStop = false
        stopSession(generation: recording.transaction.generation)
    }

    private func startQueuedSessionIfNeeded() {
        guard isActive, let queuedStart else { return }
        self.queuedStart = nil
        activeGeneration = queuedStart.generation
        isActive = true
        pendingStop = false
        videoQueue.async(execute: DispatchWorkItem { [weak self] in self?.videoGeneration = queuedStart.generation })
        audioQueue.async(execute: DispatchWorkItem { [weak self] in
            self?.audioGeneration = queuedStart.generation
            self?.latestAudio = nil
            self?.minimumObservedAudioAverage = nil
            self?.expectedNextAudioPresentationTime = nil
        })
        configureSession(generation: queuedStart.generation)
    }

    private func recordingSucceeded(_ error: Error?) -> Bool {
        guard let error else { return true }
        let nsError = error as NSError
        return (nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }

    private func promoteTemporaryMovie(from temporaryURL: URL, to destinationURL: URL) throws {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: destinationURL.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        try fileManager.moveItem(at: temporaryURL, to: destinationURL)
    }
}
