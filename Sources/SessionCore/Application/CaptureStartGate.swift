import Foundation
import GuidanceEngine

/// Whether a take may start, and every reason why not. The record button, its status text and the
/// details sheet all read this one result, so they cannot contradict each other.
/// `RecordingAdmission` stays the authority when the take is actually prepared.
public struct CaptureStartGate: Equatable, Sendable {
    public struct Input: Sendable {
        public var readiness: SessionReadiness
        public var runtimeStatus: CaptureRuntimeStatus
        public var cameraDenied = false
        public var microphoneDenied = false
        /// The capture session failed or was interrupted and can be started again.
        public var canRetryCapture = false
        public var spokenCheckIsRunning = false
        public var hasOwnRecording = false
        public var hasUnresolvedTake = false
        public var isSimulator = false
        public var overrideIsAccepted = false
        public var overrideReason = ""
        public var operatorPseudonym = ""
        public var plannedMinutes = 0
        /// Why the chosen experimental mode cannot be used, or nil.
        public var experimentalProblemDE: String?

        public init(readiness: SessionReadiness, runtimeStatus: CaptureRuntimeStatus) {
            self.readiness = readiness
            self.runtimeStatus = runtimeStatus
        }
    }

    public enum Action: Equatable, Sendable {
        case editSession, runSpokenCheck, openSettings, retryCapture, reviewTake, openReflection
    }

    public struct Reason: Equatable, Identifiable, Sendable {
        public let id: String
        public let titleDE: String
        public let detailDE: String?
        public let action: Action?
        /// Technical reasons may be overridden with a written justification; consent, a missing
        /// image and an occupied recording slot may not.
        public let canOverride: Bool
    }

    public let reasons: [Reason]
    public let canStart: Bool

    /// True when only a written justification stands between the operator and the take.
    public var offersOverride: Bool { !reasons.isEmpty && reasons.allSatisfy(\.canOverride) }

    public init(_ input: Input) {
        let reasons = Self.blocking(input) + Self.overridable(input)
        self.reasons = reasons
        let overridden = reasons.allSatisfy(\.canOverride) && input.overrideIsAccepted
            && !input.overrideReason.isBlank && !input.operatorPseudonym.isBlank
        canStart = reasons.isEmpty || overridden
    }

    private static func blocking(_ input: Input) -> [Reason] {
        var reasons: [Reason] = []
        func add(_ id: String, _ title: String, _ detail: String?, _ action: Action?) {
            reasons.append(Reason(id: id, titleDE: title, detailDE: detail, action: action, canOverride: false))
        }
        if input.isSimulator {
            add("simulator", "Im Simulator ist keine Aufnahme möglich", "Kamera und Mikrofon fehlen.", nil)
        }
        if input.hasUnresolvedTake {
            add("unresolvedTake", "Unterbrochene Aufnahme noch nicht geprüft", "Übernehmen oder verwerfen Sie sie zuerst.", .reviewTake)
        } else if input.hasOwnRecording {
            add("ownRecording", "Diese Sitzung hat bereits eine Aufnahme", "Legen Sie für die nächste Stunde eine neue Sitzung an.", .openReflection)
        }
        if input.readiness.blockers.contains(.consentMissing) {
            add("consentMissing", "Freigabe fehlt", "Nötig sind Erhebung und Lokale Reflexion.", .editSession)
        }
        if let problem = input.experimentalProblemDE {
            add("experimentalProtocol", problem, "Im experimentellen Modus startet so keine Aufnahme.", .editSession)
        }
        if input.lacksStorage, let bytes = input.runtimeStatus.availableCapacityBytes {
            let free = PlannedDuration.storageDE(
                remainingMinutes: CaptureCapacity.remainingMinutes(availableBytes: bytes), plannedMinutes: input.plannedMinutes
            )
            add("storageForPlan", "Zu wenig freier Speicher", free.textDE, .editSession)
        }
        if input.cameraDenied || input.microphoneDenied {
            let device = !input.microphoneDenied ? "die Kamera" : (input.cameraDenied ? "Kamera und Mikrofon" : "das Mikrofon")
            add("permission", "Kein Zugriff auf \(device)", "Erlauben Sie ihn in den Einstellungen.", .openSettings)
        } else if input.canRetryCapture {
            add("captureStopped", "Kamera ist angehalten", nil, .retryCapture)
        } else if !input.isSimulator, input.readiness.blockers.contains(.visualSampleMissing) {
            add("visualSampleMissing", "Kamerabild wird vorbereitet", nil, nil)
        }
        if input.spokenCheckIsRunning {
            add("spokenCheckRunning", "Sprechprobe läuft", nil, nil)
        }
        return reasons
    }

    private static func overridable(_ input: Input) -> [Reason] {
        var reasons: [Reason] = []
        func add(_ id: String, _ title: String, _ detail: String?, _ action: Action?) {
            reasons.append(Reason(id: id, titleDE: title, detailDE: detail, action: action, canOverride: true))
        }
        let blockers = input.readiness.blockers
        if blockers.contains(.titleMissing) || blockers.contains(.contextIncomplete) {
            add("contextIncomplete", "Angaben zum Unterricht fehlen", "Titel, Fach oder Stundenziel ergänzen.", .editSession)
        }
        if !input.runtimeStatus.spokenAudioCheckCompleted, !input.spokenCheckIsRunning {
            add("spokenCheckMissing", "Sprechprobe fehlt", "Vier Sekunden sprechen und anhören.", .runSpokenCheck)
        }
        if blockers.contains(.visualCritical) {
            add("visualCritical", "Lage oder Belichtung kritisch", "Richten Sie die Kamera neu aus.", nil)
        }
        if blockers.contains(.audioNotReady) {
            add("audioNotReady", input.readiness.audio.message, input.readiness.audio.actionHint, nil)
        }
        // Space that is too small for the plan refuses the start and is no matter of a justification.
        let warnings = CaptureResourceWarning.current(for: input.runtimeStatus).filter { $0.id != "storage" || !input.lacksStorage }
        return reasons + warnings.map {
            Reason(id: $0.id, titleDE: $0.titleDE, detailDE: $0.actionDE, action: nil, canOverride: true)
        }
    }
}

private extension CaptureStartGate.Input {
    /// The same rule as the check that prepares a take.
    var lacksStorage: Bool {
        runtimeStatus.availableCapacityBytes.map { $0 < CaptureCapacity.requiredBytes(plannedMinutes: plannedMinutes) } ?? false
    }
}

/// Battery, heat and storage, before and during a take.
public struct CaptureResourceWarning: Equatable, Identifiable, Sendable {
    public let id: String
    public let titleDE: String
    public let actionDE: String

    public static func current(for status: CaptureRuntimeStatus) -> [CaptureResourceWarning] {
        var warnings: [CaptureResourceWarning] = []
        if status.batteryIsLow, let percent = status.batteryPercent {
            warnings.append(.init(id: "battery", titleDE: "Akku bei \(percent) %", actionDE: "Schließen Sie das Netzteil an."))
        }
        if ["ernst", "kritisch"].contains(status.thermalState) {
            warnings.append(.init(id: "thermal", titleDE: "Gerät ist sehr warm", actionDE: "Schützen Sie es vor Sonne und Wärme."))
        }
        if let bytes = status.availableCapacityBytes, bytes < CaptureCapacity.lowCapacityBytes {
            let minutes = CaptureCapacity.remainingMinutes(availableBytes: bytes)
            warnings.append(.init(
                id: "storage",
                titleDE: minutes == 0 ? "Speicher ist fast voll" : "Speicher reicht noch für etwa \(PlannedDuration.textDE(minutes))",
                actionDE: "Geben Sie Speicher frei, sonst endet die Aufnahme vorzeitig."
            ))
        }
        return warnings
    }
}

public extension CaptureCapacity {
    /// Below this the operator is warned; about 17 minutes of video above the safety reserve.
    static let lowCapacityBytes: Int64 = 2_000_000_000

    /// Minutes of video that fit above the reserve at which a running take is ended.
    static func remainingMinutes(availableBytes: Int64) -> Int {
        Int(max(0, availableBytes - minimumFreeCapacityBytes) / estimatedBytesPerSecond / 60)
    }
}

/// While a take starts or runs, only its own stop control may end it.
public enum CaptureNavigationRule {
    public static func isLocked(isPreparing: Bool, isStarting: Bool, isRecording: Bool) -> Bool {
        isPreparing || isStarting || isRecording
    }
}

/// Elapsed time against the planned duration, for the rail above the record button.
public struct CaptureProgress: Equatable, Sendable {
    public let elapsedSeconds: Int
    public let plannedSeconds: Int

    public init(elapsed: TimeInterval, plannedMinutes: Int) {
        elapsedSeconds = elapsed.isFinite ? max(0, Int(elapsed)) : 0
        plannedSeconds = max(1, plannedMinutes) * 60
    }

    /// Full once the planned time is reached; the take itself continues.
    public var fraction: Double { min(1, Double(elapsedSeconds) / Double(plannedSeconds)) }

    /// "17:42", from one hour "1:02:33".
    public var clockText: String { Self.clockText(seconds: elapsedSeconds) }

    public static func clockText(seconds: Int) -> String {
        let value = max(0, seconds)
        return value < 3_600
            ? String(format: "%02d:%02d", value / 60, value % 60)
            : String(format: "%d:%02d:%02d", value / 3_600, value / 60 % 60, value % 60)
    }

    /// "17 Minuten 42 Sekunden", for VoiceOver.
    public static func spokenDE(seconds: Int) -> String {
        let value = max(0, seconds)
        let parts = [(value / 3_600, "Stunde", "Stunden"), (value / 60 % 60, "Minute", "Minuten"), (value % 60, "Sekunde", "Sekunden")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        return parts.isEmpty ? "0 Sekunden" : parts.joined(separator: " ")
    }
}
