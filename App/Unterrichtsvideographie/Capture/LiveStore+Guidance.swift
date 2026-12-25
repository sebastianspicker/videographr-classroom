import Foundation
import ExperimentalResearch
import GuidanceEngine
import QuartzCore
import SessionCore

extension LiveStore {
    internal func configureAndStartSession(generation: Int) {
        guard liveIsActive, generation == lifecycleGeneration else { return }
        capture.start(generation: generation)
    }

    internal func startSimulatorFallback(reason: String, generation: Int) {
        guard liveIsActive, generation == lifecycleGeneration else { return }
#if targetEnvironment(simulator)
        prepareSimulatorFallback(reason: "\(reason) Demo-Modus mit synthetischem Klassenzimmer.")

        scheduleSimulatorUpdates(generation: generation)
#else
        usingSimulatorFallback = false
        isSessionRunning = false
        lastError = reason
        canRetryCapture = true
        recordStatusMessage = "Kamera oder Mikrofon sind nicht verfügbar. Prüfen Sie die Berechtigungen in den Einstellungen."
        updateIdleTimer()
#endif
    }

#if targetEnvironment(simulator)
    private func prepareSimulatorFallback(reason: String) {
        usingSimulatorFallback = true
        lastError = reason
        isSessionRunning = true
        simulatorTimer?.invalidate()
        simulatorTimer = nil
        simulatorTick = 0
        applySimulatorFrame(FrameAnalyzer.syntheticClassroom())
        cvFeatures = .fixtureClassroomPresent()
        audioSample = makeSimulatedAudioSample { values in
            values.peakLevel = 0.28
            values.averageLevel = 0.2
            values.externalMicIndicated = true
        }
        requiresFreshLiveSample = false
        if appIsActive, !captureIsInterrupted { privacyCoverIsVisible = false }
        recomputeGuidanceForNewFrame()
    }

    private func scheduleSimulatorUpdates(generation: Int) {
        simulatorTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.liveIsActive, self.lifecycleGeneration == generation else { return }
                self.simulatorTick += 1
                self.applySimulatorTick(self.simulatorTick)
            }
        }
    }

    private func applySimulatorTick(_ tick: Int) {
        applySimulatorFrame(simulatorFrame(for: tick % 4))
        cvFeatures = simulatorFeatures(for: tick % 10)
        simAudioPhase = (simAudioPhase + 1) % 3
        audioSample = simulatorAudioSample(for: simAudioPhase)
        recomputeGuidanceForNewFrame()
    }

    private func applySimulatorFrame(_ synthetic: (buffer: [Double], width: Int, height: Int)) {
        frameMetrics = FrameAnalyzer().analyze(
            luminance: synthetic.buffer,
            width: synthetic.width,
            height: synthetic.height
        )
    }

    private func simulatorFrame(for phase: Int) -> (buffer: [Double], width: Int, height: Int) {
        var configuration = FrameAnalyzer.SyntheticClassroomConfiguration()
        switch phase {
        case 1:
            configuration.ceilingHeightFraction = 0.48
        case 2:
            configuration.windowSide = .left
            configuration.windowBrightness = 0.99
            configuration.baseLuminance = 0.32
        case 3:
            configuration.boardRect = (0.2, 0.12, 0.6, 0.25)
        default: break
        }
        return FrameAnalyzer.syntheticClassroom(configuration)
    }

    private func simulatorFeatures(for phase: Int) -> CVFeatures {
        let fixtures: [() -> CVFeatures] = [
            CVFeatures.fixtureEmptyRoom,
            CVFeatures.fixturePeopleNoBoard,
            CVFeatures.fixtureBoardNoPeople,
            CVFeatures.fixturePeopleOffZone,
            CVFeatures.fixtureGroupWork,
            CVFeatures.fixtureCircleDiscussion,
            CVFeatures.fixtureExperimentSpread,
            CVFeatures.fixtureSeatworkScattered,
            CVFeatures.fixtureTeacherDemonstration,
            CVFeatures.fixtureClassroomPresent
        ]
        return fixtures[min(max(phase, 0), fixtures.count - 1)]()
    }

    private func simulatorAudioSample(for phase: Int) -> AudioLevelSample {
        switch phase {
        case 0:
            return makeSimulatedAudioSample { $0.peakLevel = 0.01; $0.averageLevel = 0.005 }
        case 1:
            return makeSimulatedAudioSample { $0.peakLevel = 0.3; $0.averageLevel = 0.22; $0.externalMicIndicated = true }
        default:
            return makeSimulatedAudioSample { $0.peakLevel = 0.5; $0.averageLevel = 0.35 }
        }
    }

    private func makeSimulatedAudioSample(_ configure: (inout AudioLevelSample.Values) -> Void) -> AudioLevelSample {
        makeAudioSample { values in
            values.channelCount = 1
            values.sampleRate = 48_000
            configure(&values)
        }
    }
#endif

    /// Re-run direct observability without advancing experimental temporal windows.
    internal func recomputeGuidance() {
        guard !requiresFreshLiveSample else { return }
        publishDirectGuidance(evaluateDirectGuidance())
    }

    /// A newly analyzed camera frame advances the optional research windows exactly once.
    internal func recomputeGuidanceForNewFrame() {
        guard !requiresFreshLiveSample else { return }
        recognitionRun += 1
        let result = evaluateDirectGuidance()

        guard operatingMode == .experimentalResearch else {
            clearExperimentalOutput()
            publishDirectGuidance(result)
            return
        }

        let experimental = researchEngine.evaluate(
            observability: result,
            frame: frameMetrics,
            cv: cvFeatures,
            teachingSituation: teachingSituation,
            analysisFocus: analysisFocus,
            experimentalSignals: ExperimentalCaptureSignals(cv: cvFeatures)
        )
        publishExperimentalOutput(experimental)
        publishDirectGuidance(result)
    }

    private func evaluateDirectGuidance() -> GuidanceResult {
        let orientation = motion.orientation
        let motionMetrics = motion.motionMetrics
        var inputValues = GuidanceInput.Values(
            orientation: orientation ?? OrientationSample(pitchDegrees: 0, rollDegrees: 0),
            frame: frameMetrics
        )
        inputValues.cv = cvFeatures
        inputValues.motion = motionMetrics ?? MotionMetrics()
        inputValues.motionAvailable = orientation != nil && motionMetrics != nil
        return engine.evaluate(GuidanceInput(inputValues))
    }

    private func publishExperimentalOutput(_ experimental: ExperimentalResearchResult) {
        // Temporal scene smoothing is experimental-only and never changes direct observability.
        let output = analysis.advance(
            with: experimental,
            analysisFocus: analysisFocus,
            provenance: BuildProvenanceFactory.researchArtifact
        )
        windowedCoding = output.coding
        experimentalResult = experimental
        latestCodingSnapshot = output.snapshot
        persistSnapshotIfNeeded(output.snapshot)
    }

    private func publishDirectGuidance(_ result: GuidanceResult) {
        rawGuidance = result
        persistCaptureObservation(from: result, force: false)
        guidance = guidanceStabilizer.stabilize(result, at: Date(), recognitionRun: recognitionRun)
        collectTakeNotes()
    }

    /// Hints that need no action during the take vanish with their condition, so they are kept.
    private func collectTakeNotes() {
        guard isRecording else { return }
        takeNoteCollector.collect(filmingPolicy.evaluate(
            visual: guidance, audioSample: audioSample, isRecording: true
        ).rankedTips)
        if takeNotes != takeNoteCollector.notes { takeNotes = takeNoteCollector.notes }
    }

    internal func resetTakeNotes() {
        takeNoteCollector.reset()
        takeNotes = []
    }

    internal func resetAudioEvidence() {
        audioWindow.reset()
        audioSample = AudioLevelSample()
    }

    /// Research windows need the shorter pause; a standard take saves heat and battery.
    internal func updateVisionPace() {
        capture.setVisionPace(isRecordingInStandardMode: isRecording && operatingMode == .evidenceSafe)
    }

    internal func clearExperimentalOutput() {
        latestCodingSnapshot = nil
        windowedCoding = .empty()
        experimentalResult = nil
    }

    private func persistSnapshotIfNeeded(_ snapshot: ResearchCodingSnapshot) {
        guard isRecording, !isFinalizingRecording else { return }
        guard experimentalResult?.hypotheses.hypotheses.isEmpty == false else { return }
        let now = CACurrentMediaTime()
        guard now - lastPersistedSnapshotAt >= 5 else { return }
        guard let boundSessionID = activeBoundSessionID() else { return }
        lastPersistedSnapshotAt = now
        Task { await appStore.attachCodingSnapshot(snapshot, for: boundSessionID, recordingIsActive: true) }
    }

    private func activeBoundSessionID() -> UUID? {
        guard let transaction = activeRecordingTransaction else { return nil }
        guard let boundSessionID else { return nil }
        guard boundSessionID == transaction.sessionID else { return nil }
        return boundSessionID
    }

    internal func persistCaptureObservation(
        from result: GuidanceResult,
        force: Bool,
        kind: CaptureObservationKind = .periodic,
        note: String = CaptureObservation.directSignalsNote
    ) {
        guard let sessionID = captureObservationSessionID(from: result, force: force) else { return }
        guard observationPersistenceIsDue(force: force) else { return }
        var observationValues = CaptureObservation.Values()
        observationValues.kind = kind
        // Everything heard since the previous observation, so that short clipping is not missed.
        let audio = audioWindow.drainInterval() ?? AudioLevelSample()
        observationValues.measurements = CaptureObservation.directMeasurements(guidance: result, audio: audio)
        observationValues.missingReason = CaptureObservation.unavailableReason(guidance: result, audio: audio)
        observationValues.note = note
        let observation = CaptureObservation(observationValues)
        Task { await appStore.attachCaptureObservation(observation, for: sessionID) }
    }

    private func captureObservationSessionID(
        from result: GuidanceResult,
        force: Bool
    ) -> UUID? {
        guard force || isRecording else { return nil }
        guard !result.observability.dimensions.isEmpty else { return nil }
        return activeBoundSessionID()
    }

    private func observationPersistenceIsDue(force: Bool) -> Bool {
        let now = CACurrentMediaTime()
        guard force || now - lastPersistedObservationAt >= 5.0 else { return false }
        lastPersistedObservationAt = now
        return true
    }
}
