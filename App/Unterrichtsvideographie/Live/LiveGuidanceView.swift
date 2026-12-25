@preconcurrency import AVFoundation
import SwiftUI
import GuidanceEngine
import SessionCore

/// The capture screen: preview, what needs attention, and the dock with time and record button.
///
/// It only presents `LiveStore`. Whether a take may start is decided by one `CaptureStartGate`,
/// which the button, the line under it, the rows and the details sheet all read.
struct LiveGuidanceView: View {
    enum Sheet: String, Identifiable {
        case details, override, spokenCheck
        var id: String { rawValue }
    }

    @EnvironmentObject var appStore: AppStore
    @EnvironmentObject var liveStore: LiveStore
    @Environment(InterfaceState.self) var interface
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.openURL) var openURL
    @Environment(\.scenePhase) private var scenePhase
    @StateObject var audioCheck = SpokenAudioCheckModel()
    @State var sheet: Sheet?
    @State var stopQuestionIsVisible = false
    /// Covers the moment between the press and the first state the store publishes.
    @State private var startIsPending = false
    @State private var startRefusal: String?
    @State private var presence = ScreenPresence()

    let filmingPolicy = FilmingGuidancePolicy()
    let onExit: () -> Void
    let onOpenReflection: () -> Void

    init(onExit: @escaping () -> Void = {}, onOpenReflection: @escaping () -> Void = {}) {
        self.onExit = onExit
        self.onOpenReflection = onOpenReflection
    }

    var body: some View {
        // In three steps, because one chain of this length is too much for the type checker.
        followingSession(followingTake(screen))
            .onAppear {
                presence.isVisible = true
                liveStore.synchronizeSession()
                liveStore.start()
            }
            .onDisappear {
                presence.isVisible = false
                audioCheck.cancel(resumeCapture: false)
                liveStore.stop()
            }
    }

    private var screen: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { area in
                stageArea(CaptureScreenLayout(
                    width: area.size.width, height: area.size.height,
                    isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
                ))
            }
        }
        .captureSurface()
        .sheet(item: $sheet, onDismiss: sheetWasClosed) { sheetContent($0) }
        .alert("Aufnahme beenden?", isPresented: $stopQuestionIsVisible) {
            Button("Aufnahme beenden", role: .destructive) { liveStore.stopRecording() }
            Button("Weiter aufnehmen", role: .cancel) {}
        } message: {
            Text("Danach lässt sie sich nicht fortsetzen. In dieser Sitzung ist keine zweite Aufnahme möglich.")
        }
    }

    private func followingTake(_ content: some View) -> some View {
        content
            .onChange(of: stage, initial: true) { _, stage in stageDidChange(to: stage) }
            .onChange(of: announcementState) { old, new in
                if let text = CaptureAnnouncement.textDE(from: old, to: new) { announce(text) }
            }
    }

    private func followingSession(_ content: some View) -> some View {
        content
            .onChange(of: appStore.session.teachingSituation) { _, newValue in
                liveStore.teachingSituation = newValue
            }
            .onChange(of: appStore.session.analysisIntent) { _, newValue in
                liveStore.analysisFocus = newValue
            }
            .onChange(of: appStore.session.operatingMode) { _, _ in
                interface.overrideIsAccepted = false
                liveStore.synchronizeSession()
            }
            .onChange(of: appStore.session.experimentalProtocol) { _, _ in
                liveStore.synchronizeSession()
            }
            .onChange(of: appStore.session.consentGrants) { _, _ in
                audioCheck.invalidateIfUnauthorized(for: appStore.session)
                liveStore.synchronizeSession()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    liveStore.synchronizeSession()
                    audioCheck.resumeAfterInactivity()
                } else {
                    audioCheck.cancelForInactivity()
                }
            }
            .onChange(of: appStore.session.id) { _, _ in
                startRefusal = nil
                audioCheck.cancel(resumeCapture: false)
                liveStore.synchronizeSession()
            }
    }

    private func stageDidChange(to stage: CaptureStage) {
        if stage != .running { stopQuestionIsVisible = false }
        // A take can end by itself; what became of it must not stay behind the measurements.
        if stage == .securing || stage == .ended { sheet = nil }
        switch stage {
        case .running: interface.clearOverride()
        // A refused start keeps the written reason, but the next attempt is a new decision.
        case .idle: interface.overrideIsAccepted = false
        case .starting, .securing, .ended: break
        }
    }

    /// Swiping the sheet away ends a check in progress, and the camera it paused starts again.
    private func sheetWasClosed() {
        // Leaving the area and the app lock also close the sheet, and the camera stays off then.
        guard presence.isVisible else { return }
        if audioCheck.blocksCapture { audioCheck.cancel(resumeCapture: true) }
        if !liveStore.viewWantsLive { liveStore.start() }
    }
}

// MARK: - State

extension LiveGuidanceView {
    var stage: CaptureStage {
        CaptureStage(
            isPreparing: liveStore.isPreparingRecording || startIsPending,
            isStarting: liveStore.isStartingRecording,
            isRecording: liveStore.isRecording,
            isFinalizing: liveStore.isFinalizingRecording,
            hasEnding: ending != nil
        )
    }

    /// A take can still be secured while another session is open; here only the shown session counts.
    private var latestTakeIsShown: Bool { liveStore.latestTake.map { $0.sessionID == appStore.session.id } ?? true }

    var outcome: TakeOutcome? { latestTakeIsShown ? liveStore.lastTakeOutcome : nil }

    var statusDE: String? {
        let text = liveStore.recordStatusMessage
        return outcome == nil && text == liveStore.lastTakeOutcome?.messageDE ? nil : text
    }

    var takeNotes: [PrioritizedTip] { latestTakeIsShown ? liveStore.takeNotes : [] }

    var endedSeconds: Int? { (latestTakeIsShown ? liveStore.finalRecordingSeconds : nil) ?? ending?.seconds }

    var ending: CaptureEnding? {
        CaptureEnding(
            session: appStore.session,
            hasUnresolvedTake: !appStore.unresolvedTakeIDs.isEmpty,
            savedTextDE: outcome?.kind == .saved ? outcome?.messageDE : nil,
            keptTextDE: outcome?.kind == .kept ? outcome?.messageDE : nil,
            failedTextDE: outcome?.kind == .failed ? outcome?.messageDE : nil
        )
    }

    /// Current measurements decide about the start; the screen shows the steadied ones.
    var readiness: SessionReadiness {
        appStore.evaluateReadiness(visual: liveStore.rawGuidance, audio: liveStore.audioSample)
    }

    var startGate: CaptureStartGate { startGate(overrideIsAccepted: interface.overrideIsAccepted) }

    func startGate(overrideIsAccepted: Bool) -> CaptureStartGate {
        var input = CaptureStartGate.Input(readiness: readiness, runtimeStatus: liveStore.runtimeStatus)
        input.cameraDenied = cameraIsDenied
        input.microphoneDenied = microphoneIsDenied
        input.canRetryCapture = liveStore.canRetryCapture
        input.spokenCheckIsRunning = audioCheck.blocksCapture
        input.hasOwnRecording = appStore.session.recordingRelativePath != nil
            || appStore.session.mediaAssets.contains { $0.role == .ownRecorded }
        input.hasUnresolvedTake = !appStore.unresolvedTakeIDs.isEmpty
        input.isSimulator = liveStore.usingSimulatorFallback
        input.plannedMinutes = appStore.session.plannedDurationMinutes
        input.experimentalProblemDE = appStore.session.experimentalProblemDE()
        input.overrideIsAccepted = overrideIsAccepted
        input.overrideReason = interface.overrideReason
        input.operatorPseudonym = interface.operatorPseudonym
        return CaptureStartGate(input)
    }

    var cameraIsDenied: Bool { [.denied, .restricted].contains(liveStore.authorizationStatus) }
    var microphoneIsDenied: Bool { [.denied, .restricted].contains(liveStore.microphoneAuthorizationStatus) }

    /// Live pre-roll + mid-take guidance (always re-evaluated from sensors).
    var filming: FilmingGuidanceSnapshot {
        filmingPolicy.evaluate(
            visual: liveStore.guidance,
            audioSample: liveStore.audioSample,
            isRecording: liveStore.isRecording
        )
    }

    var signals: [CaptureSignal] {
        switch stage {
        case .idle:
            CaptureSignals.beforeTake(
                gate: startGate, guidance: filming, statusDE: statusDE,
                failureDE: startRefusal ?? (outcome?.kind == .failed ? outcome?.messageDE : nil)
            )
        case .running:
            CaptureSignals.duringTake(status: liveStore.runtimeStatus, guidance: filming)
        case .starting, .securing, .ended:
            []
        }
    }

    var showsExperimentalOutput: Bool {
        appStore.session.operatingMode == .experimentalResearch && appStore.session.hasUsableExperimentalProtocol
    }

    private var announcementState: CaptureAnnouncement.State {
        CaptureAnnouncement.State(
            stage: stage, statusDE: statusDE, outcomeDE: outcome?.messageDE,
            warnings: CaptureResourceWarning.current(for: liveStore.runtimeStatus)
        )
    }
}

// MARK: - Actions

extension LiveGuidanceView {
    /// The record button: starts, or asks before it ends the only take of the session.
    func recordButtonPressed() {
        if stage == .running {
            stopQuestionIsVisible = true
        } else {
            beginRecording()
        }
    }

    func beginRecording() {
        guard !startIsPending else { return }
        startIsPending = true
        startRefusal = nil
        let usesOverride = interface.overrideIsAccepted && !startGate.reasons.isEmpty
        Task {
            await liveStore.beginRecording(
                readiness: readiness,
                allowDespiteWarnings: usesOverride,
                overrideReason: interface.overrideReason,
                operatorPseudonym: interface.operatorPseudonym
            )
            startIsPending = false
            guard !liveStore.isStartingRecording, !liveStore.isRecording, !liveStore.isFinalizingRecording else { return }
            startRefusal = liveStore.recordStatusMessage
            // The next attempt is a new decision, also when the refusal came at once.
            interface.overrideIsAccepted = false
            if let startRefusal { announce(startRefusal) }
        }
    }

    func perform(_ action: CaptureStartGate.Action) {
        switch action {
        case .editSession: onExit()
        case .runSpokenCheck: sheet = .spokenCheck
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .retryCapture: liveStore.retryCapture()
        case .reviewTake, .openReflection: onOpenReflection()
        }
    }

    func startNewSession() {
        appStore.newSession()
        onExit()
    }

    func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}

/// Whether the area is on screen. A reference, because it is read after the view was removed.
private final class ScreenPresence {
    var isVisible = false
}

#Preview {
    let appStore = AppStore()
    LiveGuidanceView()
        .environmentObject(appStore)
        .environmentObject(LiveStore(appStore: appStore))
        .environment(InterfaceState())
}
