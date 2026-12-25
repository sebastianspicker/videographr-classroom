import Foundation

public extension ConsentScope {
    /// The one name of a purpose, used on every screen.
    var titleDE: String {
        switch self {
        case .collection: "Erhebung"
        case .localReflection: "Lokale Reflexion"
        case .researchProcessing: "Forschung"
        case .secondaryUse: "Sekundärnutzung"
        case .externalSharing: "Externe Weitergabe"
        }
    }

    var unlocksDE: String {
        switch self {
        case .collection: "Nötig für Aufnahme und Weitergabe"
        case .localReflection: "Nötig für Aufnahme, Videoimport und Notizen"
        case .researchProcessing: "Nötig für den experimentellen Modus"
        case .secondaryUse, .externalSharing: "Nötig für die Weitergabe der Metadaten"
        }
    }
}

public extension CaptureSession {
    /// The grant that currently documents consent, whether or not it has expired.
    var currentConsentGrant: ConsentGrant? { consentGrants.last { $0.withdrawnAt == nil } }

    func authorizedScopes(at date: Date = Date()) -> [ConsentScope] {
        ConsentScope.allCases.filter { authorizes($0, at: date) }
    }
}

public extension ConsentGrant {
    var documentedDE: String { "Dokumentiert am \(grantedAt.formatted(germanDateTime))" }

    func validityDE(at now: Date = Date()) -> String {
        expiresAt.map { expiryDE($0, at: now) } ?? "Ohne Ablaufdatum"
    }
}

public extension ResearchProtocolReference {
    func validityDE(at now: Date = Date()) -> String { expiryDE(expiresAt, at: now) }
}

private func expiryDE(_ expiry: Date, at now: Date) -> String {
    "\(expiry > now ? "Gültig bis" : "Abgelaufen am") \(expiry.expiryTextDE)"
}

/// What the operator typed about consent, before it is documented. Nothing here grants anything.
public struct ConsentForm: Equatable, Sendable {
    public enum Missing: CaseIterable, Sendable { case document, version, group, scope, futureExpiry }
    public enum State: Equatable, Sendable { case unchanged, incomplete, pending }

    public var documentIdentifier = ""
    public var documentVersion = ""
    public var groupPseudonym = ""
    public var scopes: Set<ConsentScope> = []
    public var hasExpiry = false
    public var expiresAt: Date

    /// Starts from the documented grant, or empty for a session without one.
    public init(session: CaptureSession, now: Date = Date()) {
        let nextYear = (Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now).endOfDay
        guard let grant = session.currentConsentGrant else { expiresAt = nextYear; return }
        documentIdentifier = grant.documentIdentifier
        documentVersion = grant.documentVersion
        groupPseudonym = grant.participantGroupPseudonym
        scopes = grant.scopes
        hasExpiry = grant.expiresAt != nil
        expiresAt = grant.expiresAt?.endOfDay ?? nextYear
    }

    public func missing(at now: Date = Date()) -> [Missing] {
        Missing.allCases.filter { field in
            switch field {
            case .document: documentIdentifier.isBlank
            case .version: documentVersion.isBlank
            case .group: groupPseudonym.isBlank
            case .scope: scopes.isEmpty
            case .futureExpiry: hasExpiry && expiresAt.endOfDay <= now
            }
        }
    }

    /// Whether the form differs from what the session documents, and if so, whether it is complete.
    public func state(comparedTo session: CaptureSession, at now: Date = Date()) -> State {
        let documented = ConsentForm(session: session, now: now)
        // An expiry stored with a time can be over although its day is not; documenting it again helps.
        let reopensToday = hasExpiry && expiresAt.endOfDay > now
            && session.currentConsentGrant?.expiresAt.map { $0 <= now } == true
        let sameExpiry = !reopensToday && hasExpiry == documented.hasExpiry && (!hasExpiry || expiresAt == documented.expiresAt)
        if documentIdentifier.trimmed == documented.documentIdentifier.trimmed,
           documentVersion.trimmed == documented.documentVersion.trimmed,
           groupPseudonym.trimmed == documented.groupPseudonym.trimmed,
           scopes == documented.scopes, sameExpiry {
            return .unchanged
        }
        return missing(at: now).isEmpty ? .pending : .incomplete
    }

    public var draft: ConsentGrantDraft {
        ConsentGrantDraft(
            scopes: scopes,
            documentIdentifier: documentIdentifier,
            documentVersion: documentVersion,
            participantGroupPseudonym: groupPseudonym,
            expiresAt: hasExpiry ? expiresAt.endOfDay : nil
        )
    }
}

public extension ConsentForm.Missing {
    var titleDE: String {
        switch self {
        case .document: "Einwilligungsdokument"
        case .version: "Version"
        case .group: "Gruppenpseudonym"
        case .scope: "mindestens ein Zweck"
        case .futureExpiry: "ein Ablaufdatum in der Zukunft"
        }
    }
}

/// Entries for the experimental mode. A session without a protocol always starts empty, so an
/// acknowledgement never carries over from another session.
public struct ResearchProtocolForm: Equatable, Sendable {
    public enum Missing: CaseIterable, Sendable { case identifier, oversight, futureExpiry, acknowledgement, researchScope }

    public var identifier = ""
    public var oversight = ""
    public var expiresAt: Date
    public var isAcknowledged = false

    public init(session: CaptureSession, now: Date = Date()) {
        guard let reference = session.experimentalProtocol else {
            expiresAt = (Calendar.current.date(byAdding: .month, value: 6, to: now) ?? now).endOfDay
            return
        }
        identifier = reference.protocolIdentifier
        oversight = reference.oversightReference
        expiresAt = reference.expiresAt.endOfDay
        isAcknowledged = true
    }

    public func missing(in session: CaptureSession, at now: Date = Date()) -> [Missing] {
        Missing.allCases.filter { field in
            switch field {
            case .identifier: identifier.isBlank
            case .oversight: oversight.isBlank
            case .futureExpiry: expiresAt.endOfDay <= now
            case .acknowledgement: !isAcknowledged
            case .researchScope: !session.authorizes(.researchProcessing, at: now)
            }
        }
    }
}

public extension CaptureSession {
    /// Why the experimental mode is chosen but cannot be used, or nil.
    func experimentalProblemDE(at now: Date = Date()) -> String? {
        guard operatingMode == .experimentalResearch, !hasUsableExperimentalProtocol(at: now) else { return nil }
        guard let experimentalProtocol else { return "Protokoll fehlt" }
        if experimentalProtocol.expiresAt <= now { return "Protokoll abgelaufen" }
        return experimentalProtocol.isUsable(at: now)
            ? "Freigabe „\(ConsentScope.researchProcessing.titleDE)“ fehlt"
            : "Protokoll unvollständig"
    }
}

public extension ResearchProtocolForm.Missing {
    var titleDE: String {
        switch self {
        case .identifier: "Protokoll-ID"
        case .oversight: "Aufsicht oder Kontakt"
        case .futureExpiry: "ein Ablaufdatum in der Zukunft"
        case .acknowledgement: "Ihre Bestätigung"
        case .researchScope: "die dokumentierte Freigabe „Forschung“"
        }
    }
}

/// What still has to be done before a recording can start, in the order of the form.
public struct SetupChecklist: Equatable, Sendable {
    public enum Target: Hashable, Sendable { case title, subject, duration, lessonGoal, consent, mode }
    public enum Status: Equatable, Sendable { case done, missing, later }

    public struct Item: Equatable, Identifiable, Sendable {
        public let id: String
        public let status: Status
        public let titleDE: String
        public let detailDE: String?
        /// Where the operator can fix it.
        public let target: Target?
    }

    public let items: [Item]
    public var isComplete: Bool { !items.contains { $0.status == .missing } }

    /// `freeMinutes` is what fits on the device, or nil while that is unknown. Once the session has its
    /// take, only what notes and sharing need is still open.
    public init(session: CaptureSession, step: SetupNextStep = .record, freeMinutes: Int? = nil, at now: Date = Date()) {
        let isBeforeTake = step == .record
        items = [
            Self.lesson(session), Self.consent(session, now, isBeforeTake: isBeforeTake),
            Self.mode(session, now, isBeforeTake: isBeforeTake),
            isBeforeTake ? Self.storage(session, freeMinutes) : nil, isBeforeTake ? Self.spokenCheck : nil
        ].compactMap { $0 }
    }

    private static func lesson(_ session: CaptureSession) -> Item {
        var open: [(Target, String)] = []
        if session.title.isBlank { open.append((.title, "Titel")) }
        if session.context.subject.isBlank { open.append((.subject, "Fach")) }
        if session.context.lessonGoal.isBlank { open.append((.lessonGoal, "Stundenziel")) }
        return Item(
            id: "lesson",
            status: open.isEmpty ? .done : .missing,
            titleDE: open.isEmpty ? "Unterricht beschrieben" : "Angaben zum Unterricht fehlen",
            detailDE: open.isEmpty ? nil : "Es fehlt: " + open.map(\.1).joined(separator: ", ") + ".",
            target: open.first?.0
        )
    }

    private static func consent(_ session: CaptureSession, _ now: Date, isBeforeTake: Bool) -> Item {
        let open = [ConsentScope.collection, .localReflection].filter { !session.authorizes($0, at: now) }
        guard !open.isEmpty else {
            return Item(id: "consent", status: .done, titleDE: "Freigaben dokumentiert", detailDE: nil, target: nil)
        }
        if let expiry = session.currentConsentGrant?.expiresAt, expiry <= now {
            return Item(
                id: "consent", status: .missing, titleDE: "Freigaben abgelaufen",
                detailDE: "Gültig bis \(expiry.expiryTextDE).", target: .consent
            )
        }
        return Item(
            id: "consent", status: .missing,
            titleDE: open.count == 1 ? "Freigabe „\(open[0].titleDE)“ fehlt" : "Freigaben fehlen",
            detailDE: !isBeforeTake
                ? "Gesperrt \(open.count == 1 ? "ist" : "sind") bis dahin: "
                    + open.map { $0 == .collection ? "Weitergabe" : "Notizen" }.joined(separator: " und ") + "."
                : (open.count == 1
                    ? "Ohne sie startet keine Aufnahme."
                    : "Für eine Aufnahme nötig: " + open.map(\.titleDE).joined(separator: " und ") + "."),
            target: .consent
        )
    }

    private static func mode(_ session: CaptureSession, _ now: Date, isBeforeTake: Bool) -> Item? {
        guard session.operatingMode == .experimentalResearch else { return nil }
        guard let problem = session.experimentalProblemDE(at: now) else {
            return Item(id: "mode", status: .done, titleDE: "Forschungsprotokoll gültig", detailDE: nil, target: nil)
        }
        return Item(
            id: "mode", status: .missing, titleDE: problem,
            detailDE: isBeforeTake
                ? "Im experimentellen Modus startet so keine Aufnahme."
                : "Experimentelle Funktionen sind bis dahin gesperrt.",
            target: .mode
        )
    }

    private static func storage(_ session: CaptureSession, _ freeMinutes: Int?) -> Item? {
        guard let freeMinutes, freeMinutes < session.plannedDurationMinutes else { return nil }
        return Item(
            id: "storage", status: .missing, titleDE: "Zu wenig freier Speicher",
            detailDE: PlannedDuration.storageDE(remainingMinutes: freeMinutes, plannedMinutes: session.plannedDurationMinutes).textDE,
            target: .duration
        )
    }

    private static let spokenCheck = Item(
        id: "spokenCheck", status: .later, titleDE: "Sprechprobe", detailDE: "Folgt im Schritt Aufnahme.", target: nil
    )
}

public extension SetupChecklist.Target {
    var actionDE: String {
        switch self {
        case .title: "Titel ergänzen"
        case .subject: "Fach ergänzen"
        case .duration: "Dauer ändern"
        case .lessonGoal: "Stundenziel ergänzen"
        case .consent: "Freigaben ergänzen"
        case .mode: "Modus prüfen"
        }
    }
}

public extension Date {
    /// An expiry is chosen as a day and lasts until its end, as a signed form says it.
    var endOfDay: Date { Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: self) ?? self }

    /// The day alone, or with the time for a date stored before expiries lasted until the end of the day.
    var expiryTextDE: String {
        abs(endOfDay.timeIntervalSince(self)) < 1
            ? formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "de_DE")))
            : formatted(germanDateTime)
    }
}

let germanDateTime = Date.FormatStyle(date: .numeric, time: .shortened, locale: Locale(identifier: "de_DE"))

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { trimmed.isEmpty }
}
