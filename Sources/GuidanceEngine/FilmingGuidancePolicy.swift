import Foundation

/// How a tip should be presented on the live filming surface.
public enum TipPresentation: String, Equatable, Sendable {
    /// Act on now (pre-roll or critical mid-take).
    case active
    /// Still shown mid-take but framed as non-interruptive / post-take.
    case postTakeNote
    /// Hidden from primary list (e.g. pure OK noise while recording).
    case suppressed
}

/// A guidance tip with live-phase presentation and sort rank for the Live list.
public struct PrioritizedTip: Equatable, Identifiable, Sendable {
    public var id: String
    public var tip: GuidanceTip
    public var presentation: TipPresentation
    /// Lower = more important.
    public var rank: Int
    /// Optional mid-take banner prepended in UI.
    public var phaseNoteDE: String?

    public init(
        tip: GuidanceTip,
        presentation: TipPresentation,
        rank: Int,
        phaseNoteDE: String? = nil
    ) {
        self.id = tip.id + ":" + presentation.rawValue
        self.tip = tip
        self.presentation = presentation
        self.rank = rank
        self.phaseNoteDE = phaseNoteDE
    }
}

/// Snapshot for Live UI while guiding the user before and during filming.
public struct FilmingGuidanceSnapshot: Equatable, Sendable {
    public var rankedTips: [PrioritizedTip]
    public var audio: AudioGuidance

    public init(rankedTips: [PrioritizedTip], audio: AudioGuidance) {
        self.rankedTips = rankedTips
        self.audio = audio
    }

    public var visibleTips: [PrioritizedTip] {
        rankedTips.filter { $0.presentation != .suppressed }
    }
}

/// Pure mid-take / pre-roll prioritization for continuous Unterrichtsvideographie.
/// - Pre-roll: all tips active, ranked by severity (critical first).
/// - Recording: critical visual + bad audio stay active; composition/board reframe
///   become postTakeNote (do not interrupt continuous take); pure OK tips suppressed.
public struct FilmingGuidancePolicy: Sendable {
    public var audioEvaluator: AudioReadinessEvaluator

    public init(audioEvaluator: AudioReadinessEvaluator = .default) {
        self.audioEvaluator = audioEvaluator
    }

    /// Rank and classify visual + audio tips for the current filming phase.
    public func evaluate(
        visual: GuidanceResult,
        audioSample: AudioLevelSample,
        isRecording: Bool
    ) -> FilmingGuidanceSnapshot {
        let audio = audioEvaluator.evaluate(audioSample)
        return FilmingGuidanceSnapshot(
            rankedTips: rankedTips(visual: visual, audio: audio, sample: audioSample, isRecording: isRecording),
            audio: audio
        )
    }

    private func rankedTips(
        visual: GuidanceResult,
        audio: AudioGuidance,
        sample: AudioLevelSample,
        isRecording: Bool
    ) -> [PrioritizedTip] {
        let audioTips = audioTip(audio, sample: sample, isRecording: isRecording).map { [$0] } ?? []
        let visualTips = visual.tips.map { classify(tip: $0, isRecording: isRecording) }
        return (audioTips + visualTips).sorted(by: priorityOrder)
    }

    private func audioTip(_ audio: AudioGuidance, sample: AudioLevelSample, isRecording: Bool) -> PrioritizedTip? {
        guard !audio.isReady || audio.status == .hot || audio.status == .clipping else { return nil }
        // Quiet seat work is part of a lesson; only the absence of any signal points to the microphone.
        let isQuietLesson = isRecording && audio.status == .silent
            && max(sample.peakLevel, sample.averageLevel) > AudioReadinessEvaluator.noSignalMax
        let severity: GuidanceSeverity
        if isQuietLesson {
            severity = .info
        } else if isRecording, audio.status == .clipping, !audio.isReady, !sample.externalMicIndicated {
            severity = .warning // Nothing can be done about it before the take has ended.
        } else {
            severity = audioSeverity(for: audio)
        }
        let tip = GuidanceTip((
            id: "audio-\(audio.status.rawValue)", category: .audio, severity: severity,
            message: isQuietLesson ? "Gerade ist es sehr leise." : audio.message,
            actionHint: isQuietLesson
                ? "In einer Stillarbeit ist das normal. Sonst das Mikrofon prüfen."
                : isRecording ? midTakeAudioAction(audio, external: sample.externalMicIndicated) : audio.actionHint
        ))
        return PrioritizedTip(
            tip: tip, presentation: .active, rank: severityRank(severity),
            phaseNoteDE: isRecording ? "Während der Aufnahme: Ton" : nil
        )
    }

    private func audioSeverity(for audio: AudioGuidance) -> GuidanceSeverity {
        switch audio.status {
        case .clipping: return audio.isReady ? .info : .critical
        case .silent, .dropout: return .critical
        case .low: return .warning
        case .hot: return audio.isReady ? .info : .warning
        case .good, .unavailable: return .info
        }
    }

    private func priorityOrder(_ left: PrioritizedTip, _ right: PrioritizedTip) -> Bool {
        if left.rank != right.rank { return left.rank < right.rank }
        if left.tip.severity != right.tip.severity { return left.tip.severity > right.tip.severity }
        return left.tip.id < right.tip.id
    }

    // MARK: - Classification

    private func classify(tip: GuidanceTip, isRecording: Bool) -> PrioritizedTip {
        if !isRecording {
            return PrioritizedTip(
                tip: tip,
                presentation: .active,
                rank: severityRank(tip.severity)
            )
        }
        return recordingClassification(for: tip)
    }

    private func recordingClassification(for tip: GuidanceTip) -> PrioritizedTip {
        // Mid-take: continuous classroom capture prefers not reframing for mild issues.
        // What the image analysis cannot tell right now is nothing to act on or to check later.
        if tip.severity == .ok || Self.analysisStateIDs.contains(tip.id) {
            return PrioritizedTip(tip: tip, presentation: .suppressed, rank: 90)
        }

        if isCriticalMidTake(tip) {
            let adjusted = GuidanceTip((
                id: tip.id,
                category: tip.category,
                severity: tip.severity,
                message: tip.message,
                actionHint: midTakeAction(for: tip)
            ))
            return PrioritizedTip(
                tip: adjusted,
                presentation: .active,
                rank: severityRank(tip.severity),
                phaseNoteDE: "Während der Aufnahme"
            )
        }

        // Non-critical reframe / composition → post-take note
        let post = GuidanceTip((
            id: tip.id,
            category: tip.category,
            severity: tip.severity,
            message: tip.message,
            actionHint: "Nach der Aufnahme prüfen: " + tip.actionHint
        ))
        return PrioritizedTip(
            tip: post,
            presentation: .postTakeNote,
            rank: 40 + severityRank(tip.severity),
            phaseNoteDE: "Für später (Aufnahme nicht unterbrechen)"
        )
    }

    private static let analysisStateIDs: Set<String> = ["observability-structure", "observability-signalStability", "cv-unstable"]

    /// Issues that still matter during a continuous take (image unusable / audio path).
    private func isCriticalMidTake(_ tip: GuidanceTip) -> Bool {
        if tip.severity == .critical { return true }
        if tip.category == .people { return tip.severity == .warning }
        let warningCriticalCategories: Set<GuidanceCategory> = [.backlight, .orientation, .motion]
        return warningCriticalCategories.contains(tip.category) && tip.severity >= .warning
    }

    private func midTakeAction(for tip: GuidanceTip) -> String {
        // A covered or unlit camera cannot wait until after the take.
        if tip.actionHint == CaptureObservabilityAssessment.uncoverActionDE { return tip.actionHint }
        let later = "Aufnahme fortsetzen und den Standort erst danach ändern."
        let actions: [GuidanceCategory: String] = [
            .orientation: "Kamera nur bei starker Abweichung vorsichtig ausrichten.",
            .backlight: later,
            .ceiling: "Neigung nur ändern, wenn Tafel oder Lernende aus dem Bild geraten.",
            .interaction: later,
            .motion: "Stativ ruhig halten.",
            .people: "Aufnahme fortsetzen und den Ausschnitt erst danach anpassen."
        ]
        return actions[tip.category]
            ?? "Aufnahme fortsetzen und den Hinweis danach prüfen."
    }

    private func midTakeAudioAction(_ audio: AudioGuidance, external: Bool) -> String {
        let later = "Aufnahme fortsetzen und den Abstand erst danach ändern."
        switch audio.status {
        case .clipping where audio.isReady:
            return "Aufnahme fortsetzen."
        case .clipping:
            return external ? "Aufnahmepegel am externen Mikrofon senken." : later
        case .silent, .dropout, .unavailable:
            return "Sofort das Mikrofon prüfen."
        case .low:
            return external ? "Aufnahmepegel am externen Mikrofon leicht erhöhen." : later
        case .hot:
            return external ? "Aufnahmepegel am externen Mikrofon leicht senken." : later
        case .good:
            return audio.actionHint
        }
    }

    private func severityRank(_ s: GuidanceSeverity) -> Int {
        switch s {
        case .critical: return 0
        case .warning: return 10
        case .info: return 20
        case .ok: return 50
        }
    }
}
