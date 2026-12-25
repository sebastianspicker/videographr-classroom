import SessionCore
import SwiftUI

extension ReflectView {
    func refreshMediaAvailability() async {
        let sessionID = appStore.session.id
        let assets = appStore.session.reviewableMedia
        isCheckingMedia = true
        var resolved: [UUID: URL] = [:]
        for asset in assets {
            if let url = await appStore.resolvedMediaURL(for: asset, sessionID: sessionID) {
                resolved[asset.id] = url
            }
            guard !Task.isCancelled else { return }
        }
        guard !Task.isCancelled, appStore.session.id == sessionID else { return }
        mediaAvailability = resolved
        isCheckingMedia = false
        if !assets.contains(where: { $0.id == interface.selectedAssetID }) {
            interface.selectAsset(assets.first?.id)
        }
    }

    func openSelectedMedia() async {
        let position = interface.playbackMilliseconds
        playback.configure(url: selectedMediaURL)
        guard position > 0, playback.positionMilliseconds == 0 else { return }
        isRestoringPosition = true
        await playback.restore(to: position, durationMilliseconds: selectedAsset?.durationMilliseconds)
        isRestoringPosition = false
    }

    func rememberPosition() {
        guard playback.player != nil, playback.mediaURL == selectedMediaURL, !isRestoringPosition else { return }
        interface.playbackMilliseconds = playback.positionMilliseconds
    }

    func leave() {
        gaussianLaunchID = nil
        rememberPosition()
        // A covering sheet must not invalidate its own frozen player identity.
        if !isReflectionSelected() {
            gaussianRequest = nil
            playback.stop()
        } else if gaussianRequest == nil { playback.stop() }
    }

    /// Shows a finished import at once, unless that would pull the video away from unsaved work.
    func importEnded(_ mediaImport: AppStore.MediaImport) {
        guard !mediaImport.isCancelling else { return announce("Import abgebrochen") }
        guard mediaImport.sessionID == appStore.session.id, appStore.lastStoreError == nil else {
            if let error = appStore.lastStoreError { announce(error) }
            return
        }
        announce("Video importiert")
        if !interface.hasDraft, interface.editedNoteID == nil, let imported = appStore.session.reviewableMedia.last {
            selectedNoteID = nil
            interface.selectAsset(imported.id)
        }
    }

    func seek(to milliseconds: Int64) {
        playback.seek(to: milliseconds, durationMilliseconds: selectedAsset?.durationMilliseconds)
    }

    func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: Range of the note

    var interval: AnnotationSelection.Interval {
        interface.annotationSelection.resolved(
            playhead: playback.positionMilliseconds,
            durationMilliseconds: selectedAsset?.durationMilliseconds ?? 0
        )
    }

    func showVideo(_ id: UUID?) {
        selectedNoteID = nil
        clearTypedTimes()
        interface.selectAsset(id)
    }

    func clearTypedTimes() {
        typedTimesFit = false
        typedStart = nil
        typedEnd = nil
        composerNotice = nil
    }

    func setStart() {
        clearTypedTimes()
        interface.annotationSelection.setStart(at: playback.positionMilliseconds)
        announce("Beginn \(reflectionTimecode(playback.positionMilliseconds))")
    }

    func setEnd() {
        clearTypedTimes()
        interface.annotationSelection.setEnd(at: playback.positionMilliseconds)
        announce("Von \(reflectionTimecode(interval.startMilliseconds)) bis \(reflectionTimecode(interval.endMilliseconds))")
    }

    func setWholeVideo(_ isWhole: Bool) {
        clearTypedTimes()
        interface.annotationSelection = isWhole ? .wholeMedia : .followsPlayhead
        if !isWhole, !composerText.isEmpty { interface.annotationSelection.startWriting(at: playback.positionMilliseconds) }
    }

    /// Typed times count as soon as they fit; until then the field keeps the text and saving refuses it.
    func enterTimes(start: String?, end: String?) {
        composerNotice = nil
        typedTimesFit = false
        typedStart = start
        typedEnd = end
        guard let duration = selectedAsset?.durationMilliseconds else { return }
        let parsed = [start, end].map { text in text.map { try? ReflectionAnnotationTimecode.parse($0).get() } }
        guard !parsed.contains(where: { $0 == .some(nil) }) else { return }
        typedTimesFit = interface.annotationSelection.enter(
            start: parsed[0] ?? nil, end: parsed[1] ?? nil,
            playhead: playback.positionMilliseconds, durationMilliseconds: duration
        )
        if typedTimesFit {
            // The focused field keeps its text, so that typing on does not rewrite it.
            if annotationFocus != .start { typedStart = nil }
            if annotationFocus != .end { typedEnd = nil }
        }
    }

    /// Once a field is left, it shows the stored range again if the typed time was taken over.
    func finishEnteringTimes() {
        guard typedTimesFit else { return }
        typedStart = nil
        typedEnd = nil
    }

    // MARK: Writing

    var editedNote: EvidenceAnnotation? {
        interface.editedNoteID.flatMap { id in appStore.session.evidenceAnnotations.first { $0.id == id } }
    }

    var composerText: String {
        editedNote == nil ? interface.noteDrafts[interface.focusedPrompt] ?? "" : interface.editedNoteText
    }

    var composerBinding: Binding<String> {
        Binding(get: { composerText }, set: { write($0) })
    }

    private func write(_ text: String) {
        // Writing about people in the video needs the purpose; stored text stays as it is.
        guard mayReflect, text != composerText else { return }
        composerNotice = nil
        if editedNote != nil {
            interface.editedNoteText = text
            return
        }
        let prompt = interface.focusedPrompt
        interface.noteDrafts[prompt] = text
        appStore.edit { $0.reflection[prompt] = text }
        if text.isEmpty {
            if case .moment = interface.annotationSelection { interface.annotationSelection = .followsPlayhead }
        } else {
            interface.annotationSelection.startWriting(at: playback.positionMilliseconds)
        }
    }

    func discardDraft() {
        let prompt = interface.focusedPrompt
        interface.noteDrafts[prompt] = ""
        interface.annotationSelection = .followsPlayhead
        appStore.edit { $0.reflection[prompt] = "" }
        announce("Text gelöscht")
    }

    /// The single write path for notes; see `ReflectionAnnotationAdmission`.
    func saveNote() {
        guard !isSavingAnnotation, let asset = selectedAsset, hasPlayableSelectedMedia else { return }
        let range = interval
        // Typed times that were taken over stand for the exact range behind them.
        func time(_ typed: String?, shown: Int64) -> Result<Int64, ReflectionAnnotationTimecode.ParseError> {
            guard let typed, !typedTimesFit else { return .success(shown) }
            return ReflectionAnnotationTimecode.parse(typed)
        }
        let admission = ReflectionAnnotationAdmission.admit(.init(
            prompt: interface.focusedPrompt,
            mediaAssetID: asset.id,
            authorizesLocalReflection: mayReflect,
            durationMilliseconds: asset.durationMilliseconds,
            author: interface.annotationAuthor,
            note: composerText,
            start: time(typedStart, shown: range.startMilliseconds),
            end: time(typedEnd, shown: range.endMilliseconds)
        ))
        switch admission {
        case .failure(let rejection):
            show(ComposerNotice(text: rejection.messageDE, kind: .fault))
            if let focus = rejection.focus { annotationFocus = focus }
        case .success(let values):
            store(values)
        }
    }

    private func store(_ values: EvidenceAnnotation.Values) {
        var values = values
        let old = editedNote
        if let old {
            values.id = old.id
            values.createdAt = old.createdAt
            values.lockedAt = old.lockedAt
        }
        let note = EvidenceAnnotation(values)
        appStore.saveAnnotation(note)
        if let old {
            appStore.edit { $0.updateAnswer(afterChanging: old, to: note) }
            endEditing()
        } else {
            // The answer keeps its text: it belongs to the package format. Only the draft starts over.
            interface.noteDrafts[interface.focusedPrompt] = ""
            interface.annotationSelection = .followsPlayhead
        }
        clearTypedTimes()
        confirmStorage(of: old == nil ? "Notiz gesichert" : "Änderung gesichert")
    }

    private func confirmStorage(of success: String) {
        let sessionID = appStore.session.id
        isSavingAnnotation = true
        Task { @MainActor in
            let persisted = await appStore.flushPendingChanges()
            isSavingAnnotation = false
            guard appStore.session.id == sessionID else { return }
            show(persisted
                ? ComposerNotice(text: success, kind: .secured)
                : ComposerNotice(text: appStore.lastStoreError ?? "Die Notiz ist noch nicht auf dem Gerät gesichert.", kind: .fault))
        }
    }

    private func show(_ notice: ComposerNotice) {
        composerNotice = notice
        announce(notice.text)
    }

    // MARK: Stored notes

    /// Jumps to the place of a note and marks it in list and timeline.
    func openNote(_ id: EvidenceAnnotation.ID) {
        guard let note = appStore.session.evidenceAnnotations.first(where: { $0.id == id }) else { return }
        // While a note is being changed, its question must not change with a look at another one.
        if editedNote == nil, let prompt = ReflectionPromptID(rawValue: note.promptIdentifier) { interface.focusedPrompt = prompt }
        selectedNoteID = id
        seek(to: note.startMilliseconds)
    }

    func edit(_ note: EvidenceAnnotation) {
        // A second change would drop the text of the first one.
        guard mayReflect, editedNote == nil else { return }
        clearTypedTimes()
        interface.editedNoteID = note.id
        interface.editedNoteText = note.note
        interface.annotationSelection = AnnotationSelection(note)
        if let prompt = ReflectionPromptID(rawValue: note.promptIdentifier) { interface.focusedPrompt = prompt }
        seek(to: note.startMilliseconds)
        annotationFocus = .note
    }

    func endEditing() {
        interface.editedNoteID = nil
        interface.editedNoteText = ""
        clearTypedTimes()
    }

    func delete(_ note: EvidenceAnnotation) {
        guard let removed = appStore.removeAnnotation(id: note.id) else { return }
        if selectedNoteID == note.id { selectedNoteID = nil }
        interface.removedNotes.append(removed)
        announce("\(note.referenceDE()) gelöscht. Rückgängig ist möglich.")
    }

    func undoDeletion() {
        // Latest first, so that every note returns to its old place.
        for removed in interface.removedNotes.reversed() { appStore.restoreAnnotation(removed) }
        selectedNoteID = interface.removedNotes.last?.annotation.id
        interface.removedNotes = []
        announce("Wiederhergestellt")
    }
}
