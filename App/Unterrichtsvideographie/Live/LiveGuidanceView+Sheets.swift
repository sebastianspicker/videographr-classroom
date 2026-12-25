import SessionCore
import SwiftUI

extension LiveGuidanceView {
    @ViewBuilder
    func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .details:
            CaptureSheet(title: "Messwerte", closeTitle: "Fertig") { detailsContent }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if stage == .running { runningBar }
                }
                .presentationDetents([.large])
        case .override:
            CaptureSheet(title: "Trotzdem starten", closeTitle: "Abbrechen") { overrideContent }
                .presentationDetents([.large])
        case .spokenCheck:
            CaptureSheet(title: "Sprechprobe", closeTitle: spokenCheckIsDone ? "Fertig" : "Abbrechen") { spokenCheckContent }
                .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        }
    }
}

extension LiveGuidanceView {
    /// The sheet covers the dock, so it tells itself that the take goes on.
    private var runningBar: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: Space.m) {
                RecordingLamp()
                Text(CaptureProgress.clockText(seconds: liveStore.takeSeconds))
                    .font(Typeface.timecodeInline)
                    .monospacedDigit()
                Text("Aufnahme läuft").font(Typeface.label)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Ink.primary)
            .padding(.horizontal, Space.gutterCompact)
            .padding(.vertical, Space.m)
            .background(Ink.surface)
            .overlay(alignment: .top) { Rule() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Aufnahme läuft")
            .accessibilityValue(CaptureProgress.spokenDE(seconds: liveStore.takeSeconds))
        }
    }
}

/// Title and close button above scrolling content. Escape closes it.
private struct CaptureSheet<Content: View>: View {
    let title: String
    let closeTitle: String
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            let arrangement = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.l))
            arrangement {
                Text(title)
                    .font(Typeface.section)
                    .foregroundStyle(Ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button { dismiss() } label: { Text(closeTitle).fixedSize() }
                    .buttonStyle(ActionButtonStyle(kind: .quiet))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("live.sheet.close")
            }
            .padding(.horizontal, Space.gutterCompact)
            .padding(.vertical, Space.s)
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .padding(Space.gutterCompact)
                    .frame(maxWidth: Space.measure, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .captureSurface()
        .presentationBackground(Ink.canvas)
    }
}

// MARK: - Starting despite open points

extension LiveGuidanceView {
    @ViewBuilder
    var overrideContent: some View {
        @Bindable var interface = interface
        let gate = startGate(overrideIsAccepted: true)
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Diese Punkte sind noch offen. Ihre Begründung wird mit der Aufnahme gespeichert.")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(signals.filter { $0.weight == .urgent }) { StatusMark($0.titleDE, kind: .attention) }
            }
            FormField("Warum starten Sie trotzdem?") {
                TextField("Warum starten Sie trotzdem?", text: $interface.overrideReason, prompt: Text("Zum Beispiel: Die Stunde beginnt"), axis: .vertical)
                    .lineLimit(2...4)
                    .fieldInput()
                    .accessibilityIdentifier("live.overrideReason")
            }
            FormField("Pseudonym der aufnehmenden Person", hint: "Kein Klarname. Das Pseudonym bestätigt keine Identität.") {
                TextField("Pseudonym der aufnehmenden Person", text: $interface.operatorPseudonym, prompt: Text("Zum Beispiel: R-01"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .fieldInput(mono: true)
                    .accessibilityIdentifier("live.operatorPseudonym")
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Button("Mit Begründung starten") {
                    interface.overrideIsAccepted = true
                    sheet = nil
                    beginRecording()
                }
                .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
                .disabled(!gate.canStart)
                .accessibilityIdentifier("live.overrideStart")
                if !gate.canStart {
                    Text(gate.offersOverride
                        ? "Begründung und Pseudonym sind nötig."
                        : "Der Start ist gesperrt, bis die offenen Punkte erledigt sind.")
                        .font(Typeface.caption)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Spoken check

extension LiveGuidanceView {
    /// The store decides, because it withdraws the check when the microphone changes.
    var spokenCheckIsDone: Bool {
        liveStore.runtimeStatus.spokenAudioCheckCompleted && !audioCheck.blocksCapture
    }

    private var spokenCheckIsAllowed: Bool {
        SpokenAudioCheckAuthorization.make(
            for: appStore.session, covering: SpokenAudioCheckModel.authorizationWindow
        ) != nil
    }

    @ViewBuilder
    var spokenCheckContent: some View {
        let text = audioCheck.presentation(isDone: spokenCheckIsDone, microphoneChanged: spokenCheckNeedsRepeat)
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                Group {
                    if let kind = text.kind {
                        StatusMark(text.titleDE, kind: kind, prominent: true)
                    } else {
                        Text(text.titleDE).font(Typeface.heading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityIdentifier("live.audioCheck.status")
                Text(text.detailDE)
                    .font(Typeface.body)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if audioCheck.phase == .recording {
                SpokenCheckRail(duration: SpokenAudioCheckModel.recordingDuration)
            }
            spokenCheckButton
        }
        .onChange(of: audioCheck.phase) { _, phase in
            // One short cue at the start. Nothing longer, because the sample would contain it.
            if phase == .recording { announce("Jetzt sprechen") }
            guard phase != .preparing, phase != .recording, phase != .playing, phase != .idle else { return }
            let next = audioCheck.presentation(isDone: phase == .completed, microphoneChanged: false)
            announce("\(next.titleDE). \(next.detailDE)")
        }
    }

    private var spokenCheckNeedsRepeat: Bool {
        liveStore.recordStatusMessage == SpokenAudioCheckValidity.microphoneChangedDE
    }

    @ViewBuilder
    private var spokenCheckButton: some View {
        switch audioCheck.phase {
        case .ready, .playing:
            Button(audioCheck.canPlay ? "Anhören" : "Wird abgespielt …") { audioCheck.play() }
                .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
                .disabled(!audioCheck.canPlay)
                .accessibilityIdentifier("live.audioCheck.play")
        case .preparing, .recording:
            EmptyView()
        case .idle, .completed, .failed:
            VStack(alignment: .leading, spacing: Space.s) {
                if spokenCheckIsDone {
                    Button("Zurück zur Aufnahme") { sheet = nil }
                        .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
                    Button("Wiederholen", action: startSpokenCheck)
                        .buttonStyle(ActionButtonStyle(kind: .quiet))
                } else {
                    Button("Sprechprobe starten", action: startSpokenCheck)
                        .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
                        .disabled(!spokenCheckIsAllowed)
                        .accessibilityHint("Die Kamera hält kurz an, dann sprechen Sie vier Sekunden lang.")
                        .accessibilityIdentifier("live.audioCheck.record")
                    if !spokenCheckIsAllowed {
                        StatusMark("Dafür fehlen die Freigaben Erhebung und Lokale Reflexion.", kind: .attention)
                    }
                }
            }
        }
    }

    private func startSpokenCheck() {
        guard let authorization = SpokenAudioCheckAuthorization.make(
            for: appStore.session,
            covering: SpokenAudioCheckModel.authorizationWindow
        ) else { return }
        // Who repeats the check was not content with the last one.
        liveStore.invalidateSpokenAudioCheck()
        audioCheck.start(
            authorization: authorization,
            currentSession: { appStore.session },
            pauseCapture: { liveStore.stop() },
            resumeCapture: { liveStore.start() },
            playbackCompleted: { liveStore.markSpokenAudioCheckCompleted() }
        )
    }
}

/// Fills over the seconds in which to speak.
private struct SpokenCheckRail: View {
    let duration: TimeInterval
    @State private var startedAt = Date()

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 0.1)) { context in
            CaptureRail(
                fraction: min(1, max(0, context.date.timeIntervalSince(startedAt) / duration)), isRunning: false
            )
        }
    }
}
