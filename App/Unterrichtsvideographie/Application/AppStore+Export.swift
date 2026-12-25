import Foundation
import GuidanceEngine
import SessionCore

@MainActor
private struct ExportPreparation {
    let eventID: UUID
    let projection: StudyExportProjection
    let authorizationTime: Date
    let source: CaptureSession
}

extension AppStore {
    /// Builds from a fresh persisted snapshot and durably writes an outbox row before disclosure.
    /// `operatorPseudonym` names the person who shares; without it the record says so.
    @discardableResult
    func prepareExportForSharing(operatorPseudonym: String = "") async -> PreparedExport? {
        guard persistenceIsReady, !isPreparingExport, preparedExport == nil else { return nil }
        isPreparingExport = true
        defer { isPreparingExport = false }
        lastStoreError = nil
        guard await flushPendingChanges() else { return nil }
        do {
            let prepared = try await preparePersistedExport(
                sessionID: session.id, operatorPseudonym: OperatorIdentity.recorded(operatorPseudonym)
            )
            preparedExport = prepared
            guard !sceneIsInBackground else {
                await closeExportWithoutOutcome()
                lastStoreError = "Die App wurde verlassen, bevor das Paket bereit war. Starten Sie die Weitergabe noch einmal."
                return nil
            }
            // Building takes a moment, and a withdrawal in the meantime counts.
            guard session.id == prepared.sessionID,
                  StudyExportProjection.make(from: session).requiredScopes.allSatisfy({ session.authorizes($0) })
            else {
                await closeExportWithoutOutcome()
                lastStoreError = "Sitzung oder Freigaben haben sich geändert, während das Paket entstand. Es wurde nicht weitergegeben."
                return nil
            }
            return prepared
        } catch {
            studyPackageURL = nil
            lastStoreError = "Das Metadatenpaket konnte nicht erstellt werden: \(error.localizedDescription)"
            return nil
        }
    }

    private func preparePersistedExport(sessionID: UUID, operatorPseudonym: String) async throws -> PreparedExport {
        guard let loaded = try await asyncStore.loadWithJournalStatus(id: sessionID) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let source = loaded.session
        let preparation = try makeExportPreparation(from: source)
        let packageURL = try await packageWriter.build(
            session: source,
            journalStatus: loaded.journalStatus,
            exportID: preparation.eventID,
            provenance: BuildProvenanceFactory.export
        )
        do {
            let manifest = try await packageWriter.validatedManifest(at: packageURL, expectedSessionID: sessionID)
            let attempt = makeExportAttempt(preparation, manifest: manifest, operatorPseudonym: operatorPseudonym)
            let persisted = try await persistExportAttempt(attempt, sessionID: sessionID, projection: preparation.projection)
            applyPersistedSession(persisted)
            upsertSessionSummary(persisted)
            studyPackageURL = packageURL
            return PreparedExport(id: preparation.eventID, sessionID: sessionID, packageURL: packageURL)
        } catch {
            await packageWriter.removePackage(at: packageURL)
            throw error
        }
    }

    private func makeExportPreparation(from source: CaptureSession) throws -> ExportPreparation {
        let projection = StudyExportProjection.make(from: source)
        let authorizationTime = Date()
        guard projection.requiredScopes.allSatisfy({ source.authorizes($0, at: authorizationTime) }) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Nötige Freigaben fehlen: "
                    + projection.requiredScopes.filter { !source.authorizes($0, at: authorizationTime) }
                        .map(\.titleDE).sorted().joined(separator: ", ") + "."
            ])
        }
        return ExportPreparation(
            eventID: UUID(),
            projection: projection,
            authorizationTime: authorizationTime,
            source: source
        )
    }

    private func makeExportAttempt(
        _ preparation: ExportPreparation,
        manifest: StudyExportManifest,
        operatorPseudonym: String
    ) -> ExportEvent {
        var values = ExportEvent.Values()
        values.id = preparation.eventID
        values.exportedAt = preparation.authorizationTime
        values.operatorPseudonym = operatorPseudonym
        values.operatorAuthenticationMethod = Self.currentOperatorAuthenticationMethod
        values.includedScopes = manifest.includedScopes
        values.fileDigests = manifest.fileDigests
        values.shareActivityIdentifier = "pending"
        values.status = .attempted
        return ExportEvent(values)
    }

    private func persistExportAttempt(
        _ attempt: ExportEvent,
        sessionID: UUID,
        projection: StudyExportProjection
    ) async throws -> CaptureSession {
        try await asyncStore.mutateSession(id: sessionID, includeJournals: true) { target in
            guard projection.requiredScopes.allSatisfy({ target.authorizes($0) }),
                  StudyExportProjection.make(from: target) == projection
            else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [
                    NSLocalizedDescriptionKey: "Die Sitzung oder Freigabe hat sich während der Exportvorbereitung geändert. Bitte erneut versuchen."
                ])
            }
            target.exportEvents.append(attempt)
            target.updatedAt = Date()
        }
    }

    /// Finalizes an existing disclosure outbox row even if consent expires during the share sheet.
    func recordExportOutcome(
        _ prepared: PreparedExport,
        completed: Bool,
        shareActivityIdentifier: String?,
        failureDescription: String?
    ) async {
        let status = exportStatus(completed: completed, failureDescription: failureDescription)
        if preparedExport == prepared { preparedExport = nil }
        do {
            let persisted = try await persistExportOutcome(
                prepared,
                status: status,
                shareActivityIdentifier: shareActivityIdentifier,
                failureDescription: failureDescription
            )
            applyPersistedSession(persisted)
            upsertSessionSummary(persisted)
        } catch {
            lastStoreError = exportOutcomeError(completed: completed, error: error)
        }
        await clearPreparedExport(prepared)
    }

    /// The share sheet disappeared without a result, for example because the app was locked. The
    /// package stays until the app is active again, because the receiving app may still be copying.
    func closeExportWithoutOutcome() async {
        guard let prepared = preparedExport else { return }
        preparedExport = nil
        abandonedPackageURLs.append(prepared.packageURL)
        do {
            let persisted = try await persistExportOutcome(
                prepared, status: .outcomeUnknown, shareActivityIdentifier: nil, failureDescription: nil
            )
            applyPersistedSession(persisted)
            upsertSessionSummary(persisted)
        } catch {
            // Startup marks attempts without an outcome as unknown as well.
        }
    }

    func removeAbandonedPackages() async {
        let urls = abandonedPackageURLs
        abandonedPackageURLs = []
        for url in urls { await packageWriter.removePackage(at: url) }
    }

    private func exportStatus(completed: Bool, failureDescription: String?) -> ExportEventStatus {
        guard completed else { return failureDescription == nil ? .cancelled : .failed }
        return .completed
    }

    private func persistExportOutcome(
        _ prepared: PreparedExport,
        status: ExportEventStatus,
        shareActivityIdentifier: String?,
        failureDescription: String?
    ) async throws -> CaptureSession {
        try await asyncStore.mutateSession(id: prepared.sessionID) { target in
            guard let index = target.exportEvents.firstIndex(where: { $0.id == prepared.id }) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [
                    NSLocalizedDescriptionKey: "Der vorbereitete Exportversuch fehlt im lokalen Auditprotokoll."
                ])
            }
            guard target.exportEvents[index].finish(
                status: status,
                shareActivityIdentifier: shareActivityIdentifier,
                failureDescription: failureDescription
            ) else { return }
            target.updatedAt = Date()
        }
    }

    private func exportOutcomeError(completed: Bool, error: Error) -> String {
        completed
            ? "Export wurde geteilt; der vorbereitete Auditdatensatz bleibt offen, weil der Abschluss nicht gespeichert werden konnte: \(error.localizedDescription)"
            : "Exportstatus konnte nicht gespeichert werden: \(error.localizedDescription)"
    }

    private func clearPreparedExport(_ prepared: PreparedExport) async {
        await packageWriter.removePackage(at: prepared.packageURL)
        if studyPackageURL == prepared.packageURL { studyPackageURL = nil }
    }
}
