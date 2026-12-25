import SessionCore
import XCTest

/// Rules other software and people rely on: the stored format, consent, and what a package contains.
/// Every value is invented, every file lives in a temporary folder, and only the public interface is used.
final class ContractTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    // MARK: Stored sessions

    func testAStoredSessionSurvivesARoundTrip() throws {
        let store = try makeStore()
        var session = session(scopes: [.collection])
        session.context.subject = "Physik"
        session.evidenceAnnotations = [note("Versuch wird aufgebaut")]
        try store.save(session)
        let loaded = try XCTUnwrap(store.load(id: session.id))
        XCTAssertEqual(loaded.schemaVersion, 3)
        XCTAssertEqual(loaded.context.subject, "Physik")
        XCTAssertEqual(loaded.evidenceAnnotations.map(\.note), ["Versuch wird aufgebaut"])
        XCTAssertEqual(loaded.consentGrants.map(\.id), session.consentGrants.map(\.id))
    }

    func testAnOldRecordOpensWithoutGainingConsent() throws {
        let json = """
        {
          "id": "00000000-0000-0000-0000-00000000C0DE", "title": "Alte Sitzung",
          "createdAt": "2024-05-06T07:08:09Z", "updatedAt": "2024-05-06T07:08:09Z",
          "purpose": "ownTeaching", "analysisIntent": "lessonAnalysis",
          "context": { "gradeLevel": "8", "lessonGoal": "", "notes": "", "schoolOrSite": "", "subject": "Chemie" },
          "consent": {
            "informedParticipantsAcknowledged": true, "secondaryUseAcknowledged": true, "storageResponsibilityAcknowledged": true
          },
          "reflection": { "alternatives": "", "instructionalStrategies": "", "lessonGoals": "", "studentLearningEvidence": "" }
        }
        """
        let session = try decoder().decode(CaptureSession.self, from: Data(json.utf8))
        XCTAssertEqual(session.schemaVersion, SessionSchema.currentVersion)
        XCTAssertEqual(session.context.subject, "Chemie")
        for scope in ConsentScope.allCases { XCTAssertFalse(session.authorizes(scope), scope.rawValue) }
    }

    func testARecordOfANewerVersionIsRefusedAndLeftAlone() throws {
        let store = try makeStore()
        let session = CaptureSession()
        try store.save(session)
        let url = store.rootDirectory.appendingPathComponent("\(session.id.uuidString).json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["schemaVersion"] = SessionSchema.currentVersion + 1
        let newer = try JSONSerialization.data(withJSONObject: json)
        try newer.write(to: url)
        XCTAssertThrowsError(try store.load(id: session.id)) { XCTAssertTrue($0 is NewerSessionVersion) }
        let listing = try store.listSessionsWithDiagnostics()
        XCTAssertEqual([listing.sessions.count, listing.failures.count, listing.unreadableItems.count], [0, 1, 0])
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    // MARK: Consent

    func testAPurposeIsAuthorizedOnlyWhileItsGrantIsCurrent() {
        var session = session(scopes: [.collection], expires: start.addingTimeInterval(60))
        XCTAssertTrue(session.authorizes(.collection, at: start))
        XCTAssertFalse(session.authorizes(.localReflection, at: start))
        XCTAssertFalse(session.authorizes(.collection, at: start.addingTimeInterval(60)))
        session.withdrawConsentGrants(at: start.addingTimeInterval(10))
        XCTAssertFalse(session.authorizes(.collection, at: start.addingTimeInterval(11)))
        XCTAssertNotNil(session.consentGrants.first?.withdrawnAt, "A withdrawal stays on record")
    }

    func testATakeIsKeptAskedAboutOrRefused() throws {
        var session = session(scopes: [.collection, .localReflection], expires: start.addingTimeInterval(600))
        let frozen = try XCTUnwrap(session.captureAuthorizationSnapshot(at: start))
        let end = start.addingTimeInterval(500)
        XCTAssertEqual(session.verdict(on: frozen, takeEndedAt: end, at: start.addingTimeInterval(550)), .keep)
        XCTAssertEqual(session.verdict(on: frozen, takeEndedAt: end, at: start.addingTimeInterval(650)), .ask)
        session.withdrawConsentGrants(at: start.addingTimeInterval(520))
        XCTAssertEqual(session.verdict(on: frozen, takeEndedAt: end, at: start.addingTimeInterval(550)), .refuse)
    }

    // MARK: Takes

    func testTheTimesOfATakeAreThoseOfTheRecording() {
        var session = CaptureSession()
        var asset = SessionMediaAsset.Values()
        asset.role = .ownRecorded
        asset.relativePath = "\(session.id.uuidString).mp4"
        var take = CaptureTakeManifest.Values()
        take.sessionID = session.id
        take.mediaAssetID = asset.id
        take.startedAt = start
        XCTAssertTrue(RecordingStateMachine.prepare(PreparedRecordingMutation(
            transactionID: take.id, asset: SessionMediaAsset(asset), decision: CaptureDecision(),
            manifest: CaptureTakeManifest(take), provenance: BuildProvenance(), preparedAt: start
        ), in: &session))
        let begin = start.addingTimeInterval(4), saved = start.addingTimeInterval(90_000)
        XCTAssertTrue(RecordingStateMachine.began(transactionID: take.id, in: &session, at: begin))
        XCTAssertTrue(RecordingStateMachine.finalized(
            transactionID: take.id,
            metadata: FinalizedMediaMetadata(durationMilliseconds: 60_000, sha256: "0", codec: nil, resolution: nil, frameRate: nil),
            finalRoute: "test", canonicalFileName: asset.relativePath, in: &session, at: saved
        ))
        XCTAssertEqual(session.takeManifests.map(\.startedAt), [begin])
        XCTAssertEqual(session.takeManifests.map(\.endedAt), [begin.addingTimeInterval(60)])
        XCTAssertEqual(session.takeManifests.map(\.finalizedAt), [saved])
    }

    // MARK: Packages

    func testAPackageOfTheStandardModeLeavesOutNamesAndResearch() throws {
        var session = session(scopes: Set(ConsentScope.allCases))
        var asset = SessionMediaAsset.Values()
        asset.originalFileName = "secret-name.mp4"
        session.mediaAssets = [SessionMediaAsset(asset)]
        var authorization = CaptureAuthorizationSnapshot.Values()
        authorization.researchProtocolIdentifier = "secret-protocol"
        var take = CaptureTakeManifest.Values()
        take.authorization = CaptureAuthorizationSnapshot(authorization)
        session.takeManifests = [CaptureTakeManifest(take)]
        session.experimentalProtocol = ResearchProtocolReference(
            protocolIdentifier: "secret-protocol", oversightReference: "secret-oversight", expiresAt: start
        )
        let content = String(decoding: try JSONEncoder().encode(StudyExportProjection.make(from: session).session), as: UTF8.self)
        XCTAssertTrue(content.contains("\"title\""))
        XCTAssertFalse(content.contains("secret"))
    }

    func testAPackageNeedsThePurposesOfItsContent() {
        var session = CaptureSession()
        XCTAssertEqual(StudyExportProjection.requiredScopes(for: session), [.collection, .secondaryUse, .externalSharing])
        session.evidenceAnnotations = [note("Partnerarbeit")]
        XCTAssertTrue(StudyExportProjection.requiredScopes(for: session).contains(.localReflection))
        session.operatingMode = .experimentalResearch
        XCTAssertTrue(StudyExportProjection.requiredScopes(for: session).contains(.researchProcessing))
        XCTAssertEqual(StudyExportManifest.schemaVersion, 4)
        XCTAssertEqual(StudyPackageContract.expectedPackageFiles.count, 5)
    }

    // MARK: Deleting

    func testDeletingASessionLeavesTheOthers() throws {
        let store = try makeStore()
        let deleted = CaptureSession(), kept = CaptureSession()
        for session in [deleted, kept] {
            try store.save(session)
            try Data("invented".utf8).write(to: store.prepareRecordingURL(for: session))
        }
        XCTAssertEqual(try store.deleteSessionAndMedia(id: deleted.id), 0)
        XCTAssertNil(try store.load(id: deleted.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try store.prepareRecordingURL(for: deleted).path))
        XCTAssertNotNil(try store.load(id: kept.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try store.prepareRecordingURL(for: kept).path))
    }

    // MARK: Helpers

    private func session(scopes: Set<ConsentScope>, expires: Date? = nil) -> CaptureSession {
        var grant = ConsentGrant.Values()
        grant.scopes = scopes
        grant.documentIdentifier = "Muster-1"
        grant.documentVersion = "1"
        grant.participantGroupPseudonym = "Gruppe M"
        grant.grantedAt = start.addingTimeInterval(-60)
        grant.expiresAt = expires
        var values = CaptureSession.Values()
        values.consentGrants = [ConsentGrant(grant)]
        return CaptureSession(values)
    }

    private func note(_ text: String) -> EvidenceAnnotation {
        var values = EvidenceAnnotation.Values()
        values.note = text
        values.authorPseudonym = "M-1"
        return EvidenceAnnotation(values)
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func makeStore() throws -> SessionStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("contract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return SessionStore(rootDirectory: folder)
    }
}
