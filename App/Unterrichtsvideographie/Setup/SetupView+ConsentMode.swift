import SessionCore
import LearnContent
import SwiftUI

extension SetupView {
    // MARK: Consent

    var consentPanel: some View {
        let isLocked = appStore.settingsBlockerDE != nil
        return VStack(alignment: .leading, spacing: Space.l) {
            consentStatus
            consentFields
                .disabled(isLocked)
                .opacity(isLocked ? 0.6 : 1)
            consentActions(isLocked: isLocked)
        }
    }

    private var consentStatus: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let blocker = appStore.settingsBlockerDE {
                StatusMark(blocker, kind: .attention)
            }
            if let grant = appStore.session.currentConsentGrant {
                let isExpired = grant.expiresAt.map { $0 <= Date() } ?? false
                StatusMark(grant.documentedDE, kind: isExpired ? .open : .secured)
                    .accessibilityFocused($spokenTarget, equals: .consent)
                StatusMark(grant.validityDE(), kind: isExpired ? .attention : .neutral)
            } else {
                StatusMark("Noch keine Freigaben dokumentiert", kind: .open)
                    .accessibilityFocused($spokenTarget, equals: .consent)
            }
        }
    }

    @ViewBuilder
    private var consentFields: some View {
        @Bindable var interface = interface
        VStack(alignment: .leading, spacing: Space.l) {
            FieldPair {
                consentField("Einwilligungsdokument", prompt: "Kennung", text: $interface.consent.documentIdentifier,
                             focus: .document, id: "setup.consent.document")
            } trailing: {
                consentField("Version", prompt: "", text: $interface.consent.documentVersion,
                             focus: .version, id: "setup.consent.version")
            }
            consentField("Gruppenpseudonym", prompt: "Kein Klarname", text: $interface.consent.groupPseudonym,
                         focus: .group, id: "setup.consent.pseudonym")
            VStack(alignment: .leading, spacing: 0) {
                FieldLabel("Erlaubte Zwecke")
                    .padding(.bottom, Space.xs)
                    .accessibilityAddTraits(.isHeader)
                ForEach(ConsentScope.allCases, id: \.self) { scope in
                    scopeToggle(scope)
                    Rule()
                }
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Toggle("Ablaufdatum festlegen", isOn: $interface.consent.hasExpiry)
                    .toggleStyle(CheckboxStyle())
                if interface.consent.hasExpiry {
                    FormField("Gültig bis") {
                        GermanDatePicker(title: "Gültig bis", date: $interface.consent.expiresAt)
                    }
                }
            }
        }
    }

    private func consentField(
        _ label: String, prompt: String, text: Binding<String>, focus: Field, id: String
    ) -> some View {
        let isMissing = consentState == .incomplete
            && text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return FormField(label, hint: isMissing ? "Fehlt noch" : nil) {
            identifierField(label, prompt: prompt, text: text, focus: focus, id: id)
                .submitLabel(focus == .group ? .done : .next)
        }
    }

    private func identifierField(
        _ label: String, prompt: String = "", text: Binding<String>, focus: Field, id: String, mono: Bool = true
    ) -> some View {
        TextField(prompt, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityLabel(label)
            .fieldInput(mono: mono)
            .accessibilityIdentifier(id)
            .focused($focusedField, equals: focus)
    }

    private func scopeToggle(_ scope: ConsentScope) -> some View {
        Toggle(isOn: Binding(
            get: { interface.consent.scopes.contains(scope) },
            set: { enabled in
                if enabled { interface.consent.scopes.insert(scope) } else { interface.consent.scopes.remove(scope) }
            }
        )) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(scope.titleDE)
                HyphenatedText(scope.unlocksDE)
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
            }
            .padding(.vertical, Space.m)
        }
        .toggleStyle(CheckboxStyle())
        .accessibilityIdentifier("setup.consent.scope.\(scope.rawValue)")
    }

    private func consentActions(isLocked: Bool) -> some View {
        let missing = interface.consent.missing()
        return VStack(alignment: .leading, spacing: Space.m) {
            if consentIsOpen, !isLocked {
                StatusMark("Änderungen sind noch nicht dokumentiert", kind: .attention)
            }
            if !missing.isEmpty, !isLocked {
                HyphenatedText("Es fehlt: \(missing.map(\.titleDE).joined(separator: ", ")).")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttonRow {
                Button("Freigaben dokumentieren") { documentConsent() }
                    .buttonStyle(ActionButtonStyle(kind: .secondary))
                    .disabled(isLocked || consentState != .pending)
                    .accessibilityIdentifier("setup.consent.save")
                if appStore.session.currentConsentGrant != nil {
                    Button("Alle Freigaben widerrufen…") { confirmingWithdrawal = true }
                        .buttonStyle(ActionButtonStyle(kind: .destructive))
                        .accessibilityIdentifier("setup.consent.withdraw")
                        .alert("Alle Freigaben widerrufen?", isPresented: $confirmingWithdrawal) {
                            Button("Freigaben widerrufen", role: .destructive, action: withdrawConsent)
                            Button("Abbrechen", role: .cancel) {}
                        } message: {
                            Text(withdrawalMessage)
                        }
                }
            }
        }
    }

    private var withdrawalMessage: String {
        var take = ""
        if appStore.takeIsBeingSecured {
            take = "Die Aufnahme, die gerade gesichert wird, wird gelöscht. "
        } else if !appStore.unresolvedTakeIDs.isEmpty {
            take = "Die unterbrochene Aufnahme wird gelöscht. "
        }
        return "Aufnahme, Videoimport, Notizen und Weitergabe sind in dieser Sitzung dann nicht mehr möglich. "
            + "Der Widerruf wird mit Datum festgehalten. "
            + take
            + "Bereits übernommene Videos bleiben, bis Sie die Sitzung löschen."
    }

    /// Buttons side by side where they fit.
    private func buttonRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.m, content: content)
            VStack(alignment: .leading, spacing: Space.m, content: content)
        }
    }

    // MARK: Mode

    private var modeFormTitle: String {
        let title = "Experimentellen Modus vorbereiten"
        return dynamicTypeSize.isAccessibilitySize ? GermanWordBreaks.applied(to: title) : title
    }

    @ViewBuilder
    var modePanel: some View {
        if appStore.session.operatingMode == .evidenceSafe {
            VStack(alignment: .leading, spacing: Space.xs) {
                StatusMark("Standardmodus", kind: .secured, prominent: true)
                    .accessibilityFocused($spokenTarget, equals: .mode)
                Text("Die App zeigt nur direkte Messwerte.")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(modeFormTitle, isExpanded: $experimentalFormIsOpen) {
                HypothesisBlock(title: "Nur für protokollierte Forschung") {
                    Text("Die App zeigt zusätzlich regelbasierte Hypothesen. Sie sind nicht validiert.")
                        .font(Typeface.callout)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    protocolForm(action: "Experimentellen Modus aktivieren")
                }
            }
            .disclosureGroupStyle(DisclosureStyle())
            .accessibilityIdentifier("setup.experimentalActivation")
        } else {
            experimentalMode
        }
    }

    private var experimentalMode: some View {
        let problem = appStore.session.experimentalProblemDE()
        return HypothesisBlock(title: "Experimenteller Modus") {
            HyphenatedText("Hypothesen sind nicht validiert. Sie entscheiden nicht über den Aufnahmestart und ersetzen keine menschliche Kodierung.")
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let problem {
                StatusMark(problem, kind: .attention)
                    .accessibilityFocused($spokenTarget, equals: .mode)
            }
            if let reference = appStore.session.experimentalProtocol {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Protokoll \(reference.protocolIdentifier), Aufsicht: \(reference.oversightReference)")
                    Text(reference.validityDE())
                }
                .font(Typeface.callout)
                .foregroundStyle(Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if problem != nil {
                protocolForm(action: "Protokoll erneuern")
            }
            Button(action: returnToStandardMode) { HyphenatedText("Zum Standardmodus zurückkehren") }
                .buttonStyle(ActionButtonStyle(kind: .secondary))
                .disabled(appStore.settingsBlockerDE != nil)
                .accessibilityIdentifier("setup.mode.evidenceSafe")
            if let blocker = appStore.settingsBlockerDE {
                StatusMark(blocker, kind: .attention)
            }
        }
    }

    @ViewBuilder
    private func protocolForm(action: String) -> some View {
        @Bindable var interface = interface
        let isLocked = appStore.settingsBlockerDE != nil
        let missing = interface.researchProtocol.missing(in: appStore.session)
        VStack(alignment: .leading, spacing: Space.l) {
            FieldPair {
                FormField("Protokoll-ID") {
                    identifierField("Protokoll-ID", text: $interface.researchProtocol.identifier,
                                    focus: .protocolID, id: "setup.experimental.protocol")
                        .submitLabel(.next)
                }
            } trailing: {
                FormField("Aufsicht oder Kontakt") {
                    identifierField("Aufsicht oder Kontakt", text: $interface.researchProtocol.oversight,
                                    focus: .oversight, id: "setup.experimental.oversight", mono: false)
                        .submitLabel(.done)
                }
            }
            FormField("Protokoll gültig bis") {
                GermanDatePicker(title: "Protokoll gültig bis", date: $interface.researchProtocol.expiresAt)
            }
            Toggle("Ich bestätige die sichtbare Kennzeichnung als nicht validiertes Experiment.", isOn: $interface.researchProtocol.isAcknowledged)
                .toggleStyle(CheckboxStyle())
                .accessibilityIdentifier("setup.experimental.acknowledged")
            if !missing.isEmpty {
                HyphenatedText("Es fehlt: \(missing.map(\.titleDE).joined(separator: ", ")).")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: activateExperimentalMode) { HyphenatedText(action) }
                .buttonStyle(ActionButtonStyle(kind: .secondary))
                .disabled(isLocked || !missing.isEmpty)
                .accessibilityIdentifier("setup.mode.experimental")
        }
        .padding(.top, Space.s)
        .disabled(isLocked)
    }
}
