import ExperimentalResearch
import SessionCore
import SwiftUI

extension SetupView {
    var lessonFields: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            textField("Titel", text: sessionBinding(\.title), focus: .title, id: "setup.title", isRequired: true)
                .id(SetupChecklist.Target.title)
            FieldPair {
                FormField("Zweck") {
                    MenuField(
                        title: "Zweck der Sitzung",
                        selection: sessionBinding(\.purpose),
                        options: CapturePurpose.allCases.map { ($0, $0.titleDE) }
                    )
                }
            } trailing: {
                plannedDuration.id(SetupChecklist.Target.duration)
            }
            FieldPair {
                textField("Fach", text: contextBinding(\.subject), focus: .subject, id: "setup.subject", isRequired: true)
                    .id(SetupChecklist.Target.subject)
            } trailing: {
                textField("Klassenstufe", text: contextBinding(\.gradeLevel), focus: .grade)
            }
            textField(
                "Stundenziel", text: contextBinding(\.lessonGoal), focus: .goal, id: "setup.lessonGoal",
                multiline: true, isRequired: true
            )
            .id(SetupChecklist.Target.lessonGoal)
        }
    }

    var furtherDetails: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            textField("Standort", text: contextBinding(\.schoolOrSite), focus: .site)
            textField("Notizen zum Kontext", text: contextBinding(\.notes), focus: .contextNotes, multiline: true)
            recordingPerson
            FormField("Analysefokus", hint: "Planungsangabe. Wirkt nur auf experimentelle Hypothesen.") {
                MenuField(
                    title: "Analysefokus",
                    selection: sessionBinding(\.analysisIntent),
                    options: AnalysisIntent.allCases.map { ($0, $0.titleDE) }
                )
            }
            teachingSituation
            retention
        }
        .padding(.top, Space.s)
    }

    /// Asked here because a recording that starts without open points asks for nothing else.
    @ViewBuilder
    private var recordingPerson: some View {
        if nextStep == .record {
            @Bindable var interface = interface
            FormField("Pseudonym der aufnehmenden Person", hint: "Freiwillig, kein Klarname. Steht im Protokoll der Aufnahme.") {
                TextField("Zum Beispiel: R-01", text: $interface.operatorPseudonym)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Pseudonym der aufnehmenden Person")
                    .fieldInput(mono: true)
                    .focused($focusedField, equals: .operatorPseudonym)
                    .submitLabel(.done)
                    .accessibilityIdentifier("setup.operatorPseudonym")
            }
        }
    }

    private var plannedDuration: some View {
        let planned = appStore.session.plannedDurationMinutes
        // A session holds one take, so afterwards the free space says nothing about it.
        let storage = nextStep != .record ? nil : freeRecordingMinutes.map {
            PlannedDuration.storageDE(remainingMinutes: $0, plannedMinutes: planned)
        }
        return VStack(alignment: .leading, spacing: 6) {
            FormField("Geplante Dauer", hint: storage?.isEnough == true ? storage?.textDE : nil) {
                DurationField(minutes: planned) { minutes in
                    appStore.edit { $0.plannedDurationMinutes = minutes }
                }
                .accessibilityFocused($spokenTarget, equals: .duration)
            }
            if let storage, !storage.isEnough {
                StatusMark(storage.textDE, kind: .attention)
            }
        }
    }

    private var teachingSituation: some View {
        FormField(
            "Unterrichtssituation",
            hint: "Ihre Planungsvorlage. Sie wird nicht automatisch erkannt und entscheidet nicht über den Aufnahmestart."
        ) {
            MenuField(
                title: "Unterrichtssituation",
                selection: sessionBinding(\.teachingSituation),
                options: TeachingSituationID.allCases.map { situation in
                    let preset = TeachingSituationCatalogue.preset(for: situation)
                    return (situation, "\(TeachingSituationCatalogue.family(for: situation)): \(preset.titleDE)")
                }
            )
            Text(TeachingSituationCatalogue.preset(for: appStore.session.teachingSituation).captureGuidanceDE)
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var retention: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Aufbewahrung")
                .font(Typeface.heading)
                .accessibilityAddTraits(.isHeader)
            Text("Dokumentierte Vorgaben. Die App löscht nichts automatisch.")
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Space.s)
        Toggle(isOn: Binding(
            get: { appStore.session.retentionPolicy.retainUntil != nil },
            set: { enabled in
                appStore.edit { $0.retentionPolicy.retainUntil = enabled ? Date() : nil }
            }
        )) {
            HyphenatedText("Aufbewahrungsdatum festhalten")
        }
        .toggleStyle(CheckboxStyle())
        if let retainedDate = appStore.session.retentionPolicy.retainUntil {
            FormField("Aufbewahren bis") {
                GermanDatePicker(title: "Aufbewahren bis", date: Binding(
                    get: { appStore.session.retentionPolicy.retainUntil ?? retainedDate },
                    set: { value in appStore.edit { $0.retentionPolicy.retainUntil = value } }
                ))
            }
        }
        textField(
            "Vorgehen nach Ablauf", prompt: "z. B. Löschung durch die Projektleitung",
            text: retentionAction, focus: .retentionAction, multiline: true
        )
    }

    /// The stored default is a code, not a sentence somebody wrote; it reads as an empty field.
    private var retentionAction: Binding<String> {
        let unset = RetentionPolicy().actionAfterExpiry
        return Binding(
            get: {
                let action = appStore.session.retentionPolicy.actionAfterExpiry
                return action == unset ? "" : action
            },
            set: { value in appStore.edit { $0.retentionPolicy.actionAfterExpiry = value.isEmpty ? unset : value } }
        )
    }

    /// `isRequired` marks an empty field before anyone tries to continue.
    private func textField(
        _ label: String, prompt: String? = nil, text: Binding<String>, focus: Field, id: String? = nil,
        multiline: Bool = false, isRequired: Bool = false
    ) -> some View {
        let isMissing = isRequired && text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return FormField(label, hint: isMissing ? "Nötig für die Aufnahme" : nil) {
            Group {
                if multiline {
                    TextField(prompt ?? "", text: text, axis: .vertical).lineLimit(2...6)
                } else {
                    TextField(prompt ?? "", text: text)
                }
            }
            .accessibilityLabel(label)
            .fieldInput()
            .focused($focusedField, equals: focus)
            .submitLabel(multiline ? .done : .next)
            .modifier(OptionalIdentifier(id))
        }
    }
}

/// Planned minutes with two buttons in one field. VoiceOver gets it as an ordinary stepper.
private struct DurationField: View {
    let minutes: Int
    let change: (Int) -> Void

    var body: some View {
        let longer = PlannedDuration.longer(than: minutes), shorter = PlannedDuration.shorter(than: minutes)
        HStack(spacing: 0) {
            Text(PlannedDuration.textDE(minutes))
                .font(Typeface.body.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
            Spacer(minLength: Space.s)
            button("minus", shorter)
            button("plus", longer)
        }
        .foregroundStyle(Ink.primary)
        .padding(.leading, Space.m)
        .frame(maxWidth: .infinity, minHeight: Space.target)
        .overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Ink.outline, lineWidth: 1) }
        .accessibilityRepresentation {
            Stepper(
                "Geplante Dauer",
                onIncrement: longer.map { value in { change(value) } },
                onDecrement: shorter.map { value in { change(value) } }
            )
            .accessibilityValue(PlannedDuration.textDE(minutes))
            .accessibilityHint("Planungswert, die Aufnahme endet nicht von selbst.")
            .accessibilityIdentifier("setup.plannedDuration")
        }
    }

    private func button(_ symbol: String, _ target: Int?) -> some View {
        Button { target.map(change) } label: {
            Image(systemName: symbol)
                .font(Typeface.heading)
                .foregroundStyle(target == nil ? Ink.tertiary : Ink.human)
                .padding(.horizontal, Space.xs)
                .frame(minWidth: Space.target, minHeight: Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(target == nil)
    }
}

/// A date below its own label, so that it has room at large text sizes. It accepts any date: a
/// range would show an expired one as today without having changed it.
struct GermanDatePicker: View {
    let title: String
    @Binding var date: Date

    var body: some View {
        DatePicker(title, selection: $date, displayedComponents: .date)
            .labelsHidden()
            .environment(\.locale, Locale(identifier: "de_DE"))
            .frame(minHeight: Space.target, alignment: .leading)
    }
}
