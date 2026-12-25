import Foundation

public struct SessionPersistenceBootstrap: Sendable {
    public let recordingReconciliation: RecordingArtifactReconciliationReport
    public let persistenceReconciliation: PersistenceArtifactReconciliationReport
    public let listing: SessionStoreListing
    public let activeSession: CaptureSession?
    /// Nil without an active session, or when its journals could not be read at all and
    /// `activeSession` holds metadata only.
    public let activeSessionJournalStatus: SessionJournalStatus?

    public init(
        recordingReconciliation: RecordingArtifactReconciliationReport,
        persistenceReconciliation: PersistenceArtifactReconciliationReport,
        listing: SessionStoreListing,
        activeSession: CaptureSession?,
        activeSessionJournalStatus: SessionJournalStatus? = nil
    ) {
        self.recordingReconciliation = recordingReconciliation
        self.persistenceReconciliation = persistenceReconciliation
        self.listing = listing
        self.activeSession = activeSession
        self.activeSessionJournalStatus = activeSessionJournalStatus
    }
}

/// Actor-isolated facade for callers that must not perform storage work from the main actor.
public actor SessionStoreAsync {
    private let store: SessionStore
    /// A late autosave of a session deleted in this launch must not write it back.
    private var deletedSessionIDs: Set<UUID> = []

    public init(store: SessionStore) { self.store = store }
    public func bootstrapPersistence() throws -> SessionPersistenceBootstrap {
        try store.withStartupDecodeCache { try reconcileAndList() }
    }

    private func reconcileAndList() throws -> SessionPersistenceBootstrap {
        // Import cleanup first: its marker shares the staging prefix and would raise false recording warnings.
        let persistenceReconciliation = try store.reconcilePersistenceArtifacts()
        var recordingReconciliation = try store.reconcileRecordingArtifacts(
            interruptedImportSessionIDs: persistenceReconciliation.interruptedImportSessionIDs
        )
        recordingReconciliation.diagnostics += try reconcileInterruptedSessionMetadata(
            unsettledSessionIDs: recordingReconciliation.unsettledSessionIDs
        )
        let listing = try store.listSessionsWithDiagnostics()
        // An unreadable journal file must not block the app; the session still opens from its metadata.
        let newest = listing.sessions.first
        let loaded = newest.flatMap { try? store.loadWithJournalStatus(id: $0.id) }
        return SessionPersistenceBootstrap(
            recordingReconciliation: recordingReconciliation,
            persistenceReconciliation: persistenceReconciliation,
            listing: listing,
            activeSession: loaded?.session ?? newest,
            activeSessionJournalStatus: loaded?.journalStatus
        )
    }
    func save(_ session: CaptureSession) throws { try store.save(session) }
    public func load(id: UUID) throws -> CaptureSession? { try store.load(id: id) }
    public func loadWithJournalStatus(id: UUID) throws -> LoadedCaptureSession? {
        try store.loadWithJournalStatus(id: id)
    }
    /// Session file without journal histories; enough to check whether a session exists or to read its
    /// takes and grants, and independent of damaged journals.
    public func loadMetadataOnly(id: UUID) throws -> CaptureSession? { try store.loadMetadataOnly(id: id) }
    public func listSessionSummariesWithDiagnostics() throws -> SessionStoreListing {
        try store.listSessionsWithDiagnostics()
    }
    /// Returns how many media files could not be removed yet and are retried at the next launch.
    @discardableResult
    public func deleteSessionAndMedia(id: UUID) throws -> Int {
        let remainingMediaFiles = try store.deleteSessionAndMedia(id: id)
        deletedSessionIDs.insert(id)
        return remainingMediaFiles
    }
    public func deleteUnreadableItem(_ item: UnreadableStoreItem) throws { try store.deleteUnreadableItem(item) }
    public func prepareRecordingURL(for session: CaptureSession) throws -> URL {
        try store.prepareRecordingURL(for: session)
    }
    public func prepareStagedRecordingURL(for sessionID: UUID, transactionID: UUID) throws -> URL {
        try store.prepareStagedRecordingURL(for: sessionID, transactionID: transactionID)
    }
    public func discardStagedRecording(at url: URL) throws { try store.discardStagedRecording(at: url) }
    public func interruptedTakeURL(sessionID: UUID, transactionID: UUID) throws -> URL? {
        try store.interruptedTakeURL(sessionID: sessionID, transactionID: transactionID)
    }
    public func promoteInterruptedTake(sessionID: UUID, transactionID: UUID) throws -> URL {
        try store.promoteInterruptedTake(sessionID: sessionID, transactionID: transactionID)
    }
    public func demoteInterruptedTake(sessionID: UUID, transactionID: UUID) throws {
        try store.demoteInterruptedTake(sessionID: sessionID, transactionID: transactionID)
    }
    public func secureFinalizedRecording(at url: URL) throws { try store.secureFinalizedRecording(at: url) }
    public func validatedMediaURL(for asset: SessionMediaAsset, sessionID: UUID) throws -> URL {
        try store.validatedMediaURL(for: asset, sessionID: sessionID)
    }
    public func importMedia(from sourceURL: URL, into sessionID: UUID) async throws -> SessionMediaAsset {
        let importTask = Task.detached(priority: .utility) { [store] in
            try store.importMedia(from: sourceURL, into: sessionID)
        }
        return try await withTaskCancellationHandler {
            try await importTask.value
        } onCancel: {
            importTask.cancel()
        }
    }
    public func commitImportedMedia(_ asset: SessionMediaAsset, toSession sessionID: UUID) throws {
        try store.commitImportedMedia(asset, toSession: sessionID)
    }
    func reconcilePersistenceArtifacts() throws -> PersistenceArtifactReconciliationReport {
        try store.reconcilePersistenceArtifacts()
    }
    public func discardUncommittedImportedMedia(_ asset: SessionMediaAsset, from sessionID: UUID) throws {
        try store.discardUncommittedImportedMedia(asset, from: sessionID)
    }
    public func appendCodingSnapshot(_ snapshot: ResearchCodingSnapshot, toSession id: UUID) throws {
        try store.appendCodingSnapshot(snapshot, toSession: id)
    }
    @discardableResult
    public func appendCaptureObservationIfAuthorized(
        _ observation: CaptureObservation,
        toSession id: UUID,
        at date: Date = Date()
    ) throws -> Bool {
        try store.appendCaptureObservationIfAuthorized(observation, toSession: id, at: date)
    }
    func loadCaptureObservations(forSession id: UUID) throws -> [CaptureObservation] {
        try store.loadCaptureObservations(forSession: id)
    }

    /// Executes one read-modify-write transaction without an actor reentrancy point.
    @discardableResult
    public func mutateSession(
        id: UUID,
        includeJournals: Bool = false,
        _ mutation: @Sendable (inout CaptureSession) throws -> Void
    ) throws -> CaptureSession {
        let loaded = includeJournals ? try store.load(id: id) : try store.loadMetadataOnly(id: id)
        guard var session = loaded else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "Die Sitzung wurde nicht gefunden."
            ])
        }
        try mutation(&session)
        try store.save(session)
        return includeJournals
            ? (try store.load(id: id) ?? session)
            : (try store.loadMetadataOnly(id: id) ?? session)
    }

    /// Persists only interactive draft fields, preserving runtime-owned take, media, journal,
    /// provenance, and disclosure state written by concurrent capture operations.
    @discardableResult
    public func mergeDraftSession(_ draft: CaptureSession) throws -> CaptureSession {
        guard var current = try store.loadMetadataOnly(id: draft.id) else {
            guard !deletedSessionIDs.contains(draft.id) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [
                    NSLocalizedDescriptionKey: "Die Sitzung wurde gelöscht."
                ])
            }
            try store.save(draft)
            return try store.loadMetadataOnly(id: draft.id) ?? draft
        }
        current.mergeDraftFields(from: draft)
        try store.save(current)
        return try store.loadMetadataOnly(id: draft.id) ?? current
    }

    /// Closes takes without media and exports without an outcome. Media of a failed take is removed at
    /// the next launch, so a take is closed only if its media is known to be missing.
    private func reconcileInterruptedSessionMetadata(
        unsettledSessionIDs: Set<UUID>
    ) throws -> [RecordingArtifactDiagnostic] {
        var diagnostics: [RecordingArtifactDiagnostic] = []
        for var candidate in try store.listSessionsWithDiagnostics().sessions {
            let closedAt = Date()
            let canonicalAssetIDs: Set<UUID>
            var preservedTakeIDs: Set<UUID>
            do {
                canonicalAssetIDs = try existingMediaAssetIDs(in: candidate)
                preservedTakeIDs = try interruptedTakeIDs(in: candidate)
            } catch {
                diagnostics.append(.init(fileName: "\(candidate.id.uuidString).json", reason: .artifactAccessFailed))
                continue
            }
            // Media that stayed in quarantine or staging is absent from its canonical place, not gone.
            if unsettledSessionIDs.contains(candidate.id) { preservedTakeIDs.formUnion(candidate.takeManifests.map(\.id)) }
            var changed = candidate.failAbandonedTakes(
                canonicalMediaAssetIDs: canonicalAssetIDs,
                preservedTakeIDs: preservedTakeIDs,
                at: closedAt
            ) > 0
            for index in candidate.exportEvents.indices
                where candidate.exportEvents[index].status == .attempted {
                candidate.exportEvents[index].finish(
                    status: .outcomeUnknown,
                    shareActivityIdentifier: "unknown-after-relaunch",
                    failureDescription: "App wurde beendet, bevor der Systemdialog einen Abschlussstatus liefern konnte."
                )
                changed = true
            }
            // One unsavable session must not block the app; the repair is retried on the next launch.
            guard changed else { continue }
            do {
                try store.save(candidate)
            } catch {
                diagnostics.append(.init(fileName: "\(candidate.id.uuidString).json", reason: .sessionMetadataUpdateFailed))
            }
        }
        return diagnostics
    }

    private func existingMediaAssetIDs(in session: CaptureSession) throws -> Set<UUID> {
        var identifiers: Set<UUID> = []
        for asset in session.mediaAssets {
            do {
                _ = try store.validatedMediaURL(for: asset, sessionID: session.id)
                identifiers.insert(asset.id)
            } catch SessionStoreError.mediaFileMissing {
                continue
            }
        }
        return identifiers
    }

    private func interruptedTakeIDs(in session: CaptureSession) throws -> Set<UUID> {
        try Set(session.takeManifests.map(\.id).filter {
            try store.interruptedTakeURL(sessionID: session.id, transactionID: $0) != nil
        })
    }
}
