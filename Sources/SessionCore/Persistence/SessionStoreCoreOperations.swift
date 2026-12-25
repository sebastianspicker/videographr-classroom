import Foundation

extension SessionStore {
    func fileURL(for id: UUID) -> URL {
        rootDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    func observationJournalURL(for id: UUID) -> URL {
        rootDirectory
            .appendingPathComponent(Self.observationDirectoryName, isDirectory: true)
            .appendingPathComponent("\(id.uuidString).jsonl", isDirectory: false)
    }

    func codingSnapshotJournalURL(for id: UUID) -> URL {
        rootDirectory
            .appendingPathComponent(Self.codingSnapshotDirectoryName, isDirectory: true)
            .appendingPathComponent("\(id.uuidString).jsonl", isDirectory: false)
    }

    func importMarkerURL(sessionID: UUID, assetID: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent(
            "\(Self.importMarkerPrefix)\(sessionID.uuidString)-\(assetID.uuidString)\(Self.importMarkerSuffix)",
            isDirectory: false
        )
    }

    func importMarkerIdentity(for fileName: String) -> (sessionID: UUID, assetID: UUID)? {
        guard fileName.hasPrefix(Self.importMarkerPrefix), fileName.hasSuffix(Self.importMarkerSuffix) else { return nil }
        let body = String(fileName.dropFirst(Self.importMarkerPrefix.count).dropLast(Self.importMarkerSuffix.count))
        return canonicalUUIDs(in: body, count: 2).map { (sessionID: $0[0], assetID: $0[1]) }
    }

    /// Splits `UUID-UUID(-UUID)` names. Only the exact uppercase form this store writes is accepted.
    func canonicalUUIDs(in body: String, count: Int) -> [UUID]? {
        let bytes = Array(body.utf8)
        guard bytes.count == count * 37 - 1 else { return nil }
        var identifiers: [UUID] = []
        for start in stride(from: 0, to: bytes.count, by: 37) {
            let text = String(decoding: bytes[start..<(start + 36)], as: UTF8.self)
            guard start == 0 || bytes[start - 1] == UInt8(ascii: "-"),
                  let identifier = UUID(uuidString: text), identifier.uuidString == text
            else { return nil }
            identifiers.append(identifier)
        }
        return identifiers
    }

    /// Runs startup reconciliation with one decode per session file. Every pass still reads the file
    /// again: a stale copy could overwrite a session or orphan its media. Only the decode is skipped,
    /// and only while the bytes are identical; a session changed by a repair is decoded once more.
    func withStartupDecodeCache<Result>(_ body: () throws -> Result) rethrows -> Result {
        queue.sync { startupSessionDecodes = [:] }
        defer { queue.sync { startupSessionDecodes = nil } }
        return try body()
    }

    func decodedSession(from data: Data, at url: URL) throws -> CaptureSession {
        if let known = startupSessionDecodes?[url.lastPathComponent], known.data == data {
            return try known.result.get()
        }
        sessionDecodeHook?(url)
        let result = Result { try decoder.decode(CaptureSession.self, from: data) }
        startupSessionDecodes?[url.lastPathComponent] = StartupSessionDecode(data: data, result: result)
        return try result.get()
    }

    /// Atomically write one session JSON (updates `updatedAt`).
    public func save(_ session: CaptureSession) throws {
        try queue.sync {
            try validateStoreDirectories()
            var copy = session
            copy.updatedAt = Date()
            // `load` returns a merged export snapshot, but JSONL is the authoritative
            // observation store. Persisting that snapshot verbatim would duplicate an
            // unbounded journal into metadata on every unrelated session edit.
            let observationsToAppend = copy.captureObservations
            copy.captureObservations.removeAll()
            let codingSnapshotsToAppend = copy.codingSnapshots
            copy.codingSnapshots.removeAll()
            try validateSessionOwnership(copy, expectedID: copy.id)
            try appendObservationsToJournal(observationsToAppend, sessionID: copy.id)
            try appendCodingSnapshotsToJournal(codingSnapshotsToAppend, sessionID: copy.id)
            if !copy.codingTimeline.segments.isEmpty, let journaled = try? codingSnapshotJournalIDs(for: copy.id) {
                // Loading rebuilds the timeline from the journal; the segments stay in case a line is damaged.
                copy.codingTimeline.removeSnapshots(journaled)
            }
            let data = try encoder.encode(copy)
            let url = fileURL(for: copy.id)
            try prepareRootDirectory()
            if try isSymbolicLink(url) { throw SessionStoreError.sessionMetadataIsSymbolicLink }
            let previousData = FileManager.default.fileExists(atPath: url.path)
                ? try Data(contentsOf: url)
                : nil
            try transactionallyWriteMetadata(data, replacing: previousData, at: url) {
                _ = try self.validatedPersistedSession(at: url, expectedID: copy.id)
            }
        }
    }

    /// Load a session by id, or `nil` if the file is missing. Undecodable journal lines are left out;
    /// callers that need complete histories use `loadWithJournalStatus`.
    public func load(id: UUID) throws -> CaptureSession? {
        try loadWithJournalStatus(id: id)?.session
    }

    /// Like `load`, together with the number of journal lines that could not be decoded.
    public func loadWithJournalStatus(id: UUID) throws -> LoadedCaptureSession? {
        let url = fileURL(for: id)
        return try queue.sync {
            try validateStoreDirectories()
            if try isSymbolicLink(url) { throw SessionStoreError.sessionMetadataIsSymbolicLink }
            guard FileManager.default.fileExists(atPath: url.path) else {
                try validateStoreDirectories()
                return nil
            }
            let data = try Data(contentsOf: url)
            let session = try decodedSession(from: data, at: url)
            try validateSessionOwnership(session, expectedID: id)
            try validateStoreDirectories()
            return try mergedWithJournals(session)
        }
    }

    /// Metadata-only load for bounded read-modify-write operations. Full journal hydration is
    /// intentionally reserved for explicit history/export reads.
    internal func loadMetadataOnly(id: UUID) throws -> CaptureSession? {
        try queue.sync {
            try loadSessionMetadata(id: id)
        }
    }

    /// Lists readable session JSON files and retains failures for malformed files.
    /// Directory enumeration itself still throws. Sessions are metadata-only; journals are not merged.
    public func listSessionsWithDiagnostics() throws -> SessionStoreListing {
        try queue.sync {
            let (judgement, failures) = try judgeSessionFiles()
            var listing = SessionStoreListing(
                sessions: judgement.readable.sorted {
                    $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt
                },
                failures: failures
            )
            // The list of sessions must not depend on whether the video folder can be read.
            listing.unreadableItems = (try? unreadableItems(judgement)) ?? []
            try validateStoreDirectories()
            return listing
        }
    }

    func judgeSessionFiles() throws -> (judgement: SessionFileJudgement, failures: [SessionStoreFileFailure]) {
        try validateStoreDirectories()
        let urls = try FileManager.default.contentsOfDirectory(at: rootDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        var judgement = SessionFileJudgement()
        var failures: [SessionStoreFileFailure] = []
        for url in urls {
            do {
                judgement.readable.append(try listedSession(at: url))
            } catch {
                let id = canonicalUUIDs(in: url.deletingPathExtension().lastPathComponent, count: 1)?.first
                judgement.addFailure(error, id: id)
                failures.append(SessionStoreFileFailure(
                    fileName: url.lastPathComponent, errorDescription: safeErrorDescription(error)
                ))
            }
        }
        return (judgement, failures)
    }

    private func listedSession(at url: URL) throws -> CaptureSession {
        if try isSymbolicLink(url) { throw SessionStoreError.sessionMetadataIsSymbolicLink }
        let data = try Data(contentsOf: url)
        let session = try decodedSession(from: data, at: url)
        let identifier = url.deletingPathExtension().lastPathComponent
        guard let expectedID = UUID(uuidString: identifier), identifier == expectedID.uuidString else {
            throw SessionStoreError.sessionIdentifierMismatch
        }
        try validateSessionOwnership(session, expectedID: expectedID)
        return session
    }

    /// Appends a durable JSONL observation without rewriting session metadata.
    /// Repeated observation IDs are ignored, so retrying after an interrupted caller is safe.
    func appendCaptureObservation(_ observation: CaptureObservation, toSession id: UUID) throws {
        try queue.sync {
            _ = try requiredSessionMetadata(id: id)
            try appendObservationsToJournal([observation], sessionID: id)
        }
    }

    /// Revalidates collection consent from metadata and appends one observation in the same
    /// serialized store operation. Revocation cannot interleave between authorization and append.
    @discardableResult
    public func appendCaptureObservationIfAuthorized(
        _ observation: CaptureObservation,
        toSession id: UUID,
        at date: Date = Date()
    ) throws -> Bool {
        try queue.sync {
            let session = try requiredSessionMetadata(id: id)
            guard session.authorizes(.collection, at: date) else { return false }
            try appendObservationsToJournal([observation], sessionID: id)
            return true
        }
    }

    /// Appends one coding snapshot without rewriting the whole session metadata or history.
    /// Needs a current collection grant in addition to the research protocol and its grant.
    /// Repeated snapshot IDs are ignored, making retries after interrupted callers safe.
    public func appendCodingSnapshot(_ snapshot: ResearchCodingSnapshot, toSession id: UUID) throws {
        try queue.sync {
            let session = try requiredSessionMetadata(id: id)
            guard session.hasUsableExperimentalProtocol, session.authorizes(.collection) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try appendCodingSnapshotsToJournal([snapshot], sessionID: id)
        }
    }

    /// Reads inline legacy observations and JSONL observations as one ID-deduplicated timeline.
    public func loadCaptureObservations(forSession id: UUID) throws -> [CaptureObservation] {
        try queue.sync {
            guard let session = try loadSessionMetadata(id: id) else { return [] }
            return try mergedObservations(inline: session.captureObservations, sessionID: id)
        }
    }

    /// Reads inline legacy and durable JSONL coding snapshots as one ID-deduplicated timeline.
    public func loadCodingSnapshots(forSession id: UUID) throws -> [ResearchCodingSnapshot] {
        try queue.sync {
            guard let session = try loadSessionMetadata(id: id) else { return [] }
            return try mergedCodingSnapshots(inline: session.codingSnapshots, sessionID: id)
        }
    }

    func requiredSessionMetadata(id: UUID) throws -> CaptureSession {
        try validateStoreDirectories()
        let metadataURL = fileURL(for: id)
        if try isSymbolicLink(metadataURL) { throw SessionStoreError.sessionMetadataIsSymbolicLink }
        guard FileManager.default.fileExists(atPath: metadataURL.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let session = try decoder.decode(CaptureSession.self, from: Data(contentsOf: metadataURL))
        try validateSessionOwnership(session, expectedID: id)
        return session
    }

}
