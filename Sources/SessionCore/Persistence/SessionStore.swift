import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A malformed session file is reported without hiding other readable sessions.
public struct SessionStoreFileFailure: Equatable, Sendable {
    public let fileName: String
    public let errorDescription: String

    public init(fileName: String, errorDescription: String) {
        self.fileName = fileName
        self.errorDescription = errorDescription
    }
}

/// Result of a best-effort session listing. Directory access failures still throw.
public struct SessionStoreListing: Sendable {
    public let sessions: [CaptureSession]
    public let failures: [SessionStoreFileFailure]
    /// Damaged sessions and ownerless videos the operator may delete.
    public internal(set) var unreadableItems: [UnreadableStoreItem] = []

    public init(sessions: [CaptureSession], failures: [SessionStoreFileFailure]) {
        self.sessions = sessions
        self.failures = failures
    }
}

/// Complete journal lines that could not be decoded and are therefore missing from a loaded session.
/// Describes one read of the journal files and is never persisted.
public struct SessionJournalStatus: Equatable, Sendable {
    public let skippedObservationLines: Int
    public let skippedCodingSnapshotLines: Int

    public init(skippedObservationLines: Int = 0, skippedCodingSnapshotLines: Int = 0) {
        self.skippedObservationLines = skippedObservationLines
        self.skippedCodingSnapshotLines = skippedCodingSnapshotLines
    }

    public var isComplete: Bool { skippedObservationLines == 0 && skippedCodingSnapshotLines == 0 }

    /// Names each damaged journal with its number of unreadable lines, or nil if nothing is missing.
    public var localizedDescription: String? {
        let parts = [
            ("Beobachtungsjournal", skippedObservationLines),
            ("Kodierungsjournal", skippedCodingSnapshotLines)
        ].compactMap { name, count -> String? in
            guard count > 0 else { return nil }
            return count == 1 ? "Im \(name) ist 1 Zeile unlesbar." : "Im \(name) sind \(count) Zeilen unlesbar."
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// A session with its journal histories and what could not be read from them.
public struct LoadedCaptureSession: Equatable, Sendable {
    public let session: CaptureSession
    public let journalStatus: SessionJournalStatus

    public init(session: CaptureSession, journalStatus: SessionJournalStatus) {
        self.session = session
        self.journalStatus = journalStatus
    }
}

/// A recording artifact that reconciliation deliberately left in place.
public struct RecordingArtifactDiagnostic: Equatable, Hashable, Sendable {
    public let fileName: String
    public let reason: RecordingArtifactDiagnosticReason

    public init(fileName: String, reason: RecordingArtifactDiagnosticReason) {
        self.fileName = fileName
        self.reason = reason
    }
}

public enum RecordingArtifactDiagnosticReason: String, Equatable, Hashable, Sendable {
    case invalidReservedStagingName
    case invalidDeletionQuarantineName
    case artifactIsSymbolicLink
    case unsupportedArtifactType
    case canonicalRestoreDestinationOccupied
    case sessionMetadataMissing
    case sessionMetadataIsSymbolicLink
    case sessionMetadataInvalid
    case artifactPolicyInvalid
    case captureFinalizationPending
    case canonicalRecoveryAmbiguous
    case canonicalRollbackFailed
    case sessionMetadataUpdateFailed
    case stagingRemovalFailed
    case quarantineRestoreFailed
    case quarantineRemovalFailed
    case artifactAccessFailed
    case importCleanupFailed
    case journalRemovalFailed

    /// Non-sensitive German status text suitable for the local UI.
    public var localizedDescription: String {
        switch self {
        case .invalidReservedStagingName:
            return "Temporärer Aufnahmedateiname ist ungültig."
        case .invalidDeletionQuarantineName:
            return "Dateiname der unterbrochenen Medienbereinigung ist ungültig."
        case .artifactIsSymbolicLink:
            return "Aufnahmeartefakt ist ein symbolischer Link."
        case .unsupportedArtifactType:
            return "Aufnahmeartefakt ist keine reguläre Datei."
        case .canonicalRestoreDestinationOccupied:
            return "Zieldatei für die Wiederherstellung ist bereits belegt."
        case .sessionMetadataMissing:
            return "Zugehörige Sitzungsdatei fehlt."
        case .sessionMetadataIsSymbolicLink:
            return "Zugehörige Sitzungsdatei ist ein symbolischer Link."
        case .sessionMetadataInvalid:
            return "Zugehörige Sitzungsdatei ist ungültig."
        case .artifactPolicyInvalid:
            return "Lokale Schutz- und Backup-Richtlinie konnte nicht bestätigt werden."
        case .captureFinalizationPending:
            return "Aufnahmeabschluss ist nicht bestätigt und benötigt lokale Wiederherstellung."
        case .canonicalRecoveryAmbiguous:
            return "Aufnahmeartefakt konnte keiner eindeutigen Wiederherstellung zugeordnet werden."
        case .canonicalRollbackFailed:
            return "Ungültige abgeschlossene Aufnahme konnte nicht sicher zurückgerollt werden."
        case .sessionMetadataUpdateFailed:
            return "Sitzungsdatei konnte nicht sicher aktualisiert werden."
        case .stagingRemovalFailed:
            return "Unterbrochene temporäre Aufnahme konnte nicht bereinigt werden."
        case .quarantineRestoreFailed:
            return "Unterbrochene Medienbereinigung konnte nicht zurückgerollt werden."
        case .quarantineRemovalFailed:
            return "Unterbrochene Medienbereinigung konnte nicht abgeschlossen werden."
        case .artifactAccessFailed:
            return "Datei oder zugehörige Medien konnten bei diesem Start nicht geprüft werden."
        case .importCleanupFailed:
            return "Unterbrochener Videoimport konnte nicht bereinigt werden."
        case .journalRemovalFailed:
            return "Verwaistes Journal konnte nicht bereinigt werden."
        }
    }
}

/// Deterministic summary of bounded startup recovery inside `Recordings/`.
public struct RecordingArtifactReconciliationReport: Equatable, Sendable {
    public struct Values: Sendable {
        public var removedStagingFileNames: [String]
        /// Partial copies of cut-off imports; no recording is involved.
        public var removedImportStagingFileNames: [String] = []
        public var restoredQuarantineFileNames: [String] = []
        public var removedQuarantineFileNames: [String] = []
        /// Staged takes interrupted by termination, kept for an explicit operator decision.
        public var preservedInterruptedTakeFileNames: [String] = []
        public var relinkedSessionIDs: [UUID]
        public var alreadyLinkedSessionIDs: [UUID]
        public var diagnostics: [RecordingArtifactDiagnostic]

        public init(
            removedStagingFileNames: [String] = [],
            relinkedSessionIDs: [UUID] = [],
            alreadyLinkedSessionIDs: [UUID] = [],
            diagnostics: [RecordingArtifactDiagnostic] = []
        ) {
            self.removedStagingFileNames = removedStagingFileNames
            self.relinkedSessionIDs = relinkedSessionIDs
            self.alreadyLinkedSessionIDs = alreadyLinkedSessionIDs
            self.diagnostics = diagnostics
        }
    }

    public let removedStagingFileNames: [String]
    public let removedImportStagingFileNames: [String]
    public let restoredQuarantineFileNames: [String]
    public let removedQuarantineFileNames: [String]
    public let preservedInterruptedTakeFileNames: [String]
    public let relinkedSessionIDs: [UUID]
    public let alreadyLinkedSessionIDs: [UUID]
    public internal(set) var diagnostics: [RecordingArtifactDiagnostic]
    /// Sessions with an artifact that this launch had to leave alone. Their takes must not be closed
    /// as abandoned, because media of a failed take is removed at the next launch.
    var unsettledSessionIDs: Set<UUID> = []

    public init(_ values: Values = Values()) {
        removedStagingFileNames = values.removedStagingFileNames
        removedImportStagingFileNames = values.removedImportStagingFileNames
        restoredQuarantineFileNames = values.restoredQuarantineFileNames
        removedQuarantineFileNames = values.removedQuarantineFileNames
        preservedInterruptedTakeFileNames = values.preservedInterruptedTakeFileNames
        relinkedSessionIDs = values.relinkedSessionIDs
        alreadyLinkedSessionIDs = values.alreadyLinkedSessionIDs
        diagnostics = values.diagnostics
    }
}

/// Cleanup result for non-recording persistence artifacts. Unknown media is preserved.
public struct PersistenceArtifactReconciliationReport: Equatable, Sendable {
    public let removedOrphanJournalFileNames: [String]
    public let removedOrphanCodingJournalFileNames: [String]
    public let removedOrphanImportedFileNames: [String]
    public let diagnostics: [RecordingArtifactDiagnostic]
    /// Sessions named by a marker of a cut-off import. The markers are removed before the recording
    /// pass, which needs this to tell a partial copy from an interrupted recording.
    var interruptedImportSessionIDs: Set<UUID> = []

    public init(
        removedOrphanJournalFileNames: [String] = [],
        removedOrphanCodingJournalFileNames: [String] = [],
        removedOrphanImportedFileNames: [String] = [],
        diagnostics: [RecordingArtifactDiagnostic] = []
    ) {
        self.removedOrphanJournalFileNames = removedOrphanJournalFileNames
        self.removedOrphanCodingJournalFileNames = removedOrphanCodingJournalFileNames
        self.removedOrphanImportedFileNames = removedOrphanImportedFileNames
        self.diagnostics = diagnostics
    }
}

public enum SessionStoreError: Error, LocalizedError, Equatable, Sendable {
    case rootDirectoryIsSymbolicLink
    case sessionIdentifierMismatch
    case sessionMetadataIsSymbolicLink
    case recordingFileNameMismatch
    case unsafeRecordingRelativePath
    case recordingDirectoryIsSymbolicLink
    case observationDirectoryIsSymbolicLink
    case observationJournalIsSymbolicLink
    case observationJournalInvalid
    case codingSnapshotDirectoryIsSymbolicLink
    case codingSnapshotJournalIsSymbolicLink
    case codingSnapshotJournalInvalid
    case recordingFileIsSymbolicLink
    case recordingOutsideStore
    case invalidRecordingFileName
    case invalidReservedStagingFileName
    case recordingArtifactIsNotRegularFile
    case importedMediaSourceIsSymbolicLink
    case importedMediaSourceIsNotRegularFile
    case importedMediaSourceNotPermitted
    case importedMediaSourceMissing
    case importedMediaSourceUnreadable
    case importedMediaSourceIsEmpty
    case importedMediaSourceTooLarge
    case importedMediaInsufficientCapacity
    case importedMediaAlreadyCommitted
    case importedMediaNotReferenced
    case mediaFileMissing
    case mediaFileIsNotRegular
    case localArtifactPolicyMismatch
    case sessionMetadataRollbackFailed
    case sessionJournalsDamaged(SessionJournalStatus)

    public var errorDescription: String? {
        switch self {
        case .rootDirectoryIsSymbolicLink:
            return "Der Sitzungsspeicher ist ein symbolischer Link. Bitte den lokalen Speicherort prüfen."
        case .sessionIdentifierMismatch:
            return "Die Sitzungsdatei passt nicht zu ihrer Kennung und wurde nicht verwendet."
        case .sessionMetadataIsSymbolicLink:
            return "Die Sitzungsdatei ist ein symbolischer Link und wurde aus Sicherheitsgründen abgelehnt."
        case .recordingFileNameMismatch:
            return "Die Aufnahme gehört nicht eindeutig zu dieser Sitzung."
        case .unsafeRecordingRelativePath:
            return "Der gespeicherte Aufnahmepfad ist unsicher und wurde abgelehnt."
        case .recordingDirectoryIsSymbolicLink:
            return "Der Aufnahmeordner ist ein symbolischer Link. Bitte den lokalen Speicherort prüfen."
        case .observationDirectoryIsSymbolicLink:
            return "Der Beobachtungsordner ist ein symbolischer Link und wurde abgelehnt."
        case .observationJournalIsSymbolicLink:
            return "Das Beobachtungsjournal ist ein symbolischer Link und wurde abgelehnt."
        case .observationJournalInvalid:
            return "Das Beobachtungsjournal enthält einen ungültigen Eintrag."
        case .codingSnapshotDirectoryIsSymbolicLink:
            return "Der Kodierungsordner ist ein symbolischer Link und wurde abgelehnt."
        case .codingSnapshotJournalIsSymbolicLink:
            return "Das Kodierungsjournal ist ein symbolischer Link und wurde abgelehnt."
        case .codingSnapshotJournalInvalid:
            return "Das Kodierungsjournal enthält einen ungültigen Eintrag."
        case .recordingFileIsSymbolicLink:
            return "Die Aufnahme ist ein symbolischer Link und wurde aus Sicherheitsgründen abgelehnt."
        case .recordingOutsideStore:
            return "Die Aufnahme liegt außerhalb des geschützten Sitzungsspeichers."
        case .invalidRecordingFileName:
            return "Der Dateiname der Aufnahme entspricht nicht dem erwarteten Format."
        case .invalidReservedStagingFileName:
            return "Der temporäre Aufnahmedateiname entspricht nicht dem reservierten Format."
        case .recordingArtifactIsNotRegularFile:
            return "Das Aufnahmeobjekt ist keine reguläre Datei und wurde nicht verändert."
        case .importedMediaSourceIsSymbolicLink:
            return "Die zu importierende Mediendatei ist ein symbolischer Link und wurde abgelehnt."
        case .importedMediaSourceIsNotRegularFile:
            return "Die zu importierende Mediendatei ist keine reguläre MP4-Datei."
        case .importedMediaSourceNotPermitted:
            return "Für die zu importierende Mediendatei fehlt die Leseberechtigung."
        case .importedMediaSourceMissing:
            return "Die zu importierende Mediendatei wurde nicht gefunden."
        case .importedMediaSourceUnreadable:
            return "Die zu importierende Mediendatei konnte nicht geöffnet werden."
        case .importedMediaSourceIsEmpty:
            return "Die zu importierende Mediendatei ist leer."
        case .importedMediaSourceTooLarge:
            return "Die zu importierende Mediendatei ist zu groß. Sie darf höchstens 20 GB groß sein."
        case .importedMediaInsufficientCapacity:
            return "Für den Medienimport ist nicht genügend freier Speicher mit Sicherheitsreserve verfügbar."
        case .importedMediaAlreadyCommitted:
            return "Ein bereits in Sitzungsmetadaten verknüpftes Medium darf nicht als Import-Rollback gelöscht werden."
        case .importedMediaNotReferenced:
            return "Das importierte Medium ist in der Sitzung nicht verknüpft."
        case .mediaFileMissing:
            return "Die verknüpfte Mediendatei fehlt."
        case .mediaFileIsNotRegular:
            return "Die verknüpfte Mediendatei ist keine reguläre Datei."
        case .localArtifactPolicyMismatch:
            return "Die lokale Schutz- und Backup-Richtlinie der Aufnahme konnte nicht bestätigt werden."
        case .sessionMetadataRollbackFailed:
            return "Die vorherige Sitzungsdatei konnte nach einem Speicherfehler nicht sicher wiederhergestellt werden."
        case let .sessionJournalsDamaged(status):
            return [status.localizedDescription, "Aus unvollständigen Daten wird kein Forschungspaket erstellt."]
                .compactMap { $0 }
                .joined(separator: " ")
        }
    }
}

/// Local persistence for capture sessions (JSON files under Application Support / custom directory).
///
/// Thread-safe via a serial queue. No network: alpha keeps classroom metadata and coding
/// trails on-device for institutional control of identifiable media.
public final class SessionStore: @unchecked Sendable {
    internal enum PersistenceFaultPoint {
        case beforeCodingJournalDeletion
        case beforeDeletedMediaRemoval
        case afterImportPromotion
    }

    static let stagedRecordingPrefix = ".videographr-"
    static let deletionQuarantinePrefix = ".deleting-"
    static let movieExtension = ".mp4"
    static let observationDirectoryName = "Observations"
    static let codingSnapshotDirectoryName = "CodingSnapshots"
    static let importMarkerPrefix = ".videographr-import-"
    static let importMarkerSuffix = ".pending"
    // 120 minutes of five-second samples is 1,440 rows. These ceilings leave
    // ample room for rich, bounded observations while rejecting malformed or
    // adversarial JSONL before it can cause unbounded memory use.
    internal static let maximumObservationJournalBytes = 32 * 1_024 * 1_024
    internal static let maximumObservationLineBytes = 256 * 1_024
    internal static let maximumImportedMediaBytes: Int64 = 20 * 1_024 * 1_024 * 1_024
    static let importCopyBufferBytes = 1_024 * 1_024

    struct DeletionQuarantineIdentity {
        let sessionID: UUID
        let transactionID: UUID
        let mediaID: UUID
    }

    struct ImportedMediaTransaction {
        let transactionID: UUID
        let finalized: SessionMediaAsset
        let source: FileHandle
        let sourceSize: Int64
        let staging: URL
        let destination: URL
        let marker: URL
    }

    struct StartupSessionDecode {
        let data: Data
        let result: Result<CaptureSession, Error>
    }

    struct ActiveImportedMediaTransaction {
        let transaction: ImportedMediaTransaction
        var destinationIsOwned = false
    }

    /// Root folder containing `*.json` sessions and a `Recordings/` subdirectory.
    public let rootDirectory: URL
    let encoder: JSONEncoder
    let decoder: JSONDecoder
    let queue = DispatchQueue(label: "uv.session.store")
    var policyVerificationHook: ((URL) throws -> Void)?
    /// Test-only seam invoked after the source descriptor is open. The import
    /// always reads that descriptor, not the path, so path replacement cannot
    /// change the copied bytes after this point.
    var importSourceOpenedHook: (() throws -> Void)?
    /// Test-only seam for failure paths that otherwise depend on filesystem timing.
    var persistenceFaultHook: ((PersistenceFaultPoint) throws -> Void)?
    /// Test-only seam for deterministic occupied-import-destination checks.
    var importedMediaIDFactory: () -> UUID
    /// Test-only seam for file-attribute failures, which are not the same as a missing file.
    var fileAttributeHook: ((URL) throws -> Void)?
    /// Test-only seam that observes each actual decode of a session file.
    var sessionDecodeHook: ((URL) -> Void)?
    /// Size limits and free storage; replaced only by tests, which cannot fill a real volume.
    var importedMediaByteLimit = SessionStore.maximumImportedMediaBytes
    var journalByteLimit = SessionStore.maximumObservationJournalBytes
    var importCapacityOverride: Int64?
    /// Queue-confined; present only while `withStartupDecodeCache` runs.
    var startupSessionDecodes: [String: StartupSessionDecode]?
    /// Queue-confined reservations keep live imports distinct from abandoned crash artifacts.
    var activeImportedMediaTransactions: [UUID: ActiveImportedMediaTransaction] = [:]
    /// Queue-confined ID index avoids re-decoding the entire JSONL file for every long-take append.
    var observationIDsBySession: [UUID: Set<UUID>] = [:]
    var codingSnapshotIDsBySession: [UUID: Set<UUID>] = [:]

    /// - Parameter rootDirectory: Override for tests; default is Application Support.
    public init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            // Directory name keeps domain string for data-path stability; product brand is Videographr.
            self.rootDirectory = base.appendingPathComponent("Unterrichtsvideographie/Sessions", isDirectory: true)
        }
        self.encoder = SessionCoding.sessionFileEncoder()
        self.decoder = SessionCoding.decoder()
        self.policyVerificationHook = nil
        self.importSourceOpenedHook = nil
        self.persistenceFaultHook = nil
        self.importedMediaIDFactory = { UUID() }
        let rootAttributes = try? FileManager.default.attributesOfItem(atPath: self.rootDirectory.path)
        let rootType = rootAttributes?[.type] as? FileAttributeType
        if rootType != .typeSymbolicLink {
            try? FileManager.default.createDirectory(at: self.rootDirectory, withIntermediateDirectories: true)
        }
    }

}
