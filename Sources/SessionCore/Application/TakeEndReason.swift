import Foundation

/// Why the system took the camera or the microphone away.
public enum CaptureInterruptionCause: Equatable, Sendable {
    case background
    case microphoneInUse
    case cameraInUse
    case secondApp
    case systemPressure
    case unspecified

    /// Raw values of `AVCaptureSession.InterruptionReason`.
    public init(rawReason: Int?) {
        switch rawReason {
        case 1: self = .background
        case 2: self = .microphoneInUse
        case 3: self = .cameraInUse
        case 4: self = .secondApp
        case 5: self = .systemPressure
        default: self = .unspecified
        }
    }

    public var textDE: String {
        switch self {
        case .background: return "Die App war im Hintergrund."
        case .microphoneInUse: return "Ein Anruf oder eine andere App hat das Mikrofon belegt."
        case .cameraInUse: return "Eine andere App hat die Kamera belegt."
        case .secondApp: return "Eine zweite App war gleichzeitig geöffnet."
        case .systemPressure: return "Das Gerät war zu warm oder überlastet."
        case .unspecified: return "Das System hat die Kamera unterbrochen."
        }
    }
}

/// Why a take ended. Shown to the operator and written into the take's observations.
public enum TakeEndReason: Equatable, Sendable {
    case operatorStop
    case authorizationInactive
    case authorizationExpiring
    case storageLow
    case storageFull
    case leftCapture
    case background
    case backgroundTimeExpired
    case startUnconfirmed
    case interruption(CaptureInterruptionCause)
    case cameraServiceReset
    case deviceDisconnected
    case captureError(String)

    public var textDE: String {
        switch self {
        case .operatorStop: return "Die Aufnahme wurde beendet."
        case .authorizationInactive: return "Die Freigabe ist nicht mehr aktiv."
        case .authorizationExpiring: return "Die Freigabe läuft in weniger als 30 Sekunden ab."
        case .storageLow: return "Der freie Speicher hat die Sicherheitsreserve erreicht."
        case .storageFull: return "Der Speicher ist voll."
        case .leftCapture: return "Der Aufnahmebereich wurde verlassen."
        case .background: return CaptureInterruptionCause.background.textDE
        case .backgroundTimeExpired: return "Die Zeit im Hintergrund ist abgelaufen."
        case .startUnconfirmed: return "Die Kamera hat den Start nicht bestätigt."
        case let .interruption(cause): return cause.textDE
        case .cameraServiceReset: return "Der Kameradienst wurde neu gestartet."
        case .deviceDisconnected: return "Kamera oder Mikrofon wurden getrennt."
        case let .captureError(message): return "Die Kamera meldet einen Fehler: \(message)"
        }
    }

    /// The first cause explains the end of a take; what follows is usually its consequence.
    /// Only the file writer knows better than a requested stop, and a named interruption
    /// explains more than an unnamed one.
    public func merged(with later: TakeEndReason, reportedByWriter: Bool) -> TakeEndReason {
        switch (self, later) {
        case (.interruption(.unspecified), .interruption), (.interruption(.unspecified), .background): return later
        case (.operatorStop, _): return reportedByWriter ? later : self
        default: return self
        }
    }
}

/// How the end of a take is worded, so that a take cut short never reads like an ordinary one.
public enum TakeOutcomeText {
    public static func finalizing(_ reason: TakeEndReason?) -> String {
        guard let cause = unrequested(reason) else { return "Aufnahme wird gesichert…" }
        return "Aufnahme beendet und wird gesichert. \(cause)"
    }

    public static func saved(_ reason: TakeEndReason?) -> String {
        guard let cause = unrequested(reason) else { return "Aufnahme gespeichert." }
        return "Aufnahme gespeichert, aber vorzeitig beendet. \(cause)"
    }

    public static func kept(_ reason: TakeEndReason?) -> String {
        let text = "Aufnahme aufbewahrt. Prüfen oder verwerfen Sie sie in der Reflexion."
        return unrequested(reason).map { "\(text) \($0)" } ?? text
    }

    public static func failed(_ message: String) -> String { "Keine Aufnahme gespeichert. \(message)" }

    public static let refused = "Aufnahme gelöscht. Die Freigabe war nicht mehr aktiv, oder die Sitzung wurde gelöscht."
    public static let waitingForUnlock = "Aufnahme gesichert. Geprüft wird sie nach dem Entsperren."
    public static let unconfirmed =
        "Der Abschluss der Aufnahme ist noch nicht bestätigt. Geprüft wird sie spätestens beim nächsten Start der App."

    private static func unrequested(_ reason: TakeEndReason?) -> String? {
        reason == .operatorStop ? nil : reason?.textDE
    }
}
