import Foundation

public extension SessionContext {
    /// "Klasse 6" for "6", "6b", "5/6" or "7a/b"; anything else, such as "Q1" or "6. Klasse", as it was typed.
    var gradeDE: String {
        let grade = gradeLevel.trimmed
        return grade.wholeMatch(of: #/\d+\s?[a-zA-Z]?(\s?[/–-]\s?(\d+\s?[a-zA-Z]?|[a-zA-Z]))?/#) == nil ? grade : "Klasse \(grade)"
    }

    /// "Mathematik, Klasse 6", or empty.
    var lessonDE: String { lessonParts.joined(separator: ", ") }

    fileprivate var lessonParts: [String] { [subject.trimmed, gradeDE].filter { !$0.isEmpty } }
}

public extension CaptureSession {
    /// "Mathematik, Klasse 6, geplant 45 Minuten"
    var planSummaryDE: String {
        let duration = "geplant \(PlannedDuration.textDE(plannedDurationMinutes))"
        let parts = context.lessonParts
        return parts.isEmpty ? "Geplant \(PlannedDuration.textDE(plannedDurationMinutes))" : (parts + [duration]).joined(separator: ", ")
    }

    fileprivate var hasOwnTake: Bool {
        recordingRelativePath != nil || mediaAssets.contains { $0.role == .ownRecorded }
    }
}

/// The planned length moves on a grid of five minutes. A stored value beside the grid stays until
/// it is changed and then goes to the next point of the grid.
public enum PlannedDuration {
    public static let range = 5...240
    private static let step = 5

    public static func longer(than minutes: Int) -> Int? {
        let next = max(range.lowerBound, (minutes / step + 1) * step)
        return next <= range.upperBound ? next : nil
    }

    public static func shorter(than minutes: Int) -> Int? {
        let next = min(range.upperBound, (minutes - 1) / step * step)
        return next >= range.lowerBound ? next : nil
    }

    public static func textDE(_ minutes: Int) -> String { "\(minutes) \(minutes == 1 ? "Minute" : "Minuten")" }

    /// How the free space compares with the plan.
    public static func storageDE(remainingMinutes: Int, plannedMinutes: Int) -> (textDE: String, isEnough: Bool) {
        let remedy = "Geben Sie Speicher frei\(remainingMinutes > 0 ? " oder kürzen Sie die geplante Dauer" : ""), sonst startet die Aufnahme nicht."
        guard remainingMinutes > 0 else { return ("Kein Speicher für eine Aufnahme frei. \(remedy)", false) }
        let amount = remainingMinutes < 120 ? textDE(remainingMinutes) : "\(remainingMinutes / 60) Stunden"
        return remainingMinutes < plannedMinutes
            ? ("Der freie Speicher reicht nur für etwa \(amount). \(remedy)", false)
            : ("Der freie Speicher reicht für etwa \(amount).", true)
    }
}

/// Where the primary action of the session form leads. A session holds one own take, so after it,
/// or while an interrupted one waits for a decision, the next step is the reflection.
public enum SetupNextStep: Equatable, Sendable {
    case record, reflect, reviewTake

    public init(session: CaptureSession, hasUnresolvedTake: Bool) {
        self = hasUnresolvedTake ? .reviewTake : (session.hasOwnTake ? .reflect : .record)
    }

    public var actionDE: String {
        switch self {
        case .record: "Weiter zur Aufnahme"
        case .reflect: "Weiter zur Reflexion"
        case .reviewTake: "Unterbrochene Aufnahme prüfen"
        }
    }

    /// Why the form does not lead to a recording.
    public var reasonDE: (title: String, detail: String)? {
        switch self {
        case .record: nil
        case .reflect: ("Diese Sitzung hat bereits eine Aufnahme", "Legen Sie für die nächste Stunde eine neue Sitzung an.")
        case .reviewTake: ("Unterbrochene Aufnahme noch nicht geprüft", "Entscheiden Sie in der Reflexion, was mit ihr geschieht.")
        }
    }
}

/// One row in the list of sessions: enough to tell two lessons of the same week apart.
public struct SessionRowSummary: Equatable, Sendable {
    public let titleDE: String
    /// Start of the own take, otherwise the day the session was created.
    public let dateDE: String
    /// Subject and grade, or nil when neither is known.
    public let lessonDE: String?
    public let recordingDE: String
    public let hasRecording: Bool
    public let notesDE: String
    /// The row for VoiceOver, with the length in words.
    public let spokenDE: String

    public init(session: CaptureSession) {
        let own = session.mediaAssets.first { $0.role == .ownRecorded }
        let start = session.takeManifests.first { $0.mediaAssetID == own?.id }?.startedAt
        let lesson = session.context.lessonDE
        let notes = session.evidenceAnnotations.count
        titleDE = session.title.isBlank ? "Ohne Titel" : session.title.trimmed
        dateDE = (start ?? own?.createdAt ?? session.createdAt).formatted(germanDateTime)
        lessonDE = lesson.isEmpty ? nil : lesson
        // The record of a take exists before the camera starts, so an open take comes first.
        hasRecording = !session.hasOpenTake && (session.hasOwnTake || !session.mediaAssets.isEmpty)
        recordingDE = Self.recording(session, own: own) { CaptureProgress.clockText(seconds: $0) }
        notesDE = notes == 0 ? "Keine Notizen" : "\(notes) \(notes == 1 ? "Notiz" : "Notizen")"
        let spokenRecording = Self.recording(session, own: own) { CaptureProgress.spokenDE(seconds: $0) }
        spokenDE = [titleDE, dateDE, lessonDE, spokenRecording, notesDE].compactMap { $0 }.joined(separator: ", ")
    }

    /// Names everything that goes with the session, whether or not the session has it.
    public var deletionDE: String {
        "„\(titleDE)“ vom \(dateDE) wird mit Video, Notizen, dokumentierten Freigaben, Messprotokollen und dem "
            + "Protokoll der Weitergaben gelöscht. Importquellen und bereits weitergegebene Kopien bleiben bestehen."
    }

    private static func recording(_ session: CaptureSession, own: SessionMediaAsset?, length: (Int) -> String) -> String {
        func named(_ name: String, _ asset: SessionMediaAsset?) -> String {
            asset?.durationMilliseconds.map { "\(name) \(length(Int($0 / 1_000)))" } ?? name
        }
        let imports = session.mediaAssets.filter { $0.role == .otherImported }
        var parts: [String] = []
        if session.hasOpenTake {
            parts.append("Aufnahme noch nicht geprüft")
        } else if session.hasOwnTake {
            parts.append(named("Aufnahme", own))
        }
        if imports.count == 1 { parts.append(named(parts.isEmpty ? "Importiertes Video" : "importiertes Video", imports[0])) }
        if imports.count > 1 { parts.append("\(imports.count) importierte Videos") }
        return parts.isEmpty ? "Keine Aufnahme" : parts.joined(separator: ", ")
    }
}
