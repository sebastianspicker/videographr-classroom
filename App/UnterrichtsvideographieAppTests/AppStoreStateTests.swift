import Foundation
import SessionCore
import XCTest

@testable import Unterrichtsvideographie

/// Rules of the active session: what may change while a take is open, and what happens to the
/// session when a neighbour is damaged, deleted or cannot be saved.
@MainActor
final class AppStoreStateTests: XCTestCase {
    private struct SaveFailure: Error {}

    // MARK: Consent and mode while a take is open

    func testConsentAndModeStayFixedWhileATakeIsOpen() async throws {
        let (appStore, _) = try await bootstrapped(sessionWithConsent())
        XCTAssertNil(appStore.settingsBlockerDE)
        addTake(.recording, to: appStore)
        let grants = appStore.session.consentGrants
        XCTAssertNotNil(appStore.settingsBlockerDE)
        XCTAssertFalse(appStore.updateConsentGrant(draft(scopes: [.collection, .localReflection, .secondaryUse])))
        XCTAssertFalse(appStore.activateExperimentalMode(protocol: protocolReference()))
        XCTAssertFalse(appStore.returnToEvidenceSafe())
        XCTAssertEqual(appStore.session.consentGrants, grants)
        XCTAssertEqual(appStore.session.operatingMode, .evidenceSafe)
        XCTAssertEqual(appStore.lastStoreError, appStore.settingsBlockerDE)
    }

    func testWithdrawalWorksEvenWhileATakeIsOpen() async throws {
        let (appStore, store) = try await bootstrapped(sessionWithConsent())
        addTake(.recording, to: appStore)
        appStore.withdrawConsent()
        XCTAssertFalse(appStore.session.authorizes(.collection))
        let flushed = await appStore.flushPendingChanges()
        XCTAssertTrue(flushed)
        let stored = try XCTUnwrap(store.load(id: appStore.session.id))
        XCTAssertNotNil(stored.consentGrants.first?.withdrawnAt)
    }

    func testFinishedTakeReleasesConsentAgain() async throws {
        let (appStore, _) = try await bootstrapped(sessionWithConsent())
        addTake(.finalized, to: appStore)
        XCTAssertTrue(appStore.updateConsentGrant(draft(scopes: [.collection, .localReflection, .secondaryUse])))
        XCTAssertTrue(appStore.session.authorizes(.secondaryUse))
    }

    // MARK: Deleting and switching

    func testDeletingTheActiveSessionDoesNotNeedASavableDraft() async throws {
        let (appStore, store) = try await bootstrapped(sessionWithConsent(), named("Andere"))
        let deleted = appStore.session.id
        appStore.persistenceWillStoreHook = { _ in throw SaveFailure() }
        appStore.edit { $0.title = "Nicht speicherbar" }
        appStore.deleteSessionAndMedia(deleted)
        try await eventually { appStore.session.id != deleted }
        XCTAssertNil(try store.load(id: deleted))
        XCTAssertEqual(appStore.saveState, .saved)
        XCTAssertEqual(appStore.allSessions.map(\.id), [appStore.session.id])
    }

    func testDeletingOpensTheNextSessionDespiteADamagedJournal() async throws {
        let next = named("Beschädigt")
        let (appStore, store) = try await bootstrapped(named("Aktiv"), next)
        try damageJournal(of: next.id, in: store)
        let deleted = appStore.session.id
        XCTAssertNotEqual(deleted, next.id)
        appStore.deleteSessionAndMedia(deleted)
        try await eventually { appStore.session.id == next.id }
        XCTAssertNotNil(appStore.journalProblemDE)
        appStore.edit { $0.title = "Weiter bearbeitet" }
        let flushed = await appStore.flushPendingChanges()
        XCTAssertTrue(flushed)
    }

    func testDeletingTheLastSessionLeavesAUsableNewOne() async throws {
        let (appStore, _) = try await bootstrapped(named("Einzige"))
        let deleted = appStore.session.id
        appStore.deleteSessionAndMedia(deleted)
        try await eventually { appStore.session.id != deleted }
        XCTAssertNil(appStore.lastStoreError)
        XCTAssertEqual(appStore.bootstrapState, .ready)
    }

    func testSelectingSavesTheDraftFirst() async throws {
        let other = named("Andere")
        let (appStore, store) = try await bootstrapped(named("Aktiv"), other)
        let first = appStore.session.id
        appStore.edit { $0.title = "Geändert" }
        appStore.select(other.id)
        try await eventually { appStore.session.id == other.id }
        XCTAssertEqual(try store.load(id: first)?.title, "Geändert")
    }

    // MARK: Messages and results that arrive late

    func testAnErrorSurvivesSavingAndListReloads() async throws {
        let (appStore, _) = try await bootstrapped(named("Aktiv"))
        appStore.lastStoreError = "Fehler"
        appStore.edit { $0.title = "Neu" }
        _ = await appStore.flushPendingChanges()
        await appStore.reloadListAsync()
        XCTAssertEqual(appStore.lastStoreError, "Fehler")
    }

    func testASaveErrorDisappearsWithTheNextSuccessfulSave() async throws {
        let (appStore, _) = try await bootstrapped(named("Aktiv"))
        appStore.persistenceWillStoreHook = { _ in throw SaveFailure() }
        appStore.edit { $0.title = "Neu" }
        _ = await appStore.flushPendingChanges()
        XCTAssertNotNil(appStore.lastStoreError)
        appStore.persistenceWillStoreHook = nil
        _ = await appStore.flushPendingChanges()
        XCTAssertNil(appStore.lastStoreError)
    }

    func testAnOlderStoredCopyNeverReplacesTypedText() async throws {
        let (appStore, store) = try await bootstrapped(named("Alt"))
        let older = try XCTUnwrap(store.load(id: appStore.session.id))
        appStore.edit { $0.title = "Neuer Titel" }
        _ = await appStore.flushPendingChanges()
        appStore.applyPersistedSession(older)
        XCTAssertEqual(appStore.session.title, "Neuer Titel")
    }

    func testATakeWhoseStateCouldNotBeStoredIsStillOffered() async throws {
        let (appStore, _) = try await bootstrapped(sessionWithConsent())
        let take = addTake(.recording, to: appStore)
        XCTAssertEqual(appStore.interruptedTakeCandidateIDs(in: appStore.session), [])
        appStore.recordingTransactionsOfThisLaunch.remove(take)
        XCTAssertEqual(appStore.interruptedTakeCandidateIDs(in: appStore.session), [take])
    }

    func testATakeOfADeletedSessionIsNotReportedAgainAndAgain() async throws {
        let (appStore, _) = try await bootstrapped(sessionWithConsent())
        let gone = RecordingTransaction(sessionID: UUID(), transactionID: UUID(), generation: 1)
        appStore.recordingTransactionsOfThisLaunch.insert(gone.transactionID)
        await appStore.keepUnresolvedTake(gone, reason: "test")
        XCTAssertEqual(appStore.takesToMarkAgain, [])
        XCTAssertFalse(appStore.recordingTransactionsOfThisLaunch.contains(gone.transactionID))
        appStore.takesToMarkAgain = [gone]
        await appStore.sceneDidBecomeActive()
        XCTAssertEqual(appStore.takesToMarkAgain, [])
        XCTAssertNil(appStore.lastStoreError)
    }

    func testAnUnstartedTakeThatCouldNotBeClosedDoesNotLockConsent() async throws {
        let (appStore, store) = try await bootstrapped(sessionWithConsent())
        let take = addTake(.prepared, to: appStore)
        try store.save(appStore.session)
        XCTAssertNotNil(appStore.settingsBlockerDE)
        appStore.takesToFailAgain[take] = (appStore.session.id, "Speicher voll")
        XCTAssertNil(appStore.settingsBlockerDE)

        await appStore.sceneDidBecomeActive()
        XCTAssertTrue(appStore.takesToFailAgain.isEmpty)
        XCTAssertEqual(try store.load(id: appStore.session.id)?.takeManifests.first?.effectiveLifecycleState, .failed)
    }

    // MARK: Lock

    func testATakeBeingSavedIsToldApartFromAFailedOne() async throws {
        let (appStore, _) = try await bootstrapped(sessionWithConsent())
        XCTAssertFalse(appStore.takeIsBeingSecured)
        let id = addTake(.recording, to: appStore)
        XCTAssertTrue(appStore.takeIsBeingSecured)
        appStore.takesToFailAgain[id] = (appStore.session.id, "Der Speicher ist voll.")
        XCTAssertFalse(appStore.takeIsBeingSecured)
    }

    @MainActor
    func testTypedEntriesWaitWhileAnotherSessionIsOpen() {
        let first = named("Erste"), second = sessionWithConsent()
        let interface = InterfaceState()
        interface.adopt(first)
        interface.consent.documentIdentifier = "EW-7"
        interface.researchProtocol.identifier = "P-9"
        interface.researchProtocol.isAcknowledged = true
        interface.adopt(second)
        XCTAssertEqual(interface.consent.documentIdentifier, "DOC")
        XCTAssertEqual(interface.researchProtocol.identifier, "")
        XCTAssertFalse(interface.researchProtocol.isAcknowledged)
        interface.adopt(first)
        XCTAssertEqual(interface.consent.documentIdentifier, "EW-7")
        XCTAssertEqual(interface.researchProtocol.identifier, "P-9")
    }

    @MainActor
    func testEveryDraftAndTheEditedNoteKeepTheirOwnPlace() {
        let interface = InterfaceState()
        interface.adopt(named("Sitzung"))
        interface.noteDrafts[.lessonGoals] = "Text"
        interface.annotationSelection = .moment(300_000)
        interface.focusedPrompt = .alternatives
        XCTAssertEqual(interface.annotationSelection, .followsPlayhead)
        interface.annotationSelection = .moment(700_000)

        interface.editedNoteID = UUID()
        interface.annotationSelection = .range(start: 1_000, end: 2_000)
        interface.focusedPrompt = .lessonGoals
        XCTAssertEqual(interface.annotationSelection, .range(start: 1_000, end: 2_000))
        interface.editedNoteID = nil
        XCTAssertEqual(interface.annotationSelection, .moment(300_000))

        interface.selectAsset(UUID())
        XCTAssertEqual(interface.annotationSelection, .followsPlayhead)
        interface.adopt(named("Andere"))
        XCTAssertFalse(interface.hasDraft)
    }

    func testLateAuthenticationDoesNotOpenALockedApp() async throws {
        let gate = AuthenticationGate()
        let access = OperatorAccessController { await gate.wait() }
        access.authenticateOnActivation()
        try await eventually { await gate.isWaiting }
        access.lock()
        await gate.finish(.granted)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(access.isUnlocked)
    }

    func testAuthenticationOpensAndLockCloses() async throws {
        let access = OperatorAccessController { .granted }
        access.authenticate()
        try await eventually { access.isUnlocked }
        access.lock()
        XCTAssertFalse(access.isUnlocked)
        let refused = OperatorAccessController { .refused("Abgebrochen") }
        refused.authenticate()
        try await eventually { refused.message?.contains("Abgebrochen") == true }
        XCTAssertFalse(refused.isUnlocked)
    }

    // MARK: Helpers

    private actor AuthenticationGate {
        private var continuation: CheckedContinuation<OperatorAuthenticationResult, Never>?
        var isWaiting: Bool { continuation != nil }

        func wait() async -> OperatorAuthenticationResult {
            await withCheckedContinuation { continuation = $0 }
        }

        func finish(_ result: OperatorAuthenticationResult) {
            continuation?.resume(returning: result)
            continuation = nil
        }
    }

    /// The first session becomes the active one.
    private func bootstrapped(_ sessions: CaptureSession...) async throws -> (AppStore, SessionStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("app-store-state-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(rootDirectory: root)
        for session in sessions { try store.save(session) }
        let appStore = AppStore(store: store, bootstrapMode: .deferred)
        await appStore.bootstrap()
        XCTAssertEqual(appStore.bootstrapState, .ready)
        appStore.select(sessions[0].id)
        try await eventually { appStore.session.id == sessions[0].id }
        return (appStore, store)
    }

    private func named(_ title: String) -> CaptureSession {
        var values = CaptureSession.Values()
        values.title = title
        return CaptureSession(values)
    }

    private func sessionWithConsent() -> CaptureSession {
        var session = named("Mit Freigabe")
        session.replaceConsentGrants(
            with: draft(scopes: [.collection, .localReflection]), at: Date().addingTimeInterval(-60)
        )
        return session
    }

    private func draft(scopes: Set<ConsentScope>) -> ConsentGrantDraft {
        ConsentGrantDraft(
            scopes: scopes, documentIdentifier: "DOC", documentVersion: "1",
            participantGroupPseudonym: "Gruppe", expiresAt: nil
        )
    }

    private func protocolReference() -> ResearchProtocolReference {
        ResearchProtocolReference(
            protocolIdentifier: "P-1", oversightReference: "Aufsicht", expiresAt: Date().addingTimeInterval(86_400)
        )
    }

    @discardableResult
    private func addTake(_ state: CaptureTakeLifecycleState, to appStore: AppStore) -> UUID {
        var values = CaptureTakeManifest.Values()
        values.sessionID = appStore.session.id
        values.lifecycleState = state
        let take = CaptureTakeManifest(values)
        var session = appStore.session
        session.takeManifests.append(take)
        appStore.replaceSession(session)
        appStore.recordingTransactionsOfThisLaunch.insert(take.id)
        return take.id
    }

    private func damageJournal(of id: UUID, in store: SessionStore) throws {
        let folder = store.rootDirectory.appendingPathComponent("Observations", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"kaputt\"\n".utf8).write(to: folder.appendingPathComponent("\(id.uuidString).jsonl"))
    }

    private func eventually(_ condition: () async -> Bool, line: UInt = #line) async throws {
        for _ in 0..<1_000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Condition was not met in time", line: line)
    }
}
