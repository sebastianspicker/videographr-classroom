import SwiftUI
import ExperimentalResearch
import GuidanceEngine
import SessionCore

/// Everything behind the short rows of the main screen. It starts nothing and repeats no headline.
extension LiveGuidanceView {
    @ViewBuilder
    var detailsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stage == .idle { openPoints }
            observabilitySection
            audioSection
            hintsSection
            deviceSection
            consentSection
            experimentalHypotheses
        }
        .accessibilityIdentifier("live.guidanceList")
    }

    private func section(_ title: String, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typeface.heading)
                .foregroundStyle(Ink.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Space.s)
            Rule()
            content()
            if let note {
                Text(note)
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.s)
            }
        }
        .padding(.bottom, Space.xxl)
    }

    @ViewBuilder
    private var openPoints: some View {
        let reasons = signals.filter { $0.weight == .urgent }
        if !reasons.isEmpty {
            section("Vor dem Start offen") {
                ForEach(reasons) { signal in
                    CaptureSignalRow(signal: signal, inset: 0) { action in
                        // One sheet at a time: the next one replaces this one.
                        sheet = nil
                        perform(action)
                    }
                }
            }
        }
    }

    // MARK: Measurements

    private var observabilitySection: some View {
        section("Bild und Lage", note: "Die Werte beschreiben Aufnahmebedingungen, nicht Unterrichtsqualität.") {
            ForEach(liveStore.guidance.observability.dimensions) { dimension in
                VStack(alignment: .leading, spacing: Space.xxs) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                            Text(dimension.labelDE).font(Typeface.callout).foregroundStyle(Ink.primary)
                            Spacer(minLength: Space.m)
                            StatusMark(dimension.statusTextDE, kind: dimension.status.markKind).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text(dimension.labelDE)
                                .font(Typeface.callout)
                                .foregroundStyle(Ink.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            StatusMark(dimension.statusTextDE, kind: dimension.status.markKind)
                        }
                    }
                    if let reading = dimension.readingDE {
                        Text(reading).font(Typeface.valueSmall).foregroundStyle(Ink.instrument)
                    }
                    Text(dimension.detailDE.isEmpty ? "Messwerte erscheinen mit dem ersten Kamerabild." : dimension.detailDE)
                        .font(Typeface.caption)
                        .foregroundStyle(Ink.tertiary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rule() }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("live.observability.\(dimension.id)")
            }
        }
    }

    private var audioSection: some View {
        section(
            "Ton",
            note: "Gemessen werden Pegel und Übersteuerung, nicht die Verständlichkeit. Dafür ist die Sprechprobe da."
        ) {
            if audioIsMeasured {
                let sample = liveStore.audioSample
                valueRow("Beurteilung", audioStatusText)
                valueRow("Spitzenpegel", percentText(sample.peakLevel))
                valueRow("Mittlerer Pegel", percentText(sample.averageLevel))
                if let value = sample.clippingFraction { valueRow("Übersteuerte Abtastwerte", percentText(value)) }
                if let value = sample.baselineLevelEstimate { valueRow("Leisester Abschnitt", percentText(value)) }
                if let value = sample.channelCount { valueRow("Kanäle", "\(value)") }
                if let value = sample.sampleRate { valueRow("Abtastrate", "\(Int(value).formatted(.number.locale(Self.german))) Hz") }
                valueRow("Aussetzer", sample.dropoutDetected ? "erkannt" : "nicht erkannt")
            } else {
                valueRow("Pegel", "noch nicht gemessen")
            }
            valueRow("Mikrofon", CaptureCapacity.audioInputDE(liveStore.runtimeStatus.audioRoute))
            valueRow("Sprechprobe", liveStore.runtimeStatus.spokenAudioCheckCompleted ? "abgeschlossen" : "offen")
        }
    }

    @ViewBuilder
    private var hintsSection: some View {
        let tips = filming.visibleTips.filter { $0.presentation == .active && $0.tip.severity > .ok }
        if !tips.isEmpty {
            section(stage == .running ? "Hinweise während der Aufnahme" : "Hinweise") {
                ForEach(tips) { PrioritizedTipRow(item: $0) }
            }
        }
        let notes = CaptureSignals.afterTake(takeNotes)
        if !notes.isEmpty {
            section("Nach der Aufnahme prüfen") {
                ForEach(notes) { CaptureSignalRow(signal: $0, inset: 0) }
            }
        }
    }

    private var deviceSection: some View {
        section(
            "Gerät",
            note: "Die geplante Dauer beendet die Aufnahme nicht. Sie endet von selbst, wenn der Speicher fast voll ist, eine Freigabe endet, die Kamera unterbrochen wird oder die App in den Hintergrund geht."
        ) {
            let status = liveStore.runtimeStatus
            valueRow("Video", videoFormatText)
            valueRow("Akku", status.batteryPercent.map { "\($0) %\(status.isCharging ? ", lädt" : "")" } ?? "nicht verfügbar")
            valueRow("Temperatur", status.thermalState)
            valueRow("Freier Speicher", status.availableCapacityBytes.map(capacityText) ?? "nicht verfügbar")
        }
    }

    private var consentSection: some View {
        section("Freigaben") {
            let scopes = appStore.session.authorizedScopes()
            if scopes.isEmpty {
                StatusMark("Keine aktive Freigabe", kind: .attention).padding(.vertical, Space.m)
            }
            ForEach(scopes, id: \.self) { scope in
                StatusMark(scope.titleDE, kind: .secured)
                    .padding(.vertical, Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { Rule() }
            }
            if !scopes.isEmpty, let expiry = appStore.session.currentConsentGrant?.expiresAt {
                valueRow("Gültig bis", expiry.expiryTextDE)
            }
        }
    }

    /// A measured value: label, then a monospaced reading, stacked when there is no room.
    private func valueRow(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text(title).font(Typeface.callout).foregroundStyle(Ink.primary).fixedSize()
                Spacer(minLength: Space.m)
                Text(value).font(Typeface.valueSmall).foregroundStyle(Ink.instrument).fixedSize()
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(Typeface.callout).foregroundStyle(Ink.primary)
                Text(value).font(Typeface.valueSmall).foregroundStyle(Ink.instrument)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Space.m)
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .combine)
    }

    static var german: Locale { Locale(identifier: "de_DE") }

    /// The stored text also explains that codecs are only known after the take.
    private var videoFormatText: String {
        let stored = liveStore.runtimeStatus.videoConfiguration
        guard stored != CaptureRuntimeStatus().videoConfiguration, !stored.isEmpty else { return "noch nicht bekannt" }
        return stored.components(separatedBy: " · ")[0]
    }

    private func capacityText(_ bytes: Int64) -> String {
        bytes.formatted(ByteCountFormatStyle(style: .file, locale: Self.german))
    }

    // MARK: Hypotheses

    @ViewBuilder
    private var experimentalHypotheses: some View {
        if showsExperimentalOutput {
            // The steadied window, which is also what gets stored, not the last single frame.
            let groups = liveStore.windowedCoding.strongestByFamily()
            HypothesisBlock {
                Text("Regelbasierte Hypothesen aus dem Bild. Sie bewerten keinen Unterricht und beeinflussen weder den Start noch die Fragen in der Reflexion.")
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if groups.isEmpty {
                    Text("Noch keine Regel ist ausreichend aktiv.")
                        .font(Typeface.callout)
                        .foregroundStyle(Ink.secondary)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(group.titleDE)
                            .font(Typeface.label)
                            .foregroundStyle(Ink.primary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.assignments) { assignment in
                            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                                Text(assignment.labelDE)
                                    .font(Typeface.callout)
                                    .foregroundStyle(Ink.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: Space.s)
                                Text(percentText(assignment.level))
                                    .font(Typeface.valueSmall)
                                    .foregroundStyle(Ink.hypothesis)
                                    .fixedSize()
                                    .accessibilityLabel("Regelaktivierung \(percentText(assignment.level))")
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Text("Prozentwerte zeigen, wie stark eine Regel anspricht.")
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.secondary)
            }
            .accessibilityIdentifier("live.experimentalHypotheses")
        }
    }
}

private extension CaptureObservabilityDimension.Status {
    var markKind: StatusMark.Kind {
        switch self {
        case .pass: .secured
        case .warn, .fail: .attention
        case .unavailable: .open
        }
    }
}
