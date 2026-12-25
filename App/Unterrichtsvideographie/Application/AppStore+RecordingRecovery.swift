import Foundation
import SessionCore

extension AppStore {
    @discardableResult
    func recordingCompletionIsUnknown(_ transaction: RecordingTransaction) async -> Bool {
        do {
            let persisted = try await mutateRecordingTransaction(transaction) { target, index in
                _ = RecordingStateMachine.completionUnknown(
                    transactionID: target.takeManifests[index].id,
                    in: &target,
                    at: Date()
                )
            }
            applyPersistedSession(persisted)
            upsertSessionSummary(persisted)
            return true
        } catch {
            lastStoreError = "Unbestätigter Aufnahmeabschluss konnte nicht dauerhaft markiert werden: \(error.localizedDescription)"
            return false
        }
    }

    func mutateRecordingTransaction(
        _ transaction: RecordingTransaction,
        _ mutation: @escaping @Sendable (inout CaptureSession, Int) -> Void
    ) async throws -> CaptureSession {
        try await asyncStore.mutateSession(id: transaction.sessionID) { target in
            guard let index = target.takeManifests.firstIndex(where: {
                $0.id == transaction.transactionID
            }) else { return }
            mutation(&target, index)
        }
    }

    func failPreparedRecording(sessionID: UUID, transactionID: UUID, stagedURL: URL?, reason: String) async {
        do {
            if let stagedURL { try? await asyncStore.discardStagedRecording(at: stagedURL) }
            let failedAt = Date()
            let persisted = try await asyncStore.mutateSession(id: sessionID) {
                _ = RecordingStateMachine.failed(
                    transactionID: transactionID,
                    reason: reason,
                    in: &$0,
                    at: failedAt
                )
            }
            applyPersistedSession(persisted)
            upsertSessionSummary(persisted)
            invalidateCachedPackages(for: persisted.id)
            takesToFailAgain[transactionID] = nil
        } catch {
            takesToFailAgain[transactionID] = await sessionIsGone(sessionID) ? nil : (sessionID, reason)
            lastStoreError = "Fehlgeschlagene Aufnahme konnte nicht dauerhaft geschlossen werden: \(error.localizedDescription)"
        }
    }
}

/// Takes cut off by app termination: their media was kept at startup and waits for an explicit
/// operator decision. Recovery re-checks the frozen consent and reads the media before it is
/// attached through the ordinary finalization path; discarding is never implicit.
@MainActor
extension AppStore {
    static let interruptedTakeFinalRoute = "Nach App-Abbruch wiederhergestellt; Audioroute am Aufnahmeende unbekannt"

    /// Unfinished takes of `session` that no capture in this process owns. This includes a take still
    /// marked as recording: if the device was locked, its new state could not be stored.
    func interruptedTakeCandidateIDs(in session: CaptureSession) -> [UUID] {
        session.takeManifests
            .filter(RecordingStateMachine.isFinalizable)
            .map(\.id)
            .filter { !recordingTransactionsOfThisLaunch.contains($0) }
    }

    /// While the app is still saving a take on its own, the operator is not asked what to do with it.
    func setTakeIsBeingSaved(_ isBeingSaved: Bool, _ transactionID: UUID) {
        if isBeingSaved {
            recordingTransactionsOfThisLaunch.insert(transactionID)
        } else {
            recordingTransactionsOfThisLaunch.remove(transactionID)
        }
        Task { await refreshUnresolvedTakes() }
    }

    /// Interrupted takes of the active session whose media still exists, staged or (after a
    /// recovery cut off between promotion and attachment) under the canonical name.
    func pendingInterruptedTakeIDs() async -> [UUID] {
        let current = session
        var pending: [UUID] = []
        for transactionID in interruptedTakeCandidateIDs(in: current) {
            if (try? await asyncStore.interruptedTakeURL(sessionID: current.id, transactionID: transactionID)) != nil {
                pending.append(transactionID)
            } else if await interruptedTakeHasCanonicalMedia(transactionID, in: current) {
                pending.append(transactionID)
            }
        }
        return pending
    }

    private func interruptedTakeHasCanonicalMedia(_ transactionID: UUID, in session: CaptureSession) async -> Bool {
        guard let assetID = session.takeManifests.first(where: { $0.id == transactionID })?.mediaAssetID,
              let asset = session.mediaAssets.first(where: { $0.id == assetID })
        else { return false }
        return (try? await asyncStore.validatedMediaURL(for: asset, sessionID: session.id)) != nil
    }

    /// A take of this launch whose written media could not be attached for any reason other than a
    /// refused frozen consent. Its media is kept as an interrupted take and offered in Reflect now;
    /// it is never marked `failed`, because failed media is removed at the next launch.
    /// Returns false if the take is gone instead, because its consent was withdrawn or its session deleted.
    @discardableResult
    func keepUnresolvedTake(_ transaction: RecordingTransaction, reason: String) async -> Bool {
        // Deleting a session takes its media with it, so there is nothing to keep or to ask about.
        guard !(await sessionIsGone(transaction.sessionID)) else {
            recordingTransactionsOfThisLaunch.remove(transaction.transactionID)
            return false
        }
        let marked = await recordingCompletionIsUnknown(transaction)
        // If demotion fails the media stays under the canonical name, which is offered as well.
        try? await asyncStore.demoteInterruptedTake(
            sessionID: transaction.sessionID,
            transactionID: transaction.transactionID
        )
        recordingTransactionsOfThisLaunch.remove(transaction.transactionID)
        invalidateCachedPackages(for: transaction.sessionID)
        // A withdrawal that came while the take was being saved could not delete it yet.
        if await discardWithdrawnTakes(sessionID: transaction.sessionID).contains(transaction.transactionID) { return false }
        await refreshUnresolvedTakes()
        guard marked else {
            // The error set by recordingCompletionIsUnknown stays visible.
            takesToMarkAgain.append(transaction)
            return true
        }
        lastStoreError = "Aufnahme konnte nicht übernommen werden und bleibt aufbewahrt: \(reason) "
            + "Prüfen oder verwerfen Sie sie in der Reflexion."
        return true
    }

    func failOpenTakesAgain() async {
        for (transactionID, take) in takesToFailAgain {
            await failPreparedRecording(sessionID: take.sessionID, transactionID: transactionID, stagedURL: nil, reason: take.reason)
        }
    }

    /// True only if the session file is confirmed missing; an unreadable one still exists.
    private func sessionIsGone(_ id: UUID) async -> Bool {
        do { return try await asyncStore.loadMetadataOnly(id: id) == nil } catch { return false }
    }

    /// Stores the state of kept takes that could not be written while the device was locked.
    func markOpenTakesAgain() async {
        let pending = takesToMarkAgain
        takesToMarkAgain = []
        for transaction in pending {
            guard !(await sessionIsGone(transaction.sessionID)) else { continue }
            if !(await recordingCompletionIsUnknown(transaction)) { takesToMarkAgain.append(transaction) }
        }
    }

    /// Verifies and attaches an interrupted take. Returns the operator-facing outcome. Every
    /// failure keeps the media as an interrupted take; only `discardInterruptedTake` removes it.
    /// `continuesSaving` is for the app's own second attempt after an unlock.
    func recoverInterruptedTake(_ transactionID: UUID, continuesSaving: Bool = false) async -> String {
        guard persistenceIsReady else { return "Die lokale Ablage ist noch nicht bereit." }
        lastStoreError = nil
        let sessionID = session.id
        defer { Task { await refreshUnresolvedTakes() } }
        let canonicalURL: URL
        do {
            guard let current = try await asyncStore.loadMetadataOnly(id: sessionID),
                  let manifest = current.takeManifests.first(where: { $0.id == transactionID }),
                  RecordingStateMachine.isFinalizable(manifest),
                  continuesSaving || !recordingTransactionsOfThisLaunch.contains(transactionID),
                  let authorization = manifest.authorization
            else { return "Diese unterbrochene Aufnahme ist nicht mehr offen." }
            guard current.verdict(on: authorization, takeEndedAt: manifest.end(afterMilliseconds: 0)) != .refuse else {
                return "Die Freigabe dieser Aufnahme ist nicht mehr aktiv. Die Aufnahme lässt sich nur noch verwerfen."
            }
            if let staged = try await asyncStore.interruptedTakeURL(sessionID: sessionID, transactionID: transactionID) {
                // Read the media before it takes the canonical name; unreadable media stays staged.
                _ = try await mediaInspector.inspect(url: staged)
                _ = try await asyncStore.promoteInterruptedTake(sessionID: sessionID, transactionID: transactionID)
            }
            canonicalURL = try await asyncStore.prepareRecordingURL(for: current)
        } catch {
            if await takeWasDeleted(transactionID, in: sessionID) { return Self.withdrawnDuringCheck }
            return "Unterbrochene Aufnahme konnte nicht geprüft werden und bleibt aufbewahrt: \(error.localizedDescription)"
        }
        do {
            try await attachFinalizedMedia(
                for: RecordingTransaction(sessionID: sessionID, transactionID: transactionID, generation: 0),
                finalizedURL: canonicalURL,
                runtimeStatus: CaptureRuntimeStatus(audioRoute: Self.interruptedTakeFinalRoute),
                operatorDecided: !continuesSaving
            )
            return "Unterbrochene Aufnahme geprüft und übernommen."
        } catch {
            if await takeWasDeleted(transactionID, in: sessionID) { return Self.withdrawnDuringCheck }
            let reason = error.localizedDescription
            do {
                try await asyncStore.demoteInterruptedTake(sessionID: sessionID, transactionID: transactionID)
            } catch {
                // The take stays completionUnknown with canonical media, which is offered again.
                return "Unterbrochene Aufnahme konnte nicht übernommen werden und bleibt unter dem Sitzungsnamen aufbewahrt: \(reason)"
            }
            return "Unterbrochene Aufnahme konnte nicht übernommen werden und bleibt aufbewahrt: \(reason)"
        }
    }

    /// Deletes the interrupted takes of a session whose stored consent is withdrawn, and returns them.
    /// Runs after a withdrawal and again whenever such a take turns up, because its file or record can
    /// be out of reach at first. A take whose consent only expired stays for the operator.
    @discardableResult
    func discardWithdrawnTakes(sessionID: UUID) async -> Set<UUID> {
        guard let current = try? await asyncStore.loadMetadataOnly(id: sessionID) else { return [] }
        var deleted: Set<UUID> = []
        for transactionID in interruptedTakeCandidateIDs(in: current) {
            guard let authorization = current.takeManifests.first(where: { $0.id == transactionID })?.authorization,
                  current.consentWasWithdrawn(for: authorization)
            else { continue }
            do {
                try await deleteInterruptedTake(transactionID, in: current, reason: "Freigabe widerrufen, unterbrochene Aufnahme gelöscht.")
                deleted.insert(transactionID)
            } catch {
                lastStoreError = "Die unterbrochene Aufnahme konnte nicht gelöscht werden: \(error.localizedDescription) "
                    + "Verwerfen Sie sie in der Reflexion."
            }
        }
        if !deleted.isEmpty { await refreshUnresolvedTakes() }
        return deleted
    }

    /// Removes an interrupted take's media on the operator's explicit request and closes the take.
    func discardInterruptedTake(_ transactionID: UUID) async -> String {
        guard persistenceIsReady else { return "Die lokale Ablage ist noch nicht bereit." }
        let current = session
        let sessionID = current.id
        guard interruptedTakeCandidateIDs(in: current).contains(transactionID) else {
            return "Diese unterbrochene Aufnahme ist nicht mehr offen."
        }
        do {
            try await deleteInterruptedTake(transactionID, in: current, reason: "Unterbrochene Aufnahme auf Wunsch verworfen.")
        } catch {
            return "Unterbrochene Aufnahme konnte nicht verworfen werden: \(error.localizedDescription)"
        }
        await refreshUnresolvedTakes()
        let closed = session.id != sessionID
            || session.takeManifests.first(where: { $0.id == transactionID })?.effectiveLifecycleState == .failed
        return closed
            ? "Unterbrochene Aufnahme verworfen."
            : "Unterbrochene Aufnahme konnte nicht geschlossen werden: \(lastStoreError ?? "unbekannter Fehler")"
    }

    private static let withdrawnDuringCheck = "Die Freigabe wurde während der Prüfung widerrufen. Die Aufnahme ist gelöscht."

    private func takeWasDeleted(_ transactionID: UUID, in sessionID: UUID) async -> Bool {
        let stored = try? await asyncStore.loadMetadataOnly(id: sessionID)
        return stored?.takeManifests.first { $0.id == transactionID }?.effectiveLifecycleState == .failed
    }

    private func deleteInterruptedTake(_ transactionID: UUID, in current: CaptureSession, reason: String) async throws {
        let sessionID = current.id
        // Twice: a check of the same take that is still running may move the file in between.
        for _ in 0..<2 {
            if try await asyncStore.interruptedTakeURL(sessionID: sessionID, transactionID: transactionID) == nil,
               await interruptedTakeHasCanonicalMedia(transactionID, in: current) {
                // Media left under the canonical name by a cut-off recovery is staged again first.
                try await asyncStore.demoteInterruptedTake(sessionID: sessionID, transactionID: transactionID)
            }
            if let staged = try await asyncStore.interruptedTakeURL(sessionID: sessionID, transactionID: transactionID) {
                try await asyncStore.discardStagedRecording(at: staged)
            }
        }
        await failPreparedRecording(sessionID: sessionID, transactionID: transactionID, stagedURL: nil, reason: reason)
    }
}
