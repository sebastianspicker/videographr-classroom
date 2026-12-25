import SessionCore
import SwiftUI

extension SetupView {
    var nextStep: SetupNextStep {
        SetupNextStep(session: appStore.session, hasUnresolvedTake: !appStore.unresolvedTakeIDs.isEmpty)
    }

    var consentState: ConsentForm.State { interface.consent.state(comparedTo: appStore.session) }
    var consentIsOpen: Bool { consentState != .unchanged }

    var consentQuestionDE: String {
        let missing = interface.consent.missing().map(\.titleDE).joined(separator: ", ")
        return consentState == .pending
            ? "Sie haben die Angaben zu den Freigaben geändert. Bis Sie sie dokumentieren, gilt der bisherige Stand."
            : "Sie haben die Angaben zu den Freigaben geändert. Es fehlt: \(missing). Bis Sie sie dokumentieren, gilt der bisherige Stand."
    }

    var protocolFormIsStarted: Bool {
        let form = interface.researchProtocol
        return !form.identifier.isEmpty || !form.oversight.isEmpty || form.isAcknowledged
    }

    func sessionBinding<Value>(_ keyPath: WritableKeyPath<CaptureSession, Value>) -> Binding<Value> {
        appStore.binding(keyPath)
    }

    func contextBinding(_ keyPath: WritableKeyPath<SessionContext, String>) -> Binding<String> {
        appStore.binding((\CaptureSession.context).appending(path: keyPath))
    }

    func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    func updateFreeRecordingTime() async {
        guard let bytes = await appStore.availableCapacityBytes() else { return }
        freeRecordingMinutes = CaptureCapacity.remainingMinutes(availableBytes: bytes)
    }

    // MARK: Focus

    func moveToNextField() {
        switch focusedField {
        case .title: focusedField = .subject
        case .subject: focusedField = .grade
        case .grade: focusedField = .goal
        case .document: focusedField = .version
        case .version: focusedField = .group
        case .site: focusedField = .contextNotes
        case .protocolID: focusedField = .oversight
        default: focusedField = nil
        }
    }

    func focus(on target: SetupChecklist.Target) {
        switch target {
        case .title: focusedField = .title
        case .subject: focusedField = .subject
        case .duration: focusFirst(of: [], otherwise: target)
        case .lessonGoal: focusedField = .goal
        case .consent: focusFirst(of: interface.consent.missing().compactMap(\.field), otherwise: target)
        case .mode: focusFirst(of: interface.researchProtocol.missing(in: appStore.session).compactMap(\.field), otherwise: target)
        }
    }

    private func focusFirst(of fields: [Field], otherwise target: SetupChecklist.Target) {
        focusedField = appStore.settingsBlockerDE == nil ? fields.first : nil
        if focusedField == nil { spokenTarget = target }
    }

    // MARK: Actions

    /// Saves and leads to the next step. Consent that was typed but not documented has no effect,
    /// so the operator decides first; while the form is locked there is nothing to decide.
    func proceed(asksAboutConsent: Bool = true) {
        focusedField = nil
        if asksAboutConsent, consentIsOpen, appStore.settingsBlockerDE == nil {
            askingAboutConsent = true
            return
        }
        appStore.lastStoreError = nil
        continuing = true
        Task { @MainActor in
            let saved = await appStore.flushPendingChanges()
            continuing = false
            guard saved else { return }
            if nextStep == .record { onContinue() } else { onReflect() }
        }
    }

    @discardableResult
    func documentConsent() -> Bool {
        guard appStore.updateConsentGrant(interface.consent.draft) else { return false }
        interface.consent = ConsentForm(session: appStore.session)
        announce("Freigaben dokumentiert")
        return true
    }

    func withdrawConsent() {
        appStore.withdrawConsent()
        interface.consent = ConsentForm(session: appStore.session)
        announce("Alle Freigaben widerrufen")
    }

    func activateExperimentalMode() {
        let form = interface.researchProtocol
        guard appStore.activateExperimentalMode(protocol: ResearchProtocolReference(
            protocolIdentifier: form.identifier,
            oversightReference: form.oversight,
            expiresAt: form.expiresAt.endOfDay
        )) else { return }
        interface.researchProtocol = ResearchProtocolForm(session: appStore.session)
        announce("Experimenteller Modus ist aktiv")
    }

    func returnToStandardMode() {
        guard appStore.returnToEvidenceSafe() else { return }
        interface.researchProtocol = ResearchProtocolForm(session: appStore.session)
        experimentalFormIsOpen = false
        announce("Standardmodus ist aktiv")
    }
}

private extension ConsentForm.Missing {
    var field: SetupView.Field? {
        switch self {
        case .document: .document
        case .version: .version
        case .group: .group
        case .scope, .futureExpiry: nil
        }
    }
}

private extension ResearchProtocolForm.Missing {
    var field: SetupView.Field? {
        switch self {
        case .identifier: .protocolID
        case .oversight: .oversight
        case .futureExpiry, .acknowledgement, .researchScope: nil
        }
    }
}
