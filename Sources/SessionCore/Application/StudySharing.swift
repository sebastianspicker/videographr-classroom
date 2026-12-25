import Foundation

/// What the sharing page says about a package before it is built. Everything is derived from
/// `StudyExportProjection`, so that the page and the package cannot drift apart.
public struct StudySharingReview: Equatable, Sendable {
    public struct FreeText: Equatable, Identifiable, Sendable {
        public let id: String
        public let titleDE: String
        public let text: String
    }

    /// Required purposes in their fixed order.
    public let requiredScopes: [ConsentScope]
    public let missingScopes: [ConsentScope]
    public let journalProblemDE: String?
    public let contentsDE: [String]
    /// Everything a person typed that leaves the device with the package.
    public let freeTexts: [FreeText]

    public var canShare: Bool { missingScopes.isEmpty && journalProblemDE == nil }

    public init(session source: CaptureSession, journalProblemDE: String?, at now: Date = Date()) {
        let projection = StudyExportProjection.make(from: source)
        requiredScopes = ConsentScope.allCases.filter(projection.requiredScopes.contains)
        missingScopes = requiredScopes.filter { !source.authorizes($0, at: now) }
        self.journalProblemDE = journalProblemDE
        contentsDE = Self.contents(of: projection)
        freeTexts = Self.freeTexts(in: projection)
    }

    private static func contents(of projection: StudyExportProjection) -> [String] {
        let session = projection.session
        var lines = ["Titel, Fach, Klassenstufe, Stundenziel, Standort und weitere Angaben zur Sitzung"]
        if session.reflection.filledCount > 0 { lines.append("Antworten auf die vier Fragen, auch angefangene Texte") }
        if !projection.annotations.isEmpty { lines.append("Notizen mit Zeitbereich und Pseudonym") }
        if !session.consentGrants.isEmpty {
            lines.append("Alle Freigaben mit Dokument, Version und Gruppenpseudonym, auch widerrufene")
        }
        if !session.takeManifests.isEmpty {
            lines.append(
                "Angaben zur Aufnahme: Zeiten, Gerät, Einstellungen, Pseudonym der aufnehmenden Person "
                    + "und gegebenenfalls die Begründung einer Ausnahme"
            )
        }
        if !projection.observations.isEmpty { lines.append("Technische Messwerte und Ereignisse der Aufnahme") }
        if !session.mediaAssets.isEmpty { lines.append("Länge, Format und Prüfsumme des Videos") }
        if session.operatingMode == .experimentalResearch {
            lines.append("Forschungsprotokoll mit Aufsicht oder Kontakt")
            if !projection.codingSnapshots.isEmpty { lines.append("Experimentelle, nicht validierte Hypothesen") }
        }
        return lines
    }

    private static func freeTexts(in projection: StudyExportProjection) -> [FreeText] {
        let session = projection.session, context = session.context
        var texts: [(String, String, String)] = [
            ("title", "Titel", session.title),
            ("subject", "Fach", context.subject),
            ("grade", "Klassenstufe", context.gradeLevel),
            ("goal", "Stundenziel", context.lessonGoal),
            ("site", "Standort", context.schoolOrSite),
            ("notes", "Bemerkungen", context.notes)
        ]
        // The stored default is a technical value, not something a person wrote.
        if session.retentionPolicy.actionAfterExpiry != RetentionPolicy().actionAfterExpiry {
            texts.append(("retention", "Vorgehen nach Ablauf der Aufbewahrung", session.retentionPolicy.actionAfterExpiry))
        }
        for prompt in ReflectionPromptID.allCases {
            texts.append(("answer-\(prompt.rawValue)", "Antwort zu Frage \(prompt.number), \(prompt.laneTitleDE)", session.reflection[prompt]))
        }
        for note in projection.annotations.sorted(by: { ($0.promptOrder, $0.startMilliseconds) < ($1.promptOrder, $1.startMilliseconds) }) {
            texts.append((note.id.uuidString, "\(note.referenceDE(namingQuestion: true)), \(note.authorPseudonym)", note.note))
        }
        for take in session.takeManifests {
            texts.append(("override-\(take.id)", "Begründung der Ausnahme, \(take.decision.operatorPseudonym)", take.decision.overrideReason ?? ""))
        }
        for grant in session.consentGrants {
            let state = grant.withdrawnAt == nil ? "Freigabe" : "Widerrufene Freigabe"
            texts.append((
                "grant-\(grant.id)", state,
                "\(grant.documentIdentifier), Version \(grant.documentVersion), \(grant.participantGroupPseudonym)"
            ))
        }
        // The record of a take keeps the protocol it was made under, also after another one replaced it.
        var listed: Set<String> = Set([session.experimentalProtocol?.protocolIdentifier].compactMap { $0 })
        for take in session.takeManifests {
            guard let recorded = take.authorization?.researchProtocolIdentifier, listed.insert(recorded).inserted else { continue }
            texts.append(("protocol-\(take.id)", "Forschungsprotokoll der Aufnahme", recorded))
        }
        if let reference = session.experimentalProtocol {
            texts.append(("protocol", "Forschungsprotokoll", reference.protocolIdentifier))
            texts.append(("oversight", "Aufsicht oder Kontakt", reference.oversightReference))
        }
        return texts.filter { !$0.2.isBlank }.map { FreeText(id: $0.0, titleDE: $0.1, text: $0.2) }
    }
}

private extension EvidenceAnnotation {
    var promptOrder: Int { ReflectionPromptID(rawValue: promptIdentifier)?.number ?? .max }
}

public extension ExportEventStatus {
    var titleDE: String {
        switch self {
        case .attempted: "Noch offen"
        case .completed: "Abgeschlossen"
        case .cancelled: "Abgebrochen"
        case .failed: "Fehlgeschlagen"
        case .outcomeUnknown: "Ausgang unbekannt"
        }
    }

    var detailDE: String {
        switch self {
        case .attempted: "Ein Abschluss ist noch nicht bestätigt."
        case .completed:
            "Das System meldet den Vorgang als abgeschlossen. Das belegt nicht, dass das Paket angekommen ist. "
                + "Weitergegebene Kopien kann die App nicht zurückholen."
        case .cancelled: "Die Systemauswahl wurde ohne Weitergabe geschlossen."
        case .failed: "Das System hat einen Fehler gemeldet."
        case .outcomeUnknown: "Die App wurde vor einer Rückmeldung gesperrt oder beendet. Das Paket kann angekommen sein."
        }
    }
}
