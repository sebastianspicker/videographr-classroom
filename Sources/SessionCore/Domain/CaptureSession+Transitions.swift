import Foundation

/// Operator-supplied consent form state. Validation happens in `CaptureSession.replaceConsentGrants`.
public struct ConsentGrantDraft: Equatable, Sendable {
    public let scopes: Set<ConsentScope>
    public let documentIdentifier: String
    public let documentVersion: String
    public let participantGroupPseudonym: String
    public let expiresAt: Date?

    public init(
        scopes: Set<ConsentScope>,
        documentIdentifier: String,
        documentVersion: String,
        participantGroupPseudonym: String,
        expiresAt: Date?
    ) {
        self.scopes = scopes
        self.documentIdentifier = documentIdentifier
        self.documentVersion = documentVersion
        self.participantGroupPseudonym = participantGroupPseudonym
        self.expiresAt = expiresAt
    }

    func repeats(_ grant: ConsentGrant) -> Bool {
        scopes == grant.scopes && expiresAt == grant.expiresAt
            && documentIdentifier.trimmed == grant.documentIdentifier
            && documentVersion.trimmed == grant.documentVersion
            && participantGroupPseudonym.trimmed == grant.participantGroupPseudonym
    }
}

extension CaptureSession {
    /// Enters experimental research mode with the supplied protocol reference. The reference is
    /// stored as given; `hasUsableExperimentalProtocol(at:)` decides whether it is usable.
    public mutating func activateExperimentalMode(protocol reference: ResearchProtocolReference) {
        experimentalProtocol = reference
        operatingMode = .experimentalResearch
    }

    public mutating func returnToEvidenceSafe() {
        operatingMode = .evidenceSafe
        experimentalProtocol = nil
    }

    /// True while a take still depends on the grants and mode it was started with. Replacing them
    /// would read as a withdrawal at finalization, and refused media is removed.
    public var hasOpenTake: Bool { takeManifests.contains(where: RecordingStateMachine.isFinalizable) }

    /// Withdraws every active grant without documenting a new one.
    public mutating func withdrawConsentGrants(at now: Date) {
        for index in consentGrants.indices where consentGrants[index].withdrawnAt == nil {
            consentGrants[index].withdrawnAt = now
        }
    }

    /// Replaces active scoped grants while retaining withdrawn records for auditability.
    /// Every active grant is withdrawn at `now`; a new grant is appended only for a complete draft.
    /// A draft that repeats the only active grant changes nothing, so its identity stays valid.
    public mutating func replaceConsentGrants(with draft: ConsentGrantDraft, at now: Date) {
        let active = consentGrants.filter { $0.withdrawnAt == nil }
        if active.count == 1, draft.repeats(active[0]) { return }
        withdrawConsentGrants(at: now)
        let documentID = draft.documentIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = draft.documentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let pseudonym = draft.participantGroupPseudonym.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.scopes.isEmpty, !documentID.isEmpty, !version.isEmpty, !pseudonym.isEmpty {
            var values = ConsentGrant.Values()
            values.scopes = draft.scopes
            values.documentIdentifier = documentID
            values.documentVersion = version
            values.participantGroupPseudonym = pseudonym
            values.grantedAt = now
            values.expiresAt = draft.expiresAt
            consentGrants.append(ConsentGrant(values))
        }
    }
}
