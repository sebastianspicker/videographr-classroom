import Foundation
import Observation
import SessionCore

/// What the operator chose or typed but has not saved yet. It lives outside the views because the
/// view tree is removed while the app is locked and rebuilt on every change of area.
/// Kept in memory only.
@MainActor
@Observable
final class InterfaceState {
    var destination: Destination
    private(set) var sessionID: UUID?

    // Sitzung
    var consent = ConsentForm(session: CaptureSession())
    var researchProtocol = ResearchProtocolForm(session: CaptureSession())
    /// Entries of the other sessions opened since the app started, so that a look at another session
    /// loses nothing that was typed.
    private var setAside: [UUID: (consent: ConsentForm, researchProtocol: ResearchProtocolForm)] = [:]

    // Aufnahme
    var operatorPseudonym = ""
    var overrideIsAccepted = false
    var overrideReason = ""

    // Reflexion
    var selectedAssetID: UUID?
    var focusedPrompt: ReflectionPromptID = .lessonGoals {
        didSet {
            guard editedNoteID == nil else { return }
            draftSelections.turn(from: oldValue, to: focusedPrompt, oldHasText: !(noteDrafts[oldValue] ?? "").isEmpty)
        }
    }
    var annotationAuthor = ""
    private var draftSelections = DraftSelections()
    private var editedSelection: AnnotationSelection = .followsPlayhead
    var playbackMilliseconds: Int64 = 0
    /// Unsaved text per question. The session stores it as well while it is being typed.
    var noteDrafts: [ReflectionPromptID: String] = [:]
    /// Set while an existing note is being changed instead of a new one written.
    var editedNoteID: EvidenceAnnotation.ID?
    /// Text of that note while it is being changed. The draft of a new note stays in `noteDrafts`.
    var editedNoteText = ""
    /// Range of the note being changed, otherwise of the draft for the chosen question.
    var annotationSelection: AnnotationSelection {
        get { editedNoteID == nil ? draftSelections[focusedPrompt] : editedSelection }
        set {
            if editedNoteID == nil { draftSelections[focusedPrompt] = newValue } else { editedSelection = newValue }
        }
    }
    var hasDraft: Bool { noteDrafts.values.contains { !$0.isEmpty } }
    /// Deleted notes that can still be brought back, the latest last.
    var removedNotes: [RemovedNote] = []
    /// Checking an interrupted take can take minutes and goes on when the area changes.
    var isDecidingTake = false
    var takeDecisionMessage: String?

    // Referenz
    var openTopicID: String?

    init(destination: Destination = .setup) {
        self.destination = destination
    }

    /// Starts over for another session. Pseudonyms of the operator and author stay, because the
    /// same person usually continues.
    func adopt(_ session: CaptureSession) {
        guard sessionID != session.id else { return }
        if let sessionID { setAside[sessionID] = (consent, researchProtocol) }
        sessionID = session.id
        let typed = setAside.removeValue(forKey: session.id)
        consent = typed?.consent ?? ConsentForm(session: session)
        researchProtocol = typed?.researchProtocol ?? ResearchProtocolForm(session: session)
        clearOverride()
        selectedAssetID = nil
        editedNoteID = nil
        draftSelections = DraftSelections()
        focusedPrompt = .lessonGoals
        playbackMilliseconds = 0
        removedNotes = []
        takeDecisionMessage = nil
        noteDrafts = ReflectionPromptID.allCases.reduce(into: [:]) { $0[$1] = session.openNoteText(for: $1) }
    }

    func clearOverride() {
        overrideIsAccepted = false
        overrideReason = ""
    }

    func selectAsset(_ id: UUID?) {
        guard selectedAssetID != id else { return }
        selectedAssetID = id
        editedNoteID = nil
        draftSelections = DraftSelections()
        playbackMilliseconds = 0
    }
}
