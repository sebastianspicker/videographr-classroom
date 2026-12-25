import Foundation
import SessionCore

/// The only finalization failures that may delete written media: the frozen consent was refused,
/// or the operator deleted the session while its take was finishing.
enum RecordingFinalizationError: Error, LocalizedError {
    case authorizationInactive(String)
    case sessionDeleted

    var errorDescription: String? {
        switch self {
        case let .authorizationInactive(message): message
        case .sessionDeleted: "Die Sitzung wurde gelöscht, während die Aufnahme abgeschlossen wurde."
        }
    }
}

/// Consent covered the whole take, but its end date passed before the take was saved.
struct ConsentExpiredAfterTake: LocalizedError {
    var errorDescription: String? { "Die Freigabe ist nach dem Ende der Aufnahme abgelaufen." }
}

enum RecordingAttachmentOutcome {
    case attached
    /// The frozen consent was refused or the session was deleted; the media must be rolled back.
    case refused
    /// Any other failure; the media is kept as an interrupted take for an operator decision.
    case kept
}

@MainActor
extension AppStore {
    /// Attaches final media metadata to the originating transaction, never the selected session.
    func attachRecording(
        for transaction: RecordingTransaction,
        finalizedURL: URL,
        runtimeStatus: CaptureRuntimeStatus
    ) async -> RecordingAttachmentOutcome {
        // Without a ready store nothing is touched; startup reconciliation keeps the media.
        guard persistenceIsReady else { return .kept }
        do {
            try await attachFinalizedMedia(
                for: transaction,
                finalizedURL: finalizedURL,
                runtimeStatus: runtimeStatus
            )
            return .attached
        } catch let error as RecordingFinalizationError {
            // A deleted session has no take left to close; its media goes with it.
            if case .authorizationInactive = error {
                let message = error.localizedDescription
                await recordingDidFail(transaction, reason: message)
                lastStoreError = message
            }
            return .refused
        } catch {
            // The session may have been deleted while its media was inspected; nothing is left to keep.
            // A read error (for example a locked device) is not a deletion, so only a confirmed absence counts.
            do {
                if try await asyncStore.loadMetadataOnly(id: transaction.sessionID) == nil { return .refused }
            } catch {}
            return await keepUnresolvedTake(transaction, reason: error.localizedDescription) ? .kept : .refused
        }
    }

    /// Inspects and attaches canonical media to its transaction. Throws without failing the take,
    /// so interrupted-take recovery can keep the media for another operator decision.
    /// `operatorDecided` accepts a take whose consent expired after its end; nothing accepts one whose
    /// consent was withdrawn.
    func attachFinalizedMedia(
        for transaction: RecordingTransaction,
        finalizedURL: URL,
        runtimeStatus: CaptureRuntimeStatus,
        operatorDecided: Bool = false
    ) async throws {
        let context = try await recordingFinalizationContext(
            for: transaction,
            finalizedURL: finalizedURL
        )
        let persisted = try await finalizeRecording(
            context,
            runtimeStatus: runtimeStatus,
            operatorDecided: operatorDecided
        )
        if session.id == persisted.id {
            applyPersistedSession(persisted)
            cacheMediaURL(
                context.canonicalURL,
                for: context.manifest.mediaAssetID,
                in: persisted
            )
        }
        upsertSessionSummary(persisted)
        invalidateCachedPackages(for: persisted.id)
    }

    private struct RecordingFinalizationContext {
        let initial: CaptureSession
        let manifest: CaptureTakeManifest
        let authorization: CaptureAuthorizationSnapshot
        let canonicalURL: URL
    }

    private func recordingFinalizationContext(
        for transaction: RecordingTransaction,
        finalizedURL: URL
    ) async throws -> RecordingFinalizationContext {
        guard let initial = try await asyncStore.loadMetadataOnly(id: transaction.sessionID) else {
            throw RecordingFinalizationError.sessionDeleted
        }
        guard let manifest = initial.takeManifests.first(where: { $0.id == transaction.transactionID }),
              let authorization = manifest.authorization,
              RecordingStateMachine.isFinalizable(manifest)
        else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [
                NSLocalizedDescriptionKey: "Abgeschlossene Aufnahme konnte keinem vorbereiteten Take zugeordnet werden."
            ])
        }
        // The length is not known yet; a take whose consent does not even cover its start is refused.
        guard initial.verdict(on: authorization, takeEndedAt: manifest.end(afterMilliseconds: 0)) != .refuse else {
            throw RecordingFinalizationError.authorizationInactive(
                "Die eingefrorene Aufnahmefreigabe war bei der Finalisierung nicht mehr aktiv."
            )
        }
        let canonicalURL = try await asyncStore.prepareRecordingURL(for: initial)
        guard finalizedURL.standardizedFileURL == canonicalURL.standardizedFileURL else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSLocalizedDescriptionKey: "Abgeschlossene Aufnahme hat keinen gültigen Sitzungsdateinamen."
            ])
        }
        try await asyncStore.secureFinalizedRecording(at: canonicalURL)
        return RecordingFinalizationContext(
            initial: initial,
            manifest: manifest,
            authorization: authorization,
            canonicalURL: canonicalURL
        )
    }

    private func finalizeRecording(
        _ context: RecordingFinalizationContext,
        runtimeStatus: CaptureRuntimeStatus,
        operatorDecided: Bool
    ) async throws -> CaptureSession {
        let inspected = try await mediaInspector.inspect(url: context.canonicalURL)
        let metadata = FinalizedMediaMetadata(
            durationMilliseconds: inspected.durationMilliseconds,
            sha256: inspected.sha256,
            codec: inspected.codec,
            resolution: inspected.resolution,
            frameRate: inspected.frameRate
        )
        let endedAt = context.manifest.end(afterMilliseconds: inspected.durationMilliseconds)
        // Metadata only: a damaged journal must not keep a good video from being attached.
        return try await asyncStore.mutateSession(id: context.initial.id) { target in
            guard let manifestIndex = target.takeManifests.firstIndex(where: { $0.id == context.manifest.id }),
                  RecordingStateMachine.isFinalizable(target.takeManifests[manifestIndex])
            else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [
                    NSLocalizedDescriptionKey: "Abgeschlossene Aufnahme konnte keinem vorbereiteten Take zugeordnet werden."
                ])
            }
            switch target.verdict(on: context.authorization, takeEndedAt: endedAt) {
            case .keep: break
            case .ask where operatorDecided: break
            case .ask: throw ConsentExpiredAfterTake()
            case .refuse:
                throw RecordingFinalizationError.authorizationInactive(
                    "Die eingefrorene Aufnahmefreigabe ist bei der Finalisierung nicht mehr aktiv."
                )
            }
            guard target.mediaAssets.contains(where: {
                $0.id == target.takeManifests[manifestIndex].mediaAssetID
            }) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [
                    NSLocalizedDescriptionKey: "Medienmanifest und Aufnahme stimmen nicht überein."
                ])
            }
            _ = RecordingStateMachine.finalized(
                transactionID: context.manifest.id,
                metadata: metadata,
                finalRoute: runtimeStatus.audioRoute,
                canonicalFileName: context.canonicalURL.lastPathComponent,
                in: &target,
                at: Date()
            )
        }
    }

    func attachCaptureObservation(_ observation: CaptureObservation, for id: UUID) async {
        guard persistenceIsReady else { return }
        if session.id == id, !session.authorizes(.collection, at: observation.observedAt) {
            return
        }
        do {
            guard try await asyncStore.appendCaptureObservationIfAuthorized(
                observation,
                toSession: id,
                at: observation.observedAt
            ) else { return }
            applyCaptureObservation(observation, to: id)
            invalidateCachedPackages(for: id)
        } catch {
            lastStoreError = error.localizedDescription
        }
    }

    private func applyCaptureObservation(_ observation: CaptureObservation, to id: UUID) {
        guard session.id == id else { return }
        var updated = session
        if !updated.captureObservations.contains(where: { $0.id == observation.id }) {
            updated.captureObservations.append(observation)
        }
        updated.updatedAt = max(updated.updatedAt, observation.observedAt)
        replaceSession(updated)
    }

    func attachCodingSnapshot(_ snapshot: ResearchCodingSnapshot, for id: UUID, recordingIsActive: Bool) async {
        guard persistenceIsReady, recordingIsActive else { return }
        do {
            try await asyncStore.appendCodingSnapshot(snapshot, toSession: id)
            if session.id == id {
                var updated = session
                updated.appendCodingSnapshot(snapshot)
                replaceSession(updated)
            }
            invalidateCachedPackages(for: id)
        } catch {
            lastStoreError = error.localizedDescription
        }
    }
}
