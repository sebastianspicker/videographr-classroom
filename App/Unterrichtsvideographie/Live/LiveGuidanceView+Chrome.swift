import GuidanceEngine
import SessionCore
import SwiftUI

// MARK: - Arrangement

extension LiveGuidanceView {
    /// Preview and dock keep their places; only the list between them scrolls. At accessibility
    /// sizes the dock keeps button, time and state, and everything else scrolls.
    @ViewBuilder
    func stageArea(_ layout: CaptureScreenLayout) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            accessibleArea(layout)
        } else {
            let arrangement = layout.isSideBySide
                ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            arrangement {
                previewPane
                    .frame(maxWidth: .infinity)
                    .frame(height: layout.previewHeight)
                VStack(spacing: 0) {
                    ScrollView { signalList(layout) }
                    captureDock(layout)
                }
                .frame(width: layout.isSideBySide ? layout.panelWidth : nil)
                .overlay(alignment: .leading) {
                    if layout.isSideBySide { Rectangle().fill(Ink.line).frame(width: 1).accessibilityHidden(true) }
                }
            }
        }
    }

    @ViewBuilder
    private func accessibleArea(_ layout: CaptureScreenLayout) -> some View {
        let scrolling = ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sessionHeading.padding(.horizontal, gutter).padding(.vertical, Space.m)
                previewPane.frame(maxWidth: .infinity).frame(height: layout.previewHeight)
                signalList(layout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if layout.isSideBySide {
            HStack(spacing: 0) {
                scrolling
                ViewThatFits(in: .vertical) {
                    captureDock(layout)
                    ScrollView { captureDock(layout) }
                }
                .frame(width: layout.panelWidth)
                .frame(maxHeight: .infinity)
                .background(Ink.surface)
            }
        } else {
            VStack(spacing: 0) {
                scrolling
                captureDock(layout)
            }
        }
    }

    var gutter: CGFloat { Space.gutterCompact }
}

// MARK: - Top bar

extension LiveGuidanceView {
    @ViewBuilder
    var topBar: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Title and measurements move into the scrolling part, so that the bar stays one line.
            if !liveStore.navigationIsLocked {
                bar { exitButton(showsTitle: true); Spacer(minLength: 0) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                bar { exitButton(showsTitle: true); sessionHeading.fixedSize(); Spacer(minLength: 0); detailsButton }
                bar { exitButton(showsTitle: false); sessionHeading; Spacer(minLength: 0); detailsButton }
            }
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Space.l, content: content)
            .padding(.horizontal, gutter)
            .padding(.vertical, Space.xs)
            .frame(maxWidth: .infinity, minHeight: 56)
            .overlay(alignment: .bottom) { Rule() }
    }

    /// Absent while a take starts or runs. The line under the stop button says why.
    @ViewBuilder
    private func exitButton(showsTitle: Bool) -> some View {
        if !liveStore.navigationIsLocked {
            Button(action: onExit) {
                HStack(spacing: Space.xs) {
                    Image(systemName: "chevron.left").imageScale(.medium)
                    if showsTitle { Text("Sitzung").fixedSize() }
                }
                .frame(minWidth: showsTitle ? nil : Space.xl, alignment: .leading)
            }
            .buttonStyle(ActionButtonStyle(kind: .quiet))
            .accessibilityIdentifier("live.exit")
            .accessibilityLabel("Zur Sitzung")
        }
    }

    var sessionHeading: some View {
        let summary = appStore.session.context.lessonDE
        return VStack(alignment: .leading, spacing: 0) {
            Text(appStore.session.title.isEmpty ? "Neue Sitzung" : appStore.session.title)
                .font(Typeface.heading)
                .foregroundStyle(Ink.primary)
            if !summary.isEmpty {
                Text(summary)
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.tertiary)
            }
        }
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    var detailsButton: some View {
        Button { sheet = .details } label: { Text("Messwerte").fixedSize() }
            .buttonStyle(ActionButtonStyle(kind: .quiet))
            .accessibilityHint("Zeigt Messwerte, Gerät und Freigaben")
            .accessibilityIdentifier("live.inspector.toggle")
    }
}

// MARK: - Dock

extension LiveGuidanceView {
    func captureDock(_ layout: CaptureScreenLayout) -> some View {
        VStack(alignment: .leading, spacing: layout.dockIsCompact ? Space.s : Space.m) {
            timingBlock(layout)
            if !dynamicTypeSize.isAccessibilitySize, !layout.dockIsMinimal, stage != .ended { audioMeter }
            recordBlock
            if !layout.dockIsCompact, stage != .ended { dockHint }
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, layout.dockIsCompact ? Space.m : Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.surface)
        .overlay(alignment: .top) { Rule() }
        .accessibilityElement(children: .contain)
        // The dock always shows the button and the time together, whatever the text size.
        .dynamicTypeSize(...(layout.panelIsNarrow ? DynamicTypeSize.accessibility1 : .accessibility3))
    }

    private func timingBlock(_ layout: CaptureScreenLayout) -> some View {
        let isCompact = layout.dockIsCompact
        return TimelineView(.periodic(from: .now, by: 1)) { _ in
            let progress = CaptureProgress(
                elapsed: TimeInterval(shownSeconds), plannedMinutes: appStore.session.plannedDurationMinutes
            )
            VStack(alignment: .leading, spacing: Space.s) {
                if dynamicTypeSize.isAccessibilitySize {
                    clock(progress, font: Typeface.timecode)
                    recordingState(isCompact: isCompact)
                } else {
                    HStack(alignment: .center, spacing: Space.m) {
                        clock(progress, font: layout.panelIsNarrow ? Typeface.timecodeInline : Typeface.timecode)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: Space.xxs) {
                            recordingState(isCompact: isCompact)
                            Text(progress.planDE)
                                .font(Typeface.valueSmall)
                                .foregroundStyle(Ink.secondary)
                        }
                        .multilineTextAlignment(.trailing)
                    }
                    if !layout.dockIsMinimal { CaptureRail(fraction: progress.fraction, isRunning: stage == .running) }
                }
            }
        }
    }

    /// Before a take the clock reads zero, even if an earlier attempt failed.
    private var shownSeconds: Int {
        switch stage {
        case .idle, .starting: 0
        case .running, .securing: liveStore.takeSeconds
        case .ended: endedSeconds ?? 0
        }
    }

    private func clock(_ progress: CaptureProgress, font: Font) -> some View {
        HStack(spacing: Space.m) {
            if stage == .running {
                RecordingLamp()
            }
            Text(progress.clockText)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(stage == .idle || stage == .starting ? Ink.secondary : Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .layoutPriority(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stage == .ended ? "Länge der Aufnahme" : "Aufnahmezeit")
        .accessibilityValue("\(CaptureProgress.spokenDE(seconds: progress.elapsedSeconds)), \(progress.planDE)")
        .accessibilityAddTraits(stage == .running ? .updatesFrequently : [])
    }

    private func recordingState(isCompact: Bool) -> some View {
        Group {
            switch stage {
            case .idle:
                let gate = startGate
                if gate.reasons.isEmpty {
                    StatusMark("Bereit", kind: .secured)
                } else {
                    StatusMark(isCompact ? gate.openPointsDE : "Noch nicht bereit", kind: .attention)
                }
            case .starting: StatusMark("Startet", kind: .open)
            // The red dot beside the time is the symbol to these words.
            case .running: Text("Aufnahme läuft").font(Typeface.label).foregroundStyle(Ink.primary)
            case .securing: StatusMark("Wird gesichert", kind: .open)
            case .ended:
                let kind = ending?.kind ?? .unconfirmed
                StatusMark(kind.stateDE, kind: kind.mark)
            }
        }
        .accessibilityIdentifier("live.recordingState")
    }

    private var audioMeter: some View {
        HStack(spacing: Space.s) {
            Text("Ton").font(Typeface.caption).foregroundStyle(Ink.secondary)
            LiveAudioMeter(level: audioIsMeasured
                ? max(liveStore.audioSample.peakLevel, liveStore.audioSample.averageLevel) : 0)
                .frame(height: Space.s)
            Text(audioStatusText)
                .font(Typeface.caption)
                .foregroundStyle(audioNeedsAttention ? Ink.attention : Ink.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gemessener Audiopegel")
        .accessibilityValue(audioStatusText)
    }

    @ViewBuilder
    private var recordBlock: some View {
        if stage == .ended {
            switch ending?.kind {
            case .saved: reflectionButton("Jetzt auswerten")
            case .needsDecision: reflectionButton("In der Reflexion prüfen")
            case .unconfirmed, .failed, nil: EmptyView()
            }
        } else {
            Button(action: recordButtonPressed) { Text(recordActionTitle) }
                .buttonStyle(RecordButtonStyle(isRecording: stage == .running, isBusy: stage != .running && stage != .idle))
                .disabled(stage == .running ? false : stage != .idle || !startGate.canStart)
                .keyboardShortcut("r", modifiers: .command)
                .accessibilityIdentifier("live.captureDock")
                .accessibilityHint(stage == .idle ? startGate.hintDE : "")
        }
    }

    private func reflectionButton(_ title: String) -> some View {
        Button(title, action: onOpenReflection)
            .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
            .accessibilityIdentifier("live.openReflection")
    }

    private var recordActionTitle: String {
        switch stage {
        case .idle, .ended: "Aufnahme starten"
        case .starting: "Aufnahme startet …"
        case .running: "Aufnahme beenden"
        case .securing: "Wird gesichert …"
        }
    }

    /// The reason under the button, and the way past it when only technical points are open.
    @ViewBuilder
    var dockHint: some View {
        let offersOverride = stage == .idle && startGate.offersOverride
        let arrangement = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.m))
        arrangement {
            if let hint = dockHintText {
                Text(hint)
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("live.recordStatus")
            }
            if offersOverride {
                Button { sheet = .override } label: { Text("Trotzdem starten").fixedSize() }
                    .buttonStyle(ActionButtonStyle(kind: .quiet))
                    .accessibilityHint("Verlangt eine Begründung")
                    .accessibilityIdentifier("live.forceOverride")
            }
        }
    }

    private var dockHintText: String? {
        switch stage {
        case .idle: startGate.hintDE
        case .starting, .running: "Andere Bereiche sind bis zum Ende der Aufnahme gesperrt."
        case .securing: "Lassen Sie die App geöffnet, bis die Aufnahme gesichert ist."
        case .ended: nil
        }
    }
}

// MARK: - Parts

extension CaptureEnding.Kind {
    var mark: StatusMark.Kind {
        switch self {
        case .saved: .secured
        case .needsDecision, .unconfirmed: .attention
        case .failed: .fault
        }
    }

    var stateDE: String {
        switch self {
        case .saved: "Gespeichert"
        case .needsDecision: "Noch zu prüfen"
        case .unconfirmed: "Noch nicht bestätigt"
        case .failed: "Nicht gespeichert"
        }
    }
}

/// The one control in the shape of a pill. It is red only while a take runs.
struct RecordButtonStyle: ButtonStyle {
    let isRecording: Bool
    /// Between start, take and saved file there is nothing to press, so the symbol disappears.
    var isBusy = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.m) {
            if !isBusy {
                Image(systemName: isRecording ? "stop.fill" : "circle.fill")
                    .imageScale(.medium)
                    .accessibilityHidden(true)
            }
            configuration.label
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Typeface.heading)
        .foregroundStyle(text)
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(fill, in: Capsule())
        .overlay { if !isEnabled { Capsule().strokeBorder(Ink.outline, lineWidth: 1) } }
        .opacity(configuration.isPressed ? 0.72 : 1)
        .contentShape(Capsule())
    }

    private var fill: Color {
        guard isEnabled else { return .clear }
        return isRecording ? Ink.recordingFill : Ink.primary
    }

    private var text: Color {
        guard isEnabled else { return Ink.tertiary }
        return isRecording ? .white : Ink.canvas
    }
}

struct RecordingLamp: View {
    @ScaledMetric(relativeTo: .largeTitle) private var side: CGFloat = 14

    var body: some View {
        Circle().fill(Ink.recording).frame(width: side, height: side).accessibilityHidden(true)
    }
}

/// Elapsed against planned time, between an in point and an out point.
struct CaptureRail: View {
    let fraction: Double
    let isRunning: Bool

    var body: some View {
        GeometryReader { geometry in
            RangeRail(thickness: 6, edge: 3).fill(Ink.line)
            RangeRail(thickness: 0, edge: 3).fill(Ink.tertiary)
            if fraction > 0 {
                let color = isRunning ? Ink.recording : Ink.human
                Rectangle()
                    .fill(color)
                    .frame(width: max(3, geometry.size.width * fraction), height: 6)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                Rectangle().fill(color).frame(width: 3)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// A current amplitude sample, not a calibrated scientific quality scale.
private struct LiveAudioMeter: View {
    let level: Double
    private let segments = 24

    var body: some View {
        HStack(spacing: Space.xxs) {
            ForEach(0..<segments, id: \.self) { index in
                let position = Double(index) / Double(segments)
                Rectangle()
                    .fill(position < level ? (position >= 0.85 ? Ink.attention : Ink.instrument) : Ink.line)
            }
        }
    }
}
