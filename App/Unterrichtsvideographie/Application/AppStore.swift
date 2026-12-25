import Combine
import Foundation
import GuidanceEngine
import SessionCore
import SwiftUI
import UIKit

/// App-wide active capture session and asynchronous local persistence.
@MainActor
final class AppStore: ObservableObject {
    enum BootstrapState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    enum BootstrapMode {
        case automatic
        case deferred
    }

    enum SaveState: Equatable {
        case saved
        case unsaved
        case saving
        case failed(String)

        var titleDE: String {
            switch self {
            case .saved: return "Gespeichert"
            case .unsaved: return "Ungespeicherte Änderungen"
            case .saving: return "Speichert…"
            case let .failed(message): return "Speicherfehler: \(message)"
            }
        }
    }

    struct PreparedRecording: Sendable {
        let sessionID: UUID
        let transactionID: UUID
        let url: URL
        let stagedURL: URL
        let authorization: CaptureAuthorizationSnapshot
        let plannedDurationMinutes: Int
    }

    struct PreparedExport: Identifiable, Equatable, Sendable {
        let id: UUID
        let sessionID: UUID
        let packageURL: URL
    }

    struct MediaImport: Equatable {
        let sessionID: UUID
        let fileName: String
        var isCancelling = false
    }

    struct RecordingPreparation {
        let transactionID: UUID
        let readiness: SessionReadiness
        let overrideReason: String
        let operatorPseudonym: String
        let runtimeStatus: CaptureRuntimeStatus
    }

    @Published private(set) var session: CaptureSession
    @Published var allSessions: [CaptureSession] = []
    @Published var saveState: SaveState = .saved
    @Published var studyPackageURL: URL?
    /// The last failed action. Stays until it is dismissed or the next action starts.
    @Published var lastStoreError: String?
    /// What startup repaired or kept. Information, not a fault.
    @Published var startupNotices: [String] = []
    /// Session files that could not be read when the list was last loaded.
    @Published var listingProblems: [String] = []
    /// Notices the operator closed. The list is read again on every return to the app.
    var dismissedListingProblems: Set<String> = []
    /// Damaged sessions and videos without a session, offered for deletion in the list.
    @Published var unreadableItems: [UnreadableStoreItem] = []
    /// Nil when the active session's journals could not be read at all.
    @Published private(set) var journalStatus: SessionJournalStatus? = SessionJournalStatus()
    /// Interrupted takes of the active session that wait for the operator's decision.
    @Published private(set) var unresolvedTakeIDs: [UUID] = []
    @Published var mediaImport: MediaImport?
    @Published var isPreparingExport = false
    /// Export whose share sheet is open. Kept here because the views disappear when the app locks.
    @Published var preparedExport: PreparedExport?
    @Published private(set) var bootstrapState: BootstrapState = .loading
    @Published private(set) var mediaURLs: [UUID: URL] = [:]

    let store: SessionStore
    /// The narrow persistence capability handed to the capture boundary for recording artifacts.
    var recordingArtifacts: any RecordingArtifactSecuring { store }
    let readiness = ReadinessAggregator()

    let asyncStore: SessionStoreAsync
    let mediaInspector = MediaInspector()
    let packageWriter = StudyPackageWriter()
    var autosaveTask: Task<Void, Never>?
    var bootstrapTask: Task<Void, Never>?
    var bootstrapIsRunning = false
    var editRevision = 0
    var savedRevision = 0
    var activeSessionGeneration = 0
    /// Loading takes different lengths of time; only the latest request to open a session may do so.
    private var latestSwitch = 0
    var persistenceOperationSequence = 0
    var latestAppliedPersistenceOperation = 0
    var persistenceWillStoreHook: (@MainActor @Sendable (Int) async throws -> Void)?
    var persistenceDidStoreHook: (@MainActor @Sendable (Int) async -> Void)?
    var mediaResolutionSignature: [UUID: String] = [:]
    /// Takes prepared in this process; only takes from an earlier process count as interrupted.
    var recordingTransactionsOfThisLaunch: Set<UUID> = []
    /// Takes of this launch whose files or records were out of reach, usually behind the device lock.
    var takesToMarkAgain: [RecordingTransaction] = []
    /// Takes that never recorded anything but could not be closed as failed, for example on a full disk.
    var takesToFailAgain: [UUID: (sessionID: UUID, reason: String)] = [:]
    var sceneIsInBackground = false
    var isPreparingTake = false
    var lastSaveError: String?
    var importTask: Task<Void, Never>?
    /// Packages whose share sheet vanished without a result; the receiving app may still be copying.
    var abandonedPackageURLs: [URL] = []

    init(store: SessionStore? = nil, bootstrapMode: BootstrapMode = .automatic) {
        let store = store ?? Self.defaultStore()
        self.store = store
        self.asyncStore = SessionStoreAsync(store: store)
        self.session = Self.makeSession(buildProvenance: BuildProvenanceFactory.capture(for: .evidenceSafe))
        if session.buildProvenance == nil, session.takeManifests.isEmpty {
            session.buildProvenance = BuildProvenanceFactory.capture(for: session.operatingMode)
        }
        if case .automatic = bootstrapMode {
            bootstrapTask = Task { [weak self] in
                await self?.bootstrap()
            }
        }
    }

    deinit {
        autosaveTask?.cancel()
        bootstrapTask?.cancel()
    }

    func bootstrap() async {
        guard !bootstrapIsRunning else { return }
        bootstrapIsRunning = true
        bootstrapState = .loading
        lastStoreError = nil
        startupNotices = []
        defer { bootstrapIsRunning = false }
        SpokenAudioCheckModel.cleanupAbandonedFiles()
        do {
            async let packageReconciliation: Void = packageWriter.reconcileStartupArtifacts()
            let result = try await asyncStore.bootstrapPersistence()
            await packageReconciliation
            applyListing(result.listing)
            applyReconciliationStatus(result.recordingReconciliation)
            applyPersistenceReconciliationStatus(result.persistenceReconciliation)
            await activate(
                result.activeSession ?? Self.makeSession(buildProvenance: BuildProvenanceFactory.capture(for: .evidenceSafe)),
                journalStatus: result.activeSession == nil ? SessionJournalStatus() : result.activeSessionJournalStatus
            )
            bootstrapState = .ready
        } catch {
            let message = error.localizedDescription
            bootstrapState = .failed(message)
            lastStoreError = message
        }
    }

    var persistenceIsReady: Bool { bootstrapState == .ready }

    /// Makes `next` the active session. The previous draft must already be saved or given up.
    func activate(_ next: CaptureSession, journalStatus: SessionJournalStatus?) async {
        var next = next
        if next.buildProvenance == nil, next.takeManifests.isEmpty {
            next.buildProvenance = BuildProvenanceFactory.capture(for: next.operatingMode)
        }
        session = next
        self.journalStatus = journalStatus
        activeSessionGeneration &+= 1
        editRevision = 0
        savedRevision = 0
        saveState = .saved
        studyPackageURL = nil
        replaceMediaURLs([:])
        mediaResolutionSignature = [:]
        await refreshMediaURLs()
        await refreshUnresolvedTakes()
        // The app may have ended between storing a withdrawal and deleting its take.
        if next.hasOpenTake { await discardWithdrawnTakes(sessionID: next.id) }
    }

    /// Reads a session for activation. Unreadable journals cost their histories, not the session.
    func loadForActivation(_ id: UUID) async throws -> (session: CaptureSession, journalStatus: SessionJournalStatus?)? {
        if let loaded = try? await asyncStore.loadWithJournalStatus(id: id) {
            return (loaded.session, loaded.journalStatus)
        }
        return try await asyncStore.loadMetadataOnly(id: id).map { ($0, nil) }
    }

    func refreshUnresolvedTakes() async {
        let sessionID = session.id
        let pending = await pendingInterruptedTakeIDs()
        guard session.id == sessionID else { return }
        unresolvedTakeIDs = pending
    }

    /// What is missing from the active session's measurement history, or nil.
    var journalProblemDE: String? {
        guard let journalStatus else {
            return "Die Messprotokolle dieser Sitzung sind nicht lesbar. Video und Notizen sind davon nicht betroffen."
        }
        return journalStatus.localizedDescription
    }

    func replaceMediaURLs(_ resolved: [UUID: URL]) {
        mediaURLs = resolved
    }

    func cacheMediaURL(_ url: URL, for assetID: UUID, in resolvedSession: CaptureSession) {
        mediaURLs[assetID] = url
        mediaResolutionSignature = mediaSignature(for: resolvedSession)
    }

    func mediaSignature(for candidate: CaptureSession) -> [UUID: String] {
        candidate.mediaAssets.reduce(into: [:]) { signature, asset in
            signature[asset.id] = asset.relativePath
        }
    }

    /// The only edit path for the active draft: applies the mutation, then marks it dirty.
    func edit(_ mutate: (inout CaptureSession) -> Void) {
        mutate(&session)
        markDirty()
    }

    /// Swaps in a hydrated, loaded or persisted session without marking it dirty.
    func replaceSession(_ session: CaptureSession) {
        self.session = session
    }

    /// A form binding whose writes go through `edit(_:)`.
    func binding<Value>(_ keyPath: WritableKeyPath<CaptureSession, Value>) -> Binding<Value> {
        Binding(
            get: { self.session[keyPath: keyPath] },
            set: { value in self.edit { $0[keyPath: keyPath] = value } }
        )
    }

    /// Marks the active draft dirty and coalesces edits into one background save.
    func markDirty() {
        guard persistenceIsReady else { return }
        session.updatedAt = Date()
        editRevision &+= 1
        saveState = .unsaved
        studyPackageURL = nil
        invalidateCachedPackages(for: session.id)
        scheduleAutosave(delayNanoseconds: 650_000_000)
    }

    /// Immediately schedules persistence for the current setup form.
    func save() {
        guard persistenceIsReady else { return }
        if savedRevision == editRevision { markDirty() }
        scheduleAutosave(delayNanoseconds: 0)
    }

    @discardableResult
    func flushPendingChanges() async -> Bool {
        guard persistenceIsReady else { return false }
        let pendingAutosave = autosaveTask
        pendingAutosave?.cancel()
        autosaveTask = nil
        if let pendingAutosave {
            await pendingAutosave.value
        }
        while savedRevision < editRevision {
            let revision = editRevision
            guard await persistCurrentSession(
                revision: revision,
                generation: activeSessionGeneration
            ) else { return false }
        }
        return true
    }

    /// Why consent and mode are fixed right now, or nil. A take is bound to the grants and mode it
    /// started with; replacing them before it is attached would read as a withdrawal and delete it.
    var settingsBlockerDE: String? {
        let openTakes = session.takeManifests
            .filter { RecordingStateMachine.isFinalizable($0) && takesToFailAgain[$0.id] == nil }
        if isPreparingTake || openTakes.contains(where: { recordingTransactionsOfThisLaunch.contains($0.id) }) {
            return "Freigaben und Modus lassen sich ändern, sobald die Aufnahme gesichert ist."
        }
        guard !openTakes.isEmpty else { return nil }
        return "Eine unterbrochene Aufnahme ist an diese Freigaben gebunden. "
            + "Entscheiden Sie in der Reflexion zuerst, ob Sie sie übernehmen oder verwerfen."
    }

    /// Documents consent. Earlier grants stay in the record as withdrawn.
    @discardableResult
    func updateConsentGrant(_ draft: ConsentGrantDraft) -> Bool {
        changeSettings { $0.replaceConsentGrants(with: draft, at: Date()) }
    }

    /// Whether the file of a take of this launch is still being checked and saved.
    var takeIsBeingSecured: Bool {
        session.takeManifests.contains {
            RecordingStateMachine.isFinalizable($0) && takesToFailAgain[$0.id] == nil && !unresolvedTakeIDs.contains($0.id)
        }
    }

    /// Withdrawal is possible at any time, and takes without a place in the session go with it: one that
    /// is still being saved is refused and deleted, an interrupted one as soon as the withdrawal is stored.
    func withdrawConsent() {
        guard persistenceIsReady else { return }
        edit { $0.withdrawConsentGrants(at: Date()) }
        scheduleAutosave(delayNanoseconds: 0)
        let sessionID = session.id
        Task {
            guard await flushPendingChanges() else { return }
            await discardWithdrawnTakes(sessionID: sessionID)
        }
    }

    @discardableResult
    func activateExperimentalMode(protocol reference: ResearchProtocolReference) -> Bool {
        changeSettings { $0.activateExperimentalMode(protocol: reference) }
    }

    @discardableResult
    func returnToEvidenceSafe() -> Bool {
        changeSettings { $0.returnToEvidenceSafe() }
    }

    private func changeSettings(_ mutate: (inout CaptureSession) -> Void) -> Bool {
        guard persistenceIsReady else { return false }
        if let settingsBlockerDE {
            lastStoreError = settingsBlockerDE
            return false
        }
        edit(mutate)
        scheduleAutosave(delayNanoseconds: 0)
        return true
    }

    /// Adds a note, or replaces the one with the same ID at its place.
    func saveAnnotation(_ annotation: EvidenceAnnotation) {
        edit { session in
            if let index = session.evidenceAnnotations.firstIndex(where: { $0.id == annotation.id }) {
                session.evidenceAnnotations[index] = annotation
            } else {
                session.evidenceAnnotations.append(annotation)
            }
        }
    }

    @discardableResult
    func removeAnnotation(id: EvidenceAnnotation.ID) -> RemovedNote? {
        var removed: RemovedNote?
        edit { removed = $0.removeNote(id: id) }
        return removed
    }

    func restoreAnnotation(_ removed: RemovedNote) {
        edit { $0.restore(removed) }
    }

    /// Resolves a protected media file without exposing the repository to views.
    func resolvedMediaURL(for asset: SessionMediaAsset, sessionID: UUID) async -> URL? {
        try? await asyncStore.validatedMediaURL(for: asset, sessionID: sessionID)
    }

    private func beginSwitch() -> Int {
        latestSwitch += 1
        return latestSwitch
    }

    func newSession() {
        guard persistenceIsReady else { return }
        lastStoreError = nil
        let request = beginSwitch()
        Task { [weak self] in
            guard let self, await self.flushPendingChanges(), request == self.latestSwitch else { return }
            await self.activate(
                Self.makeSession(buildProvenance: BuildProvenanceFactory.capture(for: .evidenceSafe)),
                journalStatus: SessionJournalStatus()
            )
            self.markDirty()
            _ = await self.flushPendingChanges()
        }
    }

    func select(_ id: UUID) {
        guard persistenceIsReady else { return }
        lastStoreError = nil
        let request = beginSwitch()
        Task { [weak self] in
            guard let self, await self.flushPendingChanges() else { return }
            do {
                let loaded = try await self.loadForActivation(id)
                guard request == self.latestSwitch else { return }
                guard let loaded else {
                    self.lastStoreError = "Die ausgewählte Sitzung wurde nicht gefunden."
                    return
                }
                await self.activate(loaded.session, journalStatus: loaded.journalStatus)
            } catch {
                self.lastStoreError = error.localizedDescription
            }
        }
    }

    func evaluateReadiness(visual: GuidanceResult, audio: AudioLevelSample) -> SessionReadiness {
        readiness.evaluate(session: session, visual: visual, audioSample: audio)
    }

}
