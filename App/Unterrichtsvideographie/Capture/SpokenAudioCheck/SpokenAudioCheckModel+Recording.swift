@preconcurrency import AVFoundation
import SessionCore

extension SpokenAudioCheckModel {
    func prepareProtectedRecording() -> Bool {
        Self.cleanupAbandonedFiles()
        cleanupFile()
        do {
            try reserveProtectedArtifact()
            phase = .preparing
            return true
        } catch {
            phase = .failed(error.localizedDescription)
            return false
        }
    }

    /// The recorder and a capture session that is still running would compete for the audio session.
    func scheduleRecordingStart(after captureStop: CaptureStop) {
        preparationTask?.cancel()
        preparationTask = Task { [weak self] in
            let captureHasStopped = await captureStop.value
            guard !Task.isCancelled else { return }
            guard captureHasStopped else {
                self?.fail("Kamera konnte nicht pausiert werden.")
                return
            }
            do {
                try self?.beginRecording()
            } catch {
                self?.fail(error.localizedDescription)
            }
        }
    }

    func beginRecording() throws {
        guard authorizationIsCurrent(covering: Self.recordingDuration) else {
            cancel(resumeCapture: false)
            return
        }
        try configureAudioSession()
        let recorder = try makeRecorder(for: protectedRecordingURL())
        self.recorder = recorder
        checkedInput = currentAudioInput()
        phase = .recording
    }

    func configureAudioSession() throws {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(
            .playAndRecord,
            mode: .videoRecording,
            options: [.defaultToSpeaker]
        )
        // The capture session picks the built-in microphone that matches the rear camera.
        let builtIn = audioSession.availableInputs?.first { $0.portType == .builtInMic }
        if let rear = builtIn?.dataSources?.first(where: { $0.orientation == .back }) {
            try? builtIn?.setPreferredDataSource(rear)
        }
        usesAudioSession = true
        try setAudioSessionActive(true)
    }

    func protectedRecordingURL() throws -> URL {
        guard let fileURL, isRegularNonSymlinkFile(fileURL) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "Die geschützte temporäre Audiodatei ist nicht verfügbar."
            ])
        }
        return fileURL
    }

    func makeRecorder(for fileURL: URL) throws -> AVAudioRecorder {
        let recorder = try AVAudioRecorder(url: fileURL, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ])
        recorder.delegate = self
        guard recorder.prepareToRecord() else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Mikrofonaufnahme konnte nicht vorbereitet werden."
            ])
        }
        // The recorder creates the file anew, without the protection it was reserved with.
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: fileURL.path)
        guard recorder.record(forDuration: Self.recordingDuration) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Mikrofonaufnahme konnte nicht gestartet werden."
            ])
        }
        return recorder
    }

    func makePlayer(for fileURL: URL) throws -> AVAudioPlayer {
        let player = try AVAudioPlayer(contentsOf: fileURL)
        player.delegate = self
        guard player.prepareToPlay(), player.play() else {
            throw CocoaError(.fileReadUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Wiedergabe konnte nicht gestartet werden."
            ])
        }
        return player
    }

    func recordingFinished(_ finishedRecorder: AVAudioRecorder, successfully: Bool) {
        guard recorder === finishedRecorder, phase == .recording else { return }
        recorder = nil
        guard authorizationIsCurrent() else {
            cancel(resumeCapture: false)
            return
        }
        guard successfully, let fileURL, isRegularNonSymlinkFile(fileURL) else {
            fail("Die temporäre Audiodatei wurde nicht vollständig geschrieben.")
            return
        }
        phase = .ready
    }

    func playbackFinished(_ finishedPlayer: AVAudioPlayer, successfully: Bool) {
        guard player === finishedPlayer, phase == .playing else { return }
        player = nil
        guard authorizationIsCurrent() else {
            cancel(resumeCapture: false)
            return
        }
        guard successfully else {
            fail("Die Wiedergabe wurde nicht vollständig beendet.")
            return
        }
        guard let checkedInput, let current = currentAudioInput(), checkedInput.isSameMicrophone(as: current) else {
            fail(SpokenAudioCheckValidity.microphoneChangedDE)
            return
        }
        playbackCompletion?()
        playbackCompletion = nil
        phase = .completed
        cleanupFile()
        deactivateAudioSession()
        let resume = resumeCapture
        resumeCapture = nil
        clearAuthorization()
        resume?()
    }

    func fail(_ message: String) {
        let mayResume = authorizationIsCurrent()
        preparationTask?.cancel()
        preparationTask = nil
        clearAuthorization()
        stopActiveAudio()
        cleanupFile()
        deactivateAudioSession()
        phase = .failed(message)
        let resume = resumeCapture
        resumeCapture = nil
        playbackCompletion = nil
        if mayResume { resume?() }
    }

    func stopActiveAudio() {
        let activeRecorder = recorder
        recorder = nil
        activeRecorder?.stop()
        let activePlayer = player
        player = nil
        activePlayer?.stop()
    }
}
