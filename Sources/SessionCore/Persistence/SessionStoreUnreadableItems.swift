import Foundation

/// Something in the store that cannot be opened: a damaged session file with everything that belongs
/// to it, or a video whose session is gone. It stays until the operator deletes it.
public struct UnreadableStoreItem: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case session, video }

    public let kind: Kind
    /// Identifier of the session or, for a video, the one in its file name.
    public let id: UUID
    public let changedAt: Date?
    public let bytes: Int64
    public let hasVideo: Bool
    /// An imported video does not name its session, so a damaged one may be its owner.
    public let mayBelongToDamagedSession: Bool
}

extension SessionStore {
    /// What one pass over the session files found out about them.
    struct SessionFileJudgement {
        var readable: [CaptureSession] = []
        var damagedIDs: [UUID] = []
        /// False if a file could not be read right now, comes from a newer version of the app or has a
        /// foreign name. It may then own any video, so none counts as ownerless.
        var isComplete = true

        mutating func addFailure(_ error: Error, id: UUID?) {
            if let id, SessionStore.isDamage(error) { damagedIDs.append(id) } else { isComplete = false }
        }
    }

    static func isDamage(_ error: Error) -> Bool {
        if error is DecodingError { return true }
        switch error as? SessionStoreError {
        case .sessionIdentifierMismatch, .recordingFileNameMismatch, .unsafeRecordingRelativePath, .invalidRecordingFileName: return true
        default: return false
        }
    }

    func unreadableItems(_ judgement: SessionFileJudgement) throws -> [UnreadableStoreItem] {
        let owned = Set(judgement.readable.flatMap { session in
            session.mediaAssets.map(\.relativePath) + ["\(session.id.uuidString)\(Self.movieExtension)"]
        })
        var items: [UnreadableStoreItem] = []
        for id in judgement.damagedIDs {
            let ownVideos = try videos(ofDamagedSession: id, excluding: owned)
            items.append(try unreadableItem(
                .session, id: id, main: fileURL(for: id),
                others: [observationJournalURL(for: id), codingSnapshotJournalURL(for: id)] + ownVideos, hasVideo: !ownVideos.isEmpty
            ))
        }
        guard judgement.isComplete else { return items }
        for url in try recordingFiles() {
            guard let id = canonicalRecordingSessionID(for: url.lastPathComponent),
                  !owned.contains(url.lastPathComponent), !judgement.damagedIDs.contains(id),
                  try !isBeingImported(assetID: id), try isRegularFile(url)
            else { continue }
            items.append(try unreadableItem(
                .video, id: id, main: url, others: [], hasVideo: true, mayBelongToDamagedSession: !judgement.damagedIDs.isEmpty
            ))
        }
        return items
    }

    /// Deletes one damaged session with its journals and its recording, or one ownerless video. The
    /// store is judged again first: an item that has become readable, or was never offered, is refused.
    public func deleteUnreadableItem(_ item: UnreadableStoreItem) throws {
        try queue.sync {
            let judgement = try judgeSessionFiles().judgement
            guard try unreadableItems(judgement).contains(where: { $0.kind == item.kind && $0.id == item.id }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let video = try validatedRecordingURL(for: "\(item.id.uuidString)\(Self.movieExtension)")
            switch item.kind {
            case .video:
                try removeOwnFile(video)
            case .session:
                let owned = Set(judgement.readable.flatMap { $0.mediaAssets.map(\.relativePath) })
                let ownVideos = try videos(ofDamagedSession: item.id, excluding: owned)
                // The session file goes first: what a crash leaves behind is then cleaned up at the next
                // launch, or listed as a video without a session.
                try removeOwnFile(fileURL(for: item.id))
                try removeOwnFile(validatedObservationJournalURL(for: item.id))
                try removeOwnFile(validatedCodingSnapshotJournalURL(for: item.id))
                for url in ownVideos { try removeOwnFile(url) }
                observationIDsBySession[item.id] = nil
                codingSnapshotIDsBySession[item.id] = nil
            }
            try validateStoreDirectories()
        }
    }

    /// The recording under the session's own name and its takes that were never attached.
    private func videos(ofDamagedSession id: UUID, excluding owned: Set<String>) throws -> [URL] {
        try recordingFiles().filter { url in
            let name = url.lastPathComponent
            let belongs = name == "\(id.uuidString)\(Self.movieExtension)" || stagedRecordingIdentity(for: name)?.sessionID == id
            return try belongs && !owned.contains(name) && isRegularFile(url)
        }
    }

    private func recordingFiles() throws -> [URL] {
        try validateStoreDirectories()
        let directory = rootDirectory.appendingPathComponent("Recordings", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isBeingImported(assetID: UUID) throws -> Bool {
        try activeImportedMediaTransactions.values.contains { $0.transaction.finalized.id == assetID }
            || recordingFiles().contains { importMarkerIdentity(for: $0.lastPathComponent)?.assetID == assetID }
    }

    private func isRegularFile(_ url: URL) throws -> Bool {
        try !isSymbolicLink(url) && fileType(at: url) == .typeRegular
    }

    /// Links and folders are left alone, a missing file is already gone.
    private func removeOwnFile(_ url: URL) throws {
        guard try isRegularFile(url) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private func unreadableItem(
        _ kind: UnreadableStoreItem.Kind, id: UUID, main: URL, others: [URL], hasVideo: Bool, mayBelongToDamagedSession: Bool = false
    ) throws -> UnreadableStoreItem {
        let sizes = try ([main] + others).map { try isRegularFile($0) ? regularFileSize(at: $0) : 0 }
        let changedAt = try FileManager.default.attributesOfItem(atPath: main.path)[.modificationDate] as? Date
        return UnreadableStoreItem(
            kind: kind, id: id, changedAt: changedAt, bytes: sizes.reduce(0, +), hasVideo: hasVideo,
            mayBelongToDamagedSession: mayBelongToDamagedSession
        )
    }
}

public extension UnreadableStoreItem {
    var titleDE: String { kind == .session ? "Beschädigte Sitzung" : "Video ohne Sitzung" }

    var detailDE: String {
        let size = bytes.formatted(ByteCountFormatStyle(style: .file, locale: Locale(identifier: "de_DE")))
        return [
            changedAt.map { "Zuletzt geändert am \($0.formatted(germanDateTime))" },
            kind == .session && hasVideo ? "\(size) mit Video" : size
        ].compactMap { $0 }.joined(separator: ", ")
    }

    var deletionDE: String {
        let content = switch kind {
        case .session where hasVideo:
            "Gelöscht werden die Angaben, die Messprotokolle und die eigene Aufnahme dieser Sitzung. Die Aufnahme ist vielleicht noch in Ordnung, die App kann sie aber nicht mehr zuordnen. Importierte Videos bleiben."
        case .session:
            "Gelöscht werden die Angaben und die Messprotokolle dieser Sitzung. Eine eigene Aufnahme wurde nicht gefunden. Importierte Videos bleiben."
        case .video where mayBelongToDamagedSession:
            "Das Video gehört vielleicht zu einer beschädigten Sitzung."
        case .video:
            "Zu diesem Video gibt es keine Sitzung mehr."
        }
        return content + " Das lässt sich nicht rückgängig machen."
    }
}
