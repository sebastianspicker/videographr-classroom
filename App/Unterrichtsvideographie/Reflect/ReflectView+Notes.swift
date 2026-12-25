import SessionCore
import SwiftUI

// MARK: - Composer

extension ReflectView {
    var composer: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            question
            if let reason = composerBlocker {
                reason
                storedDraft
            } else {
                if let editedNote { editingNotice(editedNote) }
                noteField
                rangeFields
                authorField
                saveControls
            }
        }
        .onChange(of: annotationFocus) { _, _ in finishEnteringTimes() }
        // Typed times belong to the range of the question they were typed for.
        .onChange(of: interface.focusedPrompt) { _, _ in clearTypedTimes() }
        .onChange(of: interface.annotationAuthor) { _, _ in composerNotice = nil }
    }

    // MARK: Question

    private var question: some View {
        let prompt = interface.focusedPrompt
        let isRegular = sizeClass == .regular && !isAccessibilitySize
        return VStack(alignment: .leading, spacing: Space.s) {
            if isRegular {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    Text(prompt.nameDE)
                        .font(Typeface.section)
                        .foregroundStyle(Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    questionMenu
                }
            } else {
                MenuField(
                    title: "Frage",
                    selection: focusedPromptBinding,
                    options: ReflectionPromptID.allCases.map { ($0, "\($0.number) von 4, \($0.nameDE)") },
                    accessibilityID: "reflect.promptPicker"
                )
            }
            Text(isRegular ? "Frage \(prompt.number) von 4. \(prompt.promptDE)" : prompt.promptDE)
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(prompt.visionFacetDE)
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var questionMenu: some View {
        Menu {
            Picker("Frage", selection: focusedPromptBinding) {
                ForEach(ReflectionPromptID.allCases) { Text("\($0.number) \($0.nameDE)").tag($0) }
            }
        } label: {
            Text("Frage wählen")
                .font(Typeface.heading)
                .foregroundStyle(Ink.human)
                .fixedSize()
                .frame(minHeight: Space.target)
                .contentShape(Rectangle())
        }
        .accessibilityValue(interface.focusedPrompt.nameDE)
        .accessibilityIdentifier("reflect.promptPicker")
    }

    private var focusedPromptBinding: Binding<ReflectionPromptID> {
        Binding(get: { interface.focusedPrompt }, set: { interface.focusedPrompt = $0 })
    }

    // MARK: Blocked

    /// Why nothing can be written right now, with the way out, or nil.
    private var composerBlocker: AnyView? {
        if !mayReflect {
            return AnyView(
                missingPurpose("Ohne sie lassen sich keine Notizen anlegen oder ändern. Gesicherte Notizen bleiben lesbar und können gelöscht werden.", kind: .primary)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("reflect.composerBlocked")
            )
        }
        if !hasPlayableSelectedMedia, !isCheckingMedia {
            return AnyView(
                StatusMark("Ohne Videodatei lassen sich keine neuen Notizen anlegen", kind: .attention)
                    .accessibilityIdentifier("reflect.composerBlocked")
            )
        }
        return nil
    }

    /// Text that was typed before writing was blocked stays readable and can be removed.
    @ViewBuilder
    private var storedDraft: some View {
        if !composerText.isEmpty || editedNote != nil {
            VStack(alignment: .leading, spacing: Space.xs) {
                FieldLabel(editedNote == nil ? "Noch nicht als Notiz gesichert" : "Noch nicht gesicherte Änderung")
                Text(composerText)
                    .font(Typeface.body)
                    .foregroundStyle(Ink.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if editedNote == nil {
                    Button("Entwurf löschen…", role: .destructive) { draftPendingDiscard = true }
                        .buttonStyle(ActionButtonStyle(kind: .destructive))
                        .accessibilityIdentifier("reflect.discardDraft")
                        .padding(.top, Space.s)
                } else {
                    cancelEditingButton(fullWidth: false).padding(.top, Space.s)
                }
            }
            .modifier(discardQuestion)
        }
    }

    private var discardQuestion: DiscardQuestion {
        DiscardQuestion(isPresented: $draftPendingDiscard, discard: discardDraft)
    }

    /// Answers of a session without a video. They are part of the package, so they stay visible and
    /// can be removed; writing starts with a video.
    @ViewBuilder
    var textsWithoutVideo: some View {
        let prompts = ReflectionPromptID.allCases.filter { !appStore.session.reflection[$0].isEmpty }
        if !prompts.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Texte ohne Video")
                    .font(Typeface.heading)
                    .foregroundStyle(Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, Space.s)
                ForEach(prompts) { prompt in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        FieldLabel("Frage \(prompt.number), \(prompt.nameDE)")
                        Text(appStore.session.reflection[prompt])
                            .font(Typeface.body)
                            .foregroundStyle(Ink.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Löschen…", role: .destructive) {
                            interface.focusedPrompt = prompt
                            draftPendingDiscard = true
                        }
                        .buttonStyle(ActionButtonStyle(kind: .quiet))
                        .accessibilityLabel("Text zu Frage \(prompt.number) löschen")
                    }
                    .padding(.vertical, Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rule() }
                }
            }
            .modifier(discardQuestion)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reflect.textsWithoutVideo")
        }
    }

    private func cancelEditingButton(fullWidth: Bool) -> some View {
        Button("Abbrechen") {
            endEditing()
            annotationFocus = nil
        }
        .buttonStyle(ActionButtonStyle(kind: .secondary, fullWidth: fullWidth))
        .accessibilityLabel("Änderung abbrechen")
        .accessibilityIdentifier("reflect.annotationCancel")
    }

    // MARK: Fields

    private func editingNotice(_ note: EvidenceAnnotation) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            StatusMark("\(note.referenceDE()) wird geändert", kind: .open)
            if note.promptIdentifier != interface.focusedPrompt.rawValue {
                paragraph("Beim Sichern gehört sie dann zu Frage \(interface.focusedPrompt.number), \(interface.focusedPrompt.nameDE).")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reflect.editingNote")
    }

    private var noteField: some View {
        FormField("Beobachtung") {
            TextField("Was ist zu sehen oder zu hören?", text: composerBinding, axis: .vertical)
                .lineLimit(4...10)
                .fieldInput()
                .focused($annotationFocus, equals: .note)
                .accessibilityLabel("Beobachtung")
                .accessibilityIdentifier("reflect.\(interface.focusedPrompt.rawValue)")
        }
    }

    private var rangeFields: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            let layout = isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.l))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Space.m))
            layout {
                NoteTimeField(
                    label: "Von", typed: typedStart, shown: { interval.startMilliseconds }, focus: $annotationFocus, field: .start,
                    onType: { enterTimes(start: $0, end: typedEnd) }, onSubmit: { annotationFocus = .end }
                )
                NoteTimeField(
                    label: "Bis", typed: typedEnd,
                    shown: { isWholeVideo ? selectedAsset?.durationMilliseconds ?? 0 : interval.endMilliseconds },
                    focus: $annotationFocus, field: .end,
                    onType: { enterTimes(start: typedStart, end: $0) }, onSubmit: { annotationFocus = nil }
                )
            }
            .disabled(isWholeVideo)
            Toggle("Ganzes Video", isOn: Binding(get: { isWholeVideo }, set: { setWholeVideo($0) }))
                .toggleStyle(CheckboxStyle())
                .accessibilityIdentifier("reflect.wholeVideo")
        }
    }

    private var isWholeVideo: Bool { interface.annotationSelection == .wholeMedia }

    private var authorField: some View {
        FormField("Pseudonym") {
            TextField("Zum Beispiel LK-07", text: Binding(
                get: { interface.annotationAuthor }, set: { interface.annotationAuthor = $0 }
            ))
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit { annotationFocus = nil }
            .fieldInput(mono: true)
            .focused($annotationFocus, equals: .author)
            .accessibilityLabel("Pseudonym")
            .accessibilityIdentifier("reflect.annotationAuthor")
        }
    }

    private var saveControls: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let composerNotice {
                StatusMark(composerNotice.text, kind: composerNotice.kind)
                    .accessibilityIdentifier("reflect.annotationSaveState")
            }
            Button(saveTitle) { saveNote() }
                .buttonStyle(ActionButtonStyle(kind: .primary, fullWidth: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isSavingAnnotation)
                .accessibilityIdentifier("reflect.annotationSave")
            if editedNote != nil { cancelEditingButton(fullWidth: true) }
            persistence
        }
    }

    private var saveTitle: String {
        if isSavingAnnotation { return "Wird gesichert …" }
        return editedNote == nil ? "Notiz sichern" : "Änderung sichern"
    }

    /// Only while there is something to say: typed text is stored as a draft on its own.
    @ViewBuilder
    private var persistence: some View {
        if case .failed = appStore.saveState {
            SaveStateMark(state: appStore.saveState).accessibilityIdentifier("reflect.persistenceState")
        } else if editedNote == nil, !composerText.isEmpty {
            Text(appStore.saveState == .saved ? "Entwurf auf diesem Gerät gesichert" : "Entwurf wird gesichert …")
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
                .accessibilityIdentifier("reflect.persistenceState")
        }
    }
}

private struct DiscardQuestion: ViewModifier {
    @Binding var isPresented: Bool
    let discard: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("Text löschen?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Löschen", role: .destructive, action: discard)
        } message: {
            Text("Der angefangene Text wird gelöscht. Das lässt sich nicht rückgängig machen.")
        }
    }
}

/// Shows the time that will be stored and takes a typed one. Only this field follows the clock.
private struct NoteTimeField: View {
    let label: String
    let typed: String?
    let shown: () -> Int64
    let focus: FocusState<ReflectionAnnotationField?>.Binding
    let field: ReflectionAnnotationField
    let onType: (String) -> Void
    let onSubmit: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let text = typed ?? reflectionTimecode(shown())
        FormField(label) {
            TextField("00:00", text: Binding(get: { text }, set: { if $0 != text { onType($0) } }))
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(field == .start ? .next : .done)
                .onSubmit(onSubmit)
                .focused(focus, equals: field)
                .fieldInput(mono: true)
                .opacity(isEnabled ? 1 : 0.6)
                .accessibilityLabel("\(label), Minuten und Sekunden")
                .accessibilityIdentifier(field == .start ? "reflect.annotationStart" : "reflect.annotationEnd")
        }
    }
}

// MARK: - Stored notes

extension ReflectView {
    @ViewBuilder
    var noteList: some View {
        if let selectedAsset {
            let prompt = interface.focusedPrompt
            let notes = appStore.session.notes(for: prompt, mediaAssetID: selectedAsset.id)
            VStack(alignment: .leading, spacing: 0) {
                Text("Stellen zu dieser Frage")
                    .font(Typeface.label)
                    .foregroundStyle(Ink.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, Space.s)
                Rule()
                if notes.isEmpty {
                    paragraph("Noch keine Notiz zu dieser Frage.").padding(.vertical, Space.m)
                }
                ForEach(notes) { noteRow($0) }
                if let elsewhere = appStore.session.notesOnOtherMediaDE(for: prompt, mediaAssetID: selectedAsset.id) {
                    paragraph(elsewhere)
                        .padding(.top, Space.m)
                        .accessibilityIdentifier("reflect.notesElsewhere")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reflect.notes")
        }
    }

    private func noteRow(_ note: EvidenceAnnotation) -> some View {
        let isSelected = selectedNoteID == note.id
        let isEdited = interface.editedNoteID == note.id
        return HStack(alignment: .top, spacing: Space.s) {
            Button { openNote(note.id) } label: { noteLabel(note) }
                .buttonStyle(.plain)
                .accessibilityLabel("\(note.referenceDE()), \(note.note), \(note.authorPseudonym)")
                .accessibilityHint(hasPlayableSelectedMedia ? "Springt zu dieser Stelle" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            if !isEdited { noteMenu(note) }
        }
        .padding(.leading, isSelected ? Space.s : 0)
        .background(isSelected || isEdited ? Ink.surface : Color.clear)
        .overlay(alignment: .bottom) { Rule() }
        .id(note.id)
    }

    private func noteLabel(_ note: EvidenceAnnotation) -> some View {
        // Beside the text on iPad, above it where the row is narrow.
        let layout = sizeClass == .regular && !isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.m))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs))
        return layout {
            Text(note.timeTextDE)
                .font(note.coversWholeMedia ? Typeface.callout : Typeface.value)
                .foregroundStyle(Ink.human)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: sizeClass == .regular && !isAccessibilitySize ? 116 : nil, alignment: .leading)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(note.note)
                    .font(Typeface.body)
                    .foregroundStyle(Ink.primary)
                Text(note.authorPseudonym)
                    .font(Typeface.valueSmall)
                    .foregroundStyle(Ink.tertiary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, minHeight: Space.target, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func noteMenu(_ note: EvidenceAnnotation) -> some View {
        Menu {
            if mayReflect, hasPlayableSelectedMedia, editedNote == nil {
                Button { edit(note) } label: { Label("Ändern", systemImage: "pencil") }
                    .accessibilityLabel("\(note.referenceDE()) ändern")
            }
            Button(role: .destructive) { delete(note) } label: { Label("Löschen", systemImage: "trash") }
                .accessibilityLabel("\(note.referenceDE()) löschen")
        } label: {
            Image(systemName: "ellipsis")
                .font(Typeface.heading)
                .foregroundStyle(Ink.human)
                .frame(width: Space.target, height: Space.target)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(note.referenceDE()) ändern oder löschen")
        .accessibilityIdentifier("reflect.noteActions")
    }

    // MARK: Undo

    @ViewBuilder
    var undoBar: some View {
        if let last = interface.removedNotes.last {
            let count = interface.removedNotes.count
            let layout = isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.m))
            let one = isAccessibilitySize ? "Notiz gelöscht" : "\(last.annotation.referenceDE()) gelöscht"
            layout {
                StatusMark(count == 1 ? one : "\(count) Notizen gelöscht", kind: .neutral)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Rückgängig") { undoDeletion() }
                    .buttonStyle(ActionButtonStyle(kind: .quiet))
                    .fixedSize()
                    .accessibilityLabel("Löschen rückgängig machen")
                    .accessibilityIdentifier("reflect.undoDelete")
            }
            .padding(.horizontal, pageGutter)
            .padding(.vertical, Space.xs)
            .frame(maxWidth: Space.pageMaximum)
            .frame(maxWidth: .infinity)
            .background(Ink.surface)
            .overlay(alignment: .top) { Rule() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reflect.undo")
            .task(id: count) {
                // With VoiceOver, finding the button takes longer; it then stays until it is used.
                guard !voiceOverIsOn else { return }
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { interface.removedNotes = [] }
            }
        }
    }
}
