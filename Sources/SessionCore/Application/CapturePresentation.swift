import Foundation
import GuidanceEngine

/// Where a take stands. Everything on the capture screen that changes during a lesson follows this.
public enum CaptureStage: Equatable, Sendable {
    case idle, starting, running, securing
    /// The session has its one take; how it ended is described by `CaptureEnding`.
    case ended

    /// Securing comes first, because a requested stop leaves the running flag set until the camera confirms it.
    public init(isPreparing: Bool, isStarting: Bool, isRecording: Bool, isFinalizing: Bool, hasEnding: Bool) {
        if isFinalizing {
            self = .securing
        } else if isRecording {
            self = .running
        } else if isPreparing || isStarting {
            self = .starting
        } else {
            self = hasEnding ? .ended : .idle
        }
    }
}

/// A status message as a headline and what follows it.
public struct CaptureNotice: Equatable, Sendable {
    public let titleDE: String
    public let detailDE: String?

    public init(titleDE: String, detailDE: String? = nil) {
        self.titleDE = titleDE
        self.detailDE = detailDE
    }

    /// The first sentence becomes the headline, without its full stop.
    public init(message: String) {
        let text = message.trimmed
        guard let end = text.range(of: ". ") else {
            self.init(titleDE: Self.headline(text))
            return
        }
        self.init(titleDE: String(text[..<end.lowerBound]), detailDE: String(text[end.upperBound...]).trimmed)
    }

    static func headline(_ text: String) -> String { text.hasSuffix(".") ? String(text.dropLast()) : text }
}

/// How the take of a session ended. The session's own record decides; the capture layer's report
/// only adds its wording, so nothing claims more than was stored.
public struct CaptureEnding: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case saved
        /// Media exists and waits for the operator's decision in the Reflexion.
        case needsDecision
        case unconfirmed
        /// Nothing usable was recorded, and storing that has not worked yet.
        case failed
    }

    public let kind: Kind
    public let notice: CaptureNotice
    public let seconds: Int?

    public init?(session: CaptureSession, hasUnresolvedTake: Bool, savedTextDE: String?, keptTextDE: String?, failedTextDE: String? = nil) {
        let asset = session.mediaAssets.last { $0.role == .ownRecorded }
        let take = asset.flatMap { asset in session.takeManifests.last { $0.mediaAssetID == asset.id } }
        let text: String
        if hasUnresolvedTake {
            kind = .needsDecision
            text = keptTextDE.flatMap { $0 == TakeOutcomeText.unconfirmed ? nil : $0 } ?? TakeOutcomeText.kept(.operatorStop)
        } else if let take, RecordingStateMachine.isFinalizable(take) {
            kind = failedTextDE == nil ? .unconfirmed : .failed
            text = failedTextDE ?? TakeOutcomeText.unconfirmed
        } else if asset != nil || session.recordingRelativePath != nil {
            kind = .saved
            text = savedTextDE ?? TakeOutcomeText.saved(.operatorStop)
        } else {
            return nil
        }
        notice = CaptureNotice(message: text)
        seconds = asset?.durationMilliseconds.map { Int($0 / 1_000) }
    }
}

/// One row beside the preview: what is wrong and the next step.
public struct CaptureSignal: Equatable, Identifiable, Sendable {
    public enum Weight: Equatable, Sendable {
        case fault
        /// Blocks the start, or endangers the running take.
        case urgent
        case hint
        case note
    }

    public let id: String
    public let weight: Weight
    public let titleDE: String
    public let detailDE: String?
    public let action: CaptureStartGate.Action?

    public init(
        id: String, weight: Weight, titleDE: String, detailDE: String? = nil, action: CaptureStartGate.Action? = nil
    ) {
        self.id = id
        self.weight = weight
        self.titleDE = titleDE
        self.detailDE = detailDE
        self.action = action
    }
}

/// Orders what the operator has to know: first what blocks or endangers the take, then hints.
public enum CaptureSignals {
    /// Categories whose critical state blocks a start, see `ReadinessAggregator`.
    private static let blockingCategories: Set<GuidanceCategory> = [.orientation, .backlight]

    public static func beforeTake(
        gate: CaptureStartGate, guidance: FilmingGuidanceSnapshot, statusDE: String?, failureDE: String?
    ) -> [CaptureSignal] {
        let tips = guidance.visibleTips.map(\.tip).filter { $0.category != .audio && $0.severity >= .warning }
        let isBlocked = gate.reasons.contains { $0.id == "visualCritical" }
        let blockingTips = isBlocked ? tips.filter { $0.severity == .critical && blockingCategories.contains($0.category) } : []
        var signals = failureDE.map { [row("failure", .fault, CaptureNotice(message: $0))] } ?? []
        for reason in gate.shownReasons {
            switch reason.id {
            case "visualCritical" where !blockingTips.isEmpty:
                signals += blockingTips.map { row(for: $0, weight: .urgent) }
            case "audioNotReady":
                signals.append(CaptureSignal(
                    id: reason.id, weight: .urgent, titleDE: guidance.audio.status.titleDE, detailDE: reason.detailDE
                ))
            default:
                signals.append(CaptureSignal(
                    id: reason.id, weight: .urgent, titleDE: reason.titleDE,
                    detailDE: detail(of: reason, statusDE: statusDE), action: reason.action
                ))
            }
        }
        signals += tips.filter { tip in !blockingTips.contains { $0.id == tip.id } }.map { row(for: $0, weight: .hint) }
        if let statusDE, statusDE != failureDE, !isExplained(statusDE, by: gate) {
            signals.append(row("status", .note, CaptureNotice(message: statusDE)))
        }
        return signals
    }

    /// Only what can still be helped during the take. Everything else is collected for afterwards.
    public static func duringTake(status: CaptureRuntimeStatus, guidance: FilmingGuidanceSnapshot) -> [CaptureSignal] {
        let resources = CaptureResourceWarning.current(for: status).map {
            CaptureSignal(id: $0.id, weight: .urgent, titleDE: $0.titleDE, detailDE: $0.actionDuringTakeDE)
        }
        let tips = guidance.rankedTips
            .filter { $0.presentation == .active && $0.tip.severity >= .warning }
            .map { item in
                item.tip.category == .audio
                    ? CaptureSignal(
                        id: item.tip.id, weight: .urgent, titleDE: guidance.audio.status.titleDE, detailDE: item.tip.actionHint
                    )
                    : row(for: item.tip, weight: .urgent)
            }
        return resources + tips
    }

    /// Hints collected during the take, without the prefix that the heading above them already states.
    public static func afterTake(_ notes: [PrioritizedTip]) -> [CaptureSignal] {
        notes.map { item in
            let prefix = "Nach der Aufnahme prüfen: "
            let hint = item.tip.actionHint
            return CaptureSignal(
                id: item.id, weight: .note, titleDE: CaptureNotice.headline(item.tip.message),
                detailDE: hint.hasPrefix(prefix) ? String(hint.dropFirst(prefix.count)) : hint
            )
        }
    }

    /// "Bild, Lage und Ton sind unauffällig", or nil when nothing was measured or nothing passes.
    public static func passingDE(guidance: GuidanceResult, audio: AudioGuidance) -> String? {
        let dimensions = guidance.observability.dimensions
        func passes(_ id: String) -> Bool { dimensions.contains { $0.id == id && $0.status == .pass } }
        let ownRows: Set<GuidanceCategory> = [.orientation, .motion, .backlight, .audio]
        let frameIsCurrent = !dimensions.isEmpty && !dimensions.contains { $0.id == "currentFrame" }
        var names: [String] = []
        if frameIsCurrent, !guidance.tips.contains(where: { $0.severity >= .warning && !ownRows.contains($0.category) }) {
            names.append("Bild")
        }
        if passes("level") { names.append("Lage") }
        if passes("exposure") { names.append("Belichtung") }
        if audio.status == .good { names.append("Ton") }
        guard let last = names.popLast() else { return nil }
        return names.isEmpty ? "\(last) ist unauffällig" : "\(names.joined(separator: ", ")) und \(last) sind unauffällig"
    }

    private static func row(_ id: String, _ weight: CaptureSignal.Weight, _ notice: CaptureNotice) -> CaptureSignal {
        CaptureSignal(id: id, weight: weight, titleDE: notice.titleDE, detailDE: notice.detailDE)
    }

    private static func row(for tip: GuidanceTip, weight: CaptureSignal.Weight) -> CaptureSignal {
        CaptureSignal(id: tip.id, weight: weight, titleDE: CaptureNotice.headline(tip.message), detailDE: tip.actionHint)
    }

    private static func detail(of reason: CaptureStartGate.Reason, statusDE: String?) -> String? {
        switch reason.id {
        case "spokenCheckMissing" where statusDE == SpokenAudioCheckValidity.microphoneChangedDE:
            return "Das Mikrofon wurde gewechselt. Bitte wiederholen Sie sie."
        case "captureStopped":
            return statusDE.map { CaptureNotice(message: $0).detailDE ?? $0 }
        default:
            return reason.detailDE
        }
    }

    /// The status line of the capture layer often repeats a reason that already has its own row.
    private static func isExplained(_ statusDE: String, by gate: CaptureStartGate) -> Bool {
        gate.reasons.contains { reason in
            switch reason.id {
            case "permission", "captureStopped", "simulator": return true
            case "spokenCheckMissing": return statusDE == SpokenAudioCheckValidity.microphoneChangedDE
            default: return false
            }
        }
    }
}

public extension CaptureStartGate {
    /// Without a running camera there is no sound to measure either; one cause gets one row.
    var shownReasons: [Reason] {
        let cameraReasons: Set<String> = ["permission", "captureStopped", "visualSampleMissing"]
        guard reasons.contains(where: { cameraReasons.contains($0.id) }) else { return reasons }
        return reasons.filter { $0.id != "audioNotReady" }
    }

    /// The line under the record button.
    var hintDE: String {
        let reasons = shownReasons
        switch reasons.count {
        case 0: return "Freigaben werden beim Start erneut geprüft."
        case 1: return "Start gesperrt: \(reasons[0].id == "audioNotReady" ? "Ton prüfen" : reasons[0].titleDE)"
        default: return "Start gesperrt: \(openPointsDE)"
        }
    }

    /// Where the line under the button has no room, the number still tells that the list goes on.
    var openPointsDE: String { shownReasons.count == 1 ? "1 Punkt offen" : "\(shownReasons.count) Punkte offen" }
}

public extension CaptureResourceWarning {
    var actionDuringTakeDE: String {
        switch id {
        case "storage": "Ist er voll, endet die Aufnahme und wird gesichert."
        case "battery": "Schließen Sie das Netzteil an, sonst kann die Aufnahme vorzeitig enden."
        default: actionDE
        }
    }
}

public extension AudioStatus {
    /// Short enough to be read from the back of the room.
    var titleDE: String {
        switch self {
        case .silent: return "Kaum Ton messbar"
        case .low: return "Ton ist leise"
        case .good: return "Ton ist unauffällig"
        case .hot: return "Ton ist sehr laut"
        case .clipping: return "Ton ist übersteuert"
        case .dropout: return "Ton setzt aus"
        case .unavailable: return "Ton noch nicht gemessen"
        }
    }
}

public extension CaptureProgress {
    /// "geplant 45 min", later "3 min über Plan".
    var planDE: String {
        let extra = (elapsedSeconds - plannedSeconds) / 60
        return extra > 0 ? "\(extra) min über Plan" : "geplant \(plannedSeconds / 60) min"
    }
}

/// Why there is no camera image. A missing permission explains more than the error it causes.
public struct CapturePreviewText: Equatable, Sendable {
    public struct Input: Sendable {
        public var isSimulator = false
        public var cameraDenied = false
        public var microphoneDenied = false
        public var spokenCheckIsRunning = false
        public var isStopped = false
        public var lastErrorDE: String?

        public init() {}
    }

    public let titleDE: String
    public let detailDE: String?

    public init(_ input: Input) {
        if input.isSimulator {
            titleDE = "Keine Kameravorschau im Simulator"
            detailDE = "Eine Aufnahme braucht ein Gerät mit Kamera und Mikrofon."
        } else if input.cameraDenied || input.microphoneDenied {
            titleDE = !input.microphoneDenied ? "Kein Zugriff auf die Kamera"
                : (input.cameraDenied ? "Kein Zugriff auf Kamera und Mikrofon" : "Kein Zugriff auf das Mikrofon")
            detailDE = "Erlauben Sie ihn in den Einstellungen."
        } else if input.spokenCheckIsRunning {
            titleDE = "Kamera pausiert"
            detailDE = "Nach der Sprechprobe läuft sie weiter."
        } else if input.isStopped || input.lastErrorDE != nil {
            titleDE = "Kamera ist angehalten"
            detailDE = input.lastErrorDE
        } else {
            titleDE = "Kamerabild wird vorbereitet"
            detailDE = nil
        }
    }
}

/// What VoiceOver says without being asked. Hints during a take stay silent, because the
/// announcement would be heard in the recording.
public enum CaptureAnnouncement {
    public struct State: Equatable, Sendable {
        public var stage: CaptureStage
        public var statusDE: String?
        public var outcomeDE: String?
        public var warnings: [CaptureResourceWarning]

        public init(stage: CaptureStage, statusDE: String?, outcomeDE: String?, warnings: [CaptureResourceWarning]) {
            self.stage = stage
            self.statusDE = statusDE
            self.outcomeDE = outcomeDE
            self.warnings = warnings
        }
    }

    public static func textDE(from old: State, to new: State) -> String? {
        if let outcome = new.outcomeDE, outcome != old.outcomeDE { return outcome }
        if new.stage != old.stage {
            switch new.stage {
            case .running: return "Aufnahme läuft."
            case .securing: return new.statusDE ?? TakeOutcomeText.finalizing(.operatorStop)
            case .idle, .starting, .ended: break
            }
        }
        guard new.stage == .running else { return nil }
        let added = new.warnings.filter { warning in !old.warnings.contains { $0.id == warning.id } }
        return added.isEmpty ? nil : added.map { "\($0.titleDE). \($0.actionDuringTakeDE)" }.joined(separator: " ")
    }
}

/// Sizes of the capture screen below its top bar.
public struct CaptureScreenLayout: Equatable, Sendable {
    /// Preview on the left and controls on the right, as a phone on its side has no height to stack them.
    public let isSideBySide: Bool
    public let previewHeight: Double
    public let panelWidth: Double
    /// Leaves the hint under the record button to the scrolling part.
    public let dockIsCompact: Bool
    /// Only time, state and button, for a small phone on its side with enlarged display.
    public let dockIsMinimal: Bool
    /// Beside the preview of a small phone, time and state need smaller type to stay on one line.
    public var panelIsNarrow: Bool { isSideBySide && panelWidth < 300 }

    public init(width: Double, height: Double, isAccessibilitySize: Bool) {
        let isLow = height < 420
        isSideBySide = width > height && (width >= 640 || isLow)
        dockIsCompact = isAccessibilitySize || height < 560
        dockIsMinimal = !isAccessibilitySize && height < 215
        guard isSideBySide else {
            panelWidth = width
            previewHeight = max(0, min(height * 0.5, max(width * 9 / 16, isAccessibilitySize ? 0 : height / 3)))
            return
        }
        panelWidth = isAccessibilitySize ? width / 2 : min(400, max(320, width * 0.36), width / 2)
        previewHeight = max(0, isAccessibilitySize ? min(height * 0.8, (width - panelWidth) * 9 / 16) : height)
    }
}

public extension CaptureCapacity {
    /// The stored route in words. The stored text itself names port types and must not change.
    static func audioInputDE(_ storedRoute: String) -> String {
        guard storedRoute.hasPrefix("Eingangstypen:") else { return "Kein Mikrofon erkannt" }
        return storedRoute.hasSuffix("extern: ja") ? "Externes Mikrofon" : "Eingebautes Mikrofon"
    }
}
