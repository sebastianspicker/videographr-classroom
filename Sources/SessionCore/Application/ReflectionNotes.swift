import Foundation

/// A deleted note with everything needed to bring it back unchanged.
public struct RemovedNote: Equatable, Sendable {
    public let annotation: EvidenceAnnotation
    let index: Int
    let clearedAnswer: Bool
}

public extension CaptureSession {
    /// Videos to reflect on. The record of a take exists before its file was checked; until the take is
    /// closed there is nothing to play, and its file is neither missing nor damaged.
    var reviewableMedia: [SessionMediaAsset] {
        let open = Set(takeManifests.filter(RecordingStateMachine.isFinalizable).compactMap(\.mediaAssetID))
        return mediaAssets.filter { !open.contains($0.id) }
    }

    /// Notes on one question and recording in the order of the video; notes on the whole video first.
    func notes(for prompt: ReflectionPromptID, mediaAssetID: UUID) -> [EvidenceAnnotation] {
        evidenceAnnotations
            .filter { $0.mediaAssetID == mediaAssetID && $0.promptIdentifier == prompt.rawValue }
            .sorted {
                ($0.startMilliseconds, $0.endMilliseconds, $0.id.uuidString)
                    < ($1.startMilliseconds, $1.endMilliseconds, $1.id.uuidString)
            }
    }

    /// Text to continue writing. What was typed last is stored with the session, so it survives the
    /// end of the app; once it has become a note it is not offered as a draft again.
    func openNoteText(for prompt: ReflectionPromptID) -> String {
        let text = reflection[prompt]
        return hasNote(repeating: text, for: prompt) ? "" : text
    }

    /// Deletes a note. The answer field may hold a copy of its text and would still be shared with the
    /// session, so the copy goes too unless another note says the same.
    @discardableResult
    mutating func removeNote(id: EvidenceAnnotation.ID) -> RemovedNote? {
        guard let index = evidenceAnnotations.firstIndex(where: { $0.id == id }) else { return nil }
        let annotation = evidenceAnnotations.remove(at: index)
        var clearedAnswer = false
        if let prompt = ReflectionPromptID(rawValue: annotation.promptIdentifier),
           reflection[prompt].trimmed == annotation.note.trimmed, !annotation.note.isBlank,
           !hasNote(repeating: annotation.note, for: prompt) {
            reflection[prompt] = ""
            clearedAnswer = true
        }
        return RemovedNote(annotation: annotation, index: index, clearedAnswer: clearedAnswer)
    }

    /// Undoes `removeNote`. Text typed into the answer field in the meantime is kept.
    mutating func restore(_ removed: RemovedNote) {
        guard !evidenceAnnotations.contains(where: { $0.id == removed.annotation.id }) else { return }
        evidenceAnnotations.insert(removed.annotation, at: min(removed.index, evidenceAnnotations.count))
        if removed.clearedAnswer, let prompt = ReflectionPromptID(rawValue: removed.annotation.promptIdentifier),
           reflection[prompt].isBlank {
            reflection[prompt] = removed.annotation.note
        }
    }

    /// Keeps the answers in step with a changed note. An answer that only repeated the old text would
    /// otherwise still be shared with the wording the person just corrected.
    mutating func updateAnswer(afterChanging old: EvidenceAnnotation, to new: EvidenceAnnotation) {
        if let prompt = ReflectionPromptID(rawValue: old.promptIdentifier), !old.note.isBlank,
           reflection[prompt].trimmed == old.note.trimmed, !hasNote(repeating: old.note, for: prompt) {
            reflection[prompt] = new.promptIdentifier == old.promptIdentifier ? new.note : ""
        }
        if let prompt = ReflectionPromptID(rawValue: new.promptIdentifier), reflection[prompt].isBlank {
            reflection[prompt] = new.note
        }
    }

    private func hasNote(repeating text: String, for prompt: ReflectionPromptID) -> Bool {
        !text.isBlank && evidenceAnnotations.contains {
            $0.promptIdentifier == prompt.rawValue && $0.note.trimmed == text.trimmed
        }
    }
}
