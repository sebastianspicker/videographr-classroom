import Foundation
import GuidanceEngine
import SessionCore

@MainActor
extension AppStore {
    func scheduleAutosave(delayNanoseconds: UInt64) {
        autosaveTask?.cancel()
        let revision = editRevision
        let generation = activeSessionGeneration
        autosaveTask = Task { [weak self] in
            if delayNanoseconds > 0 {
                do { try await Task.sleep(nanoseconds: delayNanoseconds) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard let self else { return }
            _ = await self.persistCurrentSession(
                revision: revision,
                generation: generation
            )
        }
    }

    func persistCurrentSession(revision: Int, generation: Int) async -> Bool {
        guard activeSessionGeneration == generation else { return true }
        persistenceOperationSequence &+= 1
        let operation = persistenceOperationSequence
        let snapshot = session
        let previousMediaSignature = mediaSignature(for: snapshot)
        saveState = .saving
        do {
            try await persistenceWillStoreHook?(operation)
            let stored = try await asyncStore.mergeDraftSession(snapshot)
            await persistenceDidStoreHook?(operation)
            let resultStillTargetsActiveSession = activeSessionGeneration == generation
                && session.id == snapshot.id
            guard resultStillTargetsActiveSession,
                  revision >= savedRevision,
                  operation > latestAppliedPersistenceOperation
            else {
                if resultStillTargetsActiveSession, savedRevision < editRevision {
                    scheduleAutosave(delayNanoseconds: 0)
                }
                return true
            }
            latestAppliedPersistenceOperation = operation
            upsertSessionSummary(stored)
            let persisted = preservingHydratedHistories(in: stored, from: session)
            if editRevision == revision {
                replaceSession(persisted)
                savedRevision = revision
                saveState = .saved
            } else {
                var merged = persisted
                merged.mergeDraftFields(from: session)
                replaceSession(merged)
                saveState = .unsaved
            }
            if lastStoreError == lastSaveError { lastStoreError = nil }
            lastSaveError = nil
            if mediaSignature(for: session) != previousMediaSignature
                || mediaSignature(for: session) != mediaResolutionSignature {
                await refreshMediaURLs()
            }
            return true
        } catch {
            let failureStillTargetsActiveSession = activeSessionGeneration == generation
                && session.id == snapshot.id
            guard failureStillTargetsActiveSession,
                  operation > latestAppliedPersistenceOperation
            else {
                if failureStillTargetsActiveSession, savedRevision < editRevision {
                    scheduleAutosave(delayNanoseconds: 0)
                }
                return true
            }
            latestAppliedPersistenceOperation = operation
            let message = error.localizedDescription
            saveState = .failed(message)
            lastSaveError = message
            lastStoreError = message
            return false
        }
    }

    func reloadListAsync() async {
        do {
            let listing = try await asyncStore.listSessionSummariesWithDiagnostics()
            applyListing(listing)
        } catch {
            lastStoreError = error.localizedDescription
        }
    }

    func applyPersistedSession(_ persisted: CaptureSession) {
        guard session.id == persisted.id else { return }
        persistenceOperationSequence &+= 1
        latestAppliedPersistenceOperation = persistenceOperationSequence
        // `persisted` may be older than an edit that was saved while the caller was waiting, and
        // this session is the only writer of its draft fields.
        var merged = preservingHydratedHistories(in: persisted, from: session)
        merged.mergeDraftFields(from: session)
        replaceSession(merged)
        saveState = savedRevision < editRevision ? .unsaved : .saved
        upsertSessionSummary(persisted)
    }

    func preservingHydratedHistories(
        in persisted: CaptureSession,
        from current: CaptureSession
    ) -> CaptureSession {
        guard persisted.id == current.id else { return persisted }
        var merged = persisted
        if merged.captureObservations.isEmpty, !current.captureObservations.isEmpty {
            merged.captureObservations = current.captureObservations
        }
        if merged.codingSnapshots.isEmpty, !current.codingSnapshots.isEmpty {
            merged.codingSnapshots = current.codingSnapshots
            // Derived from the snapshots; the copy on disk stops at the last full save.
            merged.codingTimeline = current.codingTimeline
            merged.latestCodingSnapshot = current.latestCodingSnapshot
        }
        return merged
    }

    func refreshMediaURLs() async {
        let current = session
        var resolved: [UUID: URL] = [:]
        for asset in current.mediaAssets {
            if let url = try? await asyncStore.validatedMediaURL(for: asset, sessionID: current.id) {
                resolved[asset.id] = url
            }
        }
        guard session.id == current.id,
              mediaSignature(for: session) == mediaSignature(for: current)
        else { return }
        replaceMediaURLs(resolved)
        mediaResolutionSignature = mediaSignature(for: current)
    }

    func invalidateCachedPackages(for sessionID: UUID) {
        if session.id == sessionID { studyPackageURL = nil }
        Task { [packageWriter] in
            await packageWriter.scheduleUnleasedPackageRemoval(for: sessionID)
        }
    }

    func upsertSessionSummary(_ persisted: CaptureSession) {
        var summary = persisted
        summary.captureObservations.removeAll()
        summary.codingSnapshots.removeAll()
        allSessions.removeAll { $0.id == summary.id }
        allSessions.append(summary)
        allSessions.sort {
            $0.updatedAt == $1.updatedAt
                ? $0.id.uuidString < $1.id.uuidString
                : $0.updatedAt > $1.updatedAt
        }
    }

    func verifyStorageCapacity(for plannedMinutes: Int) throws {
        guard let available = try CaptureCapacity.availableBytes(at: store.rootDirectory) else { return }
        guard available >= CaptureCapacity.requiredBytes(plannedMinutes: plannedMinutes) else {
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [
                NSLocalizedDescriptionKey: "Zu wenig freier Speicher für \(plannedMinutes) Minuten plus Sicherheitsreserve."
            ])
        }
    }

    /// Free space for the hint below the planned duration. The query can take a moment, so it runs
    /// off the main thread.
    func availableCapacityBytes() async -> Int64? {
        let directory = store.rootDirectory
        return await Task.detached(priority: .utility) {
            (try? CaptureCapacity.availableBytes(at: directory)) ?? nil
        }.value
    }

    func dismissListingProblems() {
        dismissedListingProblems.formUnion(listingProblems)
        listingProblems = []
    }

    func applyListing(_ listing: SessionStoreListing) {
        // Everything unreadable at once means the files are locked, not that the sessions are gone.
        if !listing.sessions.isEmpty || listing.failures.isEmpty { allSessions = listing.sessions }
        unreadableItems = listing.unreadableItems
        listingProblems = listing.failures.map { "\($0.fileName): \($0.errorDescription)" }
            .filter { !dismissedListingProblems.contains($0) }
    }

    /// Catches up with what could not be read or stored while the app was away or the device locked.
    func sceneDidBecomeActive() async {
        guard persistenceIsReady else { return }
        await reloadListAsync()
        await failOpenTakesAgain()
        await markOpenTakesAgain()
        await discardWithdrawnTakes(sessionID: session.id)
        await refreshUnresolvedTakes()
        await removeAbandonedPackages()
    }

    func applyReconciliationStatus(_ report: RecordingArtifactReconciliationReport) {
        var notes = reconciliationSummaryNotes(report)
        notes.append(contentsOf: report.diagnostics.map {
            "Aufnahmeartefakt \($0.fileName) wurde nicht verändert: \($0.reason.localizedDescription)"
        })
        startupNotices += notes
    }

    private func reconciliationSummaryNotes(
        _ report: RecordingArtifactReconciliationReport
    ) -> [String] {
        let counts: [(Int, String)] = [
            (report.removedStagingFileNames.count, "Unterbrochene Aufnahme bereinigt"),
            (report.removedImportStagingFileNames.count, "Unterbrochener Videoimport bereinigt"),
            (
                report.preservedInterruptedTakeFileNames.count,
                "Unterbrochene Aufnahme aufbewahrt, in der Reflexion prüfen oder verwerfen"
            ),
            (report.relinkedSessionIDs.count, "Abgeschlossene Aufnahme wieder zugeordnet"),
            (report.restoredQuarantineFileNames.count, "Unterbrochene Medienbereinigung zurückgerollt"),
            (report.removedQuarantineFileNames.count, "Abgeschlossene Medienbereinigung abgeschlossen")
        ]
        return counts.compactMap { count, label in
            count == 0 ? nil : "\(label): \(count)"
        }
    }

    func applyPersistenceReconciliationStatus(_ report: PersistenceArtifactReconciliationReport) {
        var notes: [String] = []
        if !report.removedOrphanJournalFileNames.isEmpty {
            notes.append("Verwaiste Beobachtungsjournale bereinigt: \(report.removedOrphanJournalFileNames.count)")
        }
        if !report.removedOrphanCodingJournalFileNames.isEmpty {
            notes.append("Verwaiste Kodierungsjournale bereinigt: \(report.removedOrphanCodingJournalFileNames.count)")
        }
        if !report.removedOrphanImportedFileNames.isEmpty {
            notes.append("Nicht zugeordnete Videoimporte bereinigt: \(report.removedOrphanImportedFileNames.count)")
        }
        notes.append(contentsOf: report.diagnostics.map {
            "Persistenzartefakt \($0.fileName) wurde nicht verändert: \($0.reason.localizedDescription)"
        })
        startupNotices += notes
    }

    static func makeSession(buildProvenance: BuildProvenance) -> CaptureSession {
        var values = CaptureSession.Values()
        values.buildProvenance = buildProvenance
        return CaptureSession(values)
    }

    static var currentOperatorAuthenticationMethod: String {
        return "deviceOwnerAuthentication"
    }

    static func defaultStore() -> SessionStore {
        return SessionStore()
    }

    func deleteUnreadableItem(_ item: UnreadableStoreItem) {
        guard persistenceIsReady else { return }
        lastStoreError = nil
        Task {
            do {
                try await asyncStore.deleteUnreadableItem(item)
            } catch {
                lastStoreError = "\(item.titleDE) konnte nicht gelöscht werden: \(error.localizedDescription)"
            }
            await reloadListAsync()
        }
    }

    /// Deletes a session with its media. An unsavable draft must not prevent this: deleting is how
    /// the operator frees space, and the draft of a deleted session is given up with it.
    func deleteSessionAndMedia(_ id: UUID) {
        guard persistenceIsReady else { return }
        lastStoreError = nil
        Task { [weak self] in
            guard let self else { return }
            if self.session.id == id {
                let pendingAutosave = self.autosaveTask
                pendingAutosave?.cancel()
                self.autosaveTask = nil
                await pendingAutosave?.value
            }
            do {
                let remainingFiles = try await self.asyncStore.deleteSessionAndMedia(id: id)
                await self.packageWriter.removeUnleasedPackages(for: id)
                self.allSessions.removeAll { $0.id == id }
                if self.session.id == id { await self.activateNextSession() }
                await self.reloadListAsync()
                if remainingFiles > 0 {
                    self.lastStoreError = remainingFiles == 1
                        ? "Eine Videodatei der gelöschten Sitzung ließ sich noch nicht entfernen. Die App versucht es beim nächsten Start erneut."
                        : "\(remainingFiles) Videodateien der gelöschten Sitzung ließen sich noch nicht entfernen. Die App versucht es beim nächsten Start erneut."
                }
            } catch {
                self.lastStoreError = error.localizedDescription
                if self.savedRevision < self.editRevision { self.scheduleAutosave(delayNanoseconds: 0) }
            }
        }
    }

    private func activateNextSession() async {
        for candidate in allSessions {
            guard let loaded = try? await loadForActivation(candidate.id) else { continue }
            return await activate(loaded.session, journalStatus: loaded.journalStatus)
        }
        await activate(
            Self.makeSession(buildProvenance: BuildProvenanceFactory.capture(for: .evidenceSafe)),
            journalStatus: SessionJournalStatus()
        )
    }
}
