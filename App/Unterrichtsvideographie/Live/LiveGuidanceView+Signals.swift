import GuidanceEngine
import SessionCore
import SwiftUI

/// The scrolling part beside or below the preview: what is open, what is fine, how the take ended.
extension LiveGuidanceView {
    func signalList(_ layout: CaptureScreenLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let diagnostic = liveStore.artifactRecoveryDiagnostic {
                CaptureSignalRow(signal: CaptureSignal(id: "artifactRecovery", weight: .note, titleDE: diagnostic))
                    .accessibilityIdentifier("live.artifactRecoveryDiagnostic")
            }
            switch stage {
            case .idle, .running:
                ForEach(signals) { signal in CaptureSignalRow(signal: signal, perform: perform) }
                passingRow
                if stage == .running { laterRow }
            case .starting:
                progressBlock(CaptureNotice(titleDE: "Aufnahme startet"))
            case .securing:
                progressBlock(CaptureNotice(message: liveStore.recordStatusMessage ?? TakeOutcomeText.finalizing(.operatorStop)))
            case .ended:
                endedBlock
            }
            if layout.dockIsCompact, stage != .ended {
                dockHint
                    .padding(.horizontal, gutter)
                    .padding(.vertical, Space.m)
            }
            if dynamicTypeSize.isAccessibilitySize {
                detailsButton.padding(.horizontal, gutter).padding(.bottom, Space.m)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.signalStrip")
    }

    /// Everything unremarkable in one line, which opens the measurements behind it.
    @ViewBuilder
    private var passingRow: some View {
        if let text = CaptureSignals.passingDE(guidance: liveStore.guidance, audio: filming.audio) {
            Button { sheet = .details } label: {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    Image(systemName: "checkmark")
                        .imageScale(.small)
                        .frame(width: CaptureSignalRow.symbolWidth)
                        .accessibilityHidden(true)
                    Text(text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .padding(.horizontal, gutter)
                .padding(.vertical, Space.m)
                .frame(minHeight: Space.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet die Messwerte")
            .overlay(alignment: .bottom) { Rule() }
        }
    }

    /// Nothing to do now, so it is only counted.
    @ViewBuilder
    private var laterRow: some View {
        let count = takeNotes.count
        if count > 0 {
            Text(count == 1 ? "1 Hinweis für später notiert" : "\(count) Hinweise für später notiert")
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
                .padding(.horizontal, gutter)
                .padding(.vertical, Space.m)
        }
    }

    private func progressBlock(_ notice: CaptureNotice) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            ProgressView()
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(notice.titleDE).font(Typeface.heading).foregroundStyle(Ink.primary)
                if let detail = notice.detailDE {
                    Text(detail).font(Typeface.callout).foregroundStyle(Ink.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, Space.l)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var endedBlock: some View {
        if let ending {
            VStack(alignment: .leading, spacing: Space.s) {
                StatusMark(ending.notice.titleDE, kind: ending.kind.mark, prominent: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("live.takeOutcome")
                Group {
                    if let detail = ending.notice.detailDE { Text(detail) }
                    if let endedSeconds {
                        Text("Länge \(CaptureProgress.clockText(seconds: endedSeconds)), geplant waren \(appStore.session.plannedDurationMinutes) min.")
                            .accessibilityLabel("Länge \(CaptureProgress.spokenDE(seconds: endedSeconds))")
                    }
                }
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, gutter)
            .padding(.vertical, Space.l)
            Rule()
        }
        let notes = CaptureSignals.afterTake(takeNotes)
        if !notes.isEmpty {
            Text("Nach der Aufnahme prüfen")
                .font(Typeface.heading)
                .foregroundStyle(Ink.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, gutter)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xs)
            ForEach(notes) { CaptureSignalRow(signal: $0) }
        }
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Eine Sitzung hat genau eine Aufnahme.")
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
            Button("Neue Sitzung anlegen", action: startNewSession)
                .buttonStyle(ActionButtonStyle(kind: .quiet))
                .accessibilityIdentifier("live.newSession")
        }
        .padding(.horizontal, gutter)
        .padding(.vertical, Space.m)
    }
}

/// Symbol, title, one line of help and at most one action.
struct CaptureSignalRow: View {
    static let symbolWidth: CGFloat = 20

    let signal: CaptureSignal
    var inset: CGFloat = Space.gutterCompact
    var perform: (CaptureStartGate.Action) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let arrangement = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.m))
        arrangement {
            text
            if let action = signal.action {
                Button { perform(action) } label: {
                    Text(action.titleDE).fixedSize().frame(minWidth: Space.target, alignment: .trailing)
                }
                .buttonStyle(ActionButtonStyle(kind: .quiet))
                .accessibilityLabel(action.spokenTitleDE)
                .accessibilityIdentifier(action.accessibilityID)
            }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rule() }
    }

    private var text: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: symbol)
                .font(Typeface.callout)
                .imageScale(.small)
                .foregroundStyle(color)
                .frame(minWidth: Self.symbolWidth)
                .accessibilityLabel(symbolLabel)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(signal.titleDE)
                    .font(signal.weight == .note ? Typeface.callout : Typeface.label)
                    .foregroundStyle(signal.weight == .note ? Ink.secondary : Ink.primary)
                if let detail = signal.detailDE {
                    Text(detail)
                        .font(Typeface.callout)
                        .foregroundStyle(signal.weight == .note ? Ink.tertiary : Ink.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch signal.weight {
        case .fault: "xmark.octagon.fill"
        case .urgent: "exclamationmark.triangle.fill"
        case .hint: "exclamationmark.triangle"
        case .note: "info.circle"
        }
    }

    private var color: Color {
        switch signal.weight {
        case .fault: Ink.fault
        case .urgent: Ink.attention
        case .hint, .note: Ink.secondary
        }
    }

    private var symbolLabel: String {
        switch signal.weight {
        case .fault: "Fehler"
        case .urgent: "Offen"
        case .hint: "Hinweis"
        case .note: "Information"
        }
    }
}

private extension CaptureStartGate.Action {
    var titleDE: String {
        switch self {
        case .editSession: "Zur Sitzung"
        case .runSpokenCheck: "Starten"
        case .openSettings: "Einstellungen"
        case .retryCapture: "Fortsetzen"
        case .reviewTake: "Prüfen"
        case .openReflection: "Auswerten"
        }
    }

    var spokenTitleDE: String {
        switch self {
        case .editSession: "Zur Sitzung"
        case .runSpokenCheck: "Sprechprobe starten"
        case .openSettings: "Einstellungen öffnen"
        case .retryCapture: "Kamera fortsetzen"
        case .reviewTake: "Unterbrochene Aufnahme in der Reflexion prüfen"
        case .openReflection: "Aufnahme in der Reflexion auswerten"
        }
    }

    var accessibilityID: String {
        switch self {
        case .editSession: "live.editSession"
        case .runSpokenCheck: "live.audioCheck.open"
        case .openSettings: "live.openSettings"
        case .retryCapture: "live.retry"
        case .reviewTake, .openReflection: "live.reviewTake"
        }
    }
}
