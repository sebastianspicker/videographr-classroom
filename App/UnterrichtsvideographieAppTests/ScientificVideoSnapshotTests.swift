import AVFoundation
import ExperimentalResearch
import MetalKit
import SessionCore
import SwiftUI
import UIKit
import XCTest

@testable import Unterrichtsvideographie

/// The experimental still perspective from the real generator to the hosted sheet, on a synthetic
/// recording. The generator test proves no pixels of the interface.
final class ScientificVideoSnapshotTests: XCTestCase {
    func testSharpComesFirstAndOnlyWithEnoughMemory() {
        let sharp = URL(fileURLWithPath: "/sharp"), depth = URL(fileURLWithPath: "/depth")
        let both = GaussianModels(urls: [.sharp: sharp, .depth: depth])
        XCTAssertEqual(both.usable(availableMemory: GaussianModels.sharpMemory).map(\.0), [.sharp, .depth])
        XCTAssertEqual(both.usable(availableMemory: GaussianModels.sharpMemory - 1).map(\.0), [.depth])
        XCTAssertTrue(GaussianModels(urls: [.sharp: sharp]).usable(availableMemory: 0).isEmpty)
        XCTAssertTrue(GaussianModels(urls: [:]).isEmpty)
        XCTAssertEqual(both.savingMemory.usable(availableMemory: .max).map(\.0), [.depth])
        XCTAssertEqual(GaussianModels(urls: [.sharp: sharp]).savingMemory.usable(availableMemory: .max).map(\.0), [.sharp])
        #if targetEnvironment(simulator)
        XCTAssertNil(GaussianModels.bundled.urls[.sharp], "The Simulator never offers SHARP.")
        #endif
    }

    /// Exercises the actual iOS pipeline without presenting content or depending on
    /// the host app's authentication dialog/scene activation. It proves no UI pixels.
    @MainActor
    func testGaussianProductionGeneratorProcessesSyntheticRecordingWithoutMediaMutation() async throws {
        let (appStore, playback, asset, url) = try await makeGaussianFixture()
        defer { playback.stop() }
        let request = try await prepareGaussianRequest(appStore, playback: playback, asset: asset, url: url)
        let models = GaussianModels.bundled.savingMemory
        let baseline = appStore.session
        let isAuthorized: @MainActor @Sendable () -> Bool = {
            appStore.session.id == request.sessionID
                && appStore.session.mediaAssets.contains { $0.id == request.assetID }
                && request.authorization?.matches(appStore.session) == true
                && GaussianExplorationPolicy.permits(appStore.session)
                && playback.matchesPausedFrame(url: request.mediaURL, time: request.time)
        }
        XCTAssertTrue(isAuthorized())
        let result = try await withThrowingTaskGroup(of: GaussianFrameResult.self) { group in
            group.addTask {
                try await GaussianFrameGenerator.generate(request, models: models, isAuthorized: isAuthorized)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(120))
                throw GaussianHostedTestError.generationTimedOut
            }
            defer { group.cancelAll() }
            let first = try await group.next()
            return try XCTUnwrap(first)
        }
        // Cancellation remains cooperative across native Core ML work; the group
        // waits for native cleanup rather than leaving a worker using deleted fixtures.
        XCTAssertTrue(isAuthorized())
        XCTAssertEqual(result.sourceImage.width, 320)
        XCTAssertEqual(result.sourceImage.height, 180)
        XCTAssertEqual(result.actualTime.seconds, request.time.seconds, accuracy: 1.0 / 30 + 0.001)
        XCTAssertEqual(result.model, .depth, "This test runs the depth model.")
        guard case let .surface(surface) = result.scene else { return XCTFail("The depth model builds a surface.") }
        XCTAssertEqual(surface.aspectRatio, 320.0 / 180, accuracy: 0.0001)
        XCTAssertEqual(surface.points.count, 518 * 392)
        XCTAssertEqual(result.sourceOrder.count, surface.points.count)
        XCTAssertTrue(surface.points.allSatisfy { point in
            [point.x, point.y, point.z, point.sigma, point.red, point.green, point.blue, point.opacity].allSatisfy(\.isFinite)
                && point.z > 0 && point.sigma > 0
                && [point.red, point.green, point.blue, point.opacity].allSatisfy { (0...1).contains($0) }
        })
        XCTAssertEqual(appStore.session.mediaAssets, baseline.mediaAssets)
        XCTAssertEqual(appStore.session.evidenceAnnotations, baseline.evidenceAnnotations)
        XCTAssertEqual(appStore.session.exportEvents, baseline.exportEvents)
        XCTAssertEqual(appStore.session.codingSnapshots, baseline.codingSnapshots)
        XCTAssertEqual(appStore.session.mediaAssets, [asset])
    }

    /// Real local-model generation, not an injected scene or an authentication bypass.
    /// Run on both phone and tablet destinations; each destination also renders Dynamic Type.
    @MainActor
    func testGaussianSheetRendersSyntheticRecordingAndDismissesOnConsentChange() async throws {
        try requireGaussianPresentationOptIn()
        let (appStore, playback, asset, url) = try await makeGaussianFixture()
        defer { playback.stop() }
        let presentation = GaussianHostedPresentation(playback: playback)
        presentation.request = try await prepareGaussianRequest(appStore, playback: playback, asset: asset, url: url)
        let (window, host) = try await mountGaussian(presentation, appStore: appStore)
        defer { window.isHidden = true; window.rootViewController = nil }
        try await waitForGaussian(presentation, host: host)

        let size = window.bounds.size
        attachGaussian(window, size: size, name: "gaussian-\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")")
        let metal = try XCTUnwrap(descendants(in: host.view.window ?? host.view).compactMap { $0 as? MTKView }.first)
        XCTAssertNotNil(metal.device)
        XCTAssertGreaterThan(metal.drawableSize.width, 0)
        XCTAssertGreaterThan(metal.drawableSize.height, 0)
        let renderer = try XCTUnwrap(metal.delegate as? GaussianMetalRenderer)
        XCTAssertNil(renderer.failure, "The real hosted Metal renderer must initialize successfully.")
        XCTAssertFalse(metal.isHidden)
        XCTAssertTrue(metal.convert(metal.bounds, to: window).intersects(window.bounds))
        // Opt-in test-only hold for a compositor screenshot; never enabled in the app.
        if let raw = ProcessInfo.processInfo.environment["GAUSSIAN_SNAPSHOT_HOLD_SECONDS"],
           let seconds = Double(raw), seconds > 0 {
            print("GAUSSIAN_COMPOSITOR_READY: generated sheet visible; holding for \(min(seconds, 120)) seconds")
            try await Task.sleep(for: .seconds(min(seconds, 120)))
        }

        presentation.dynamicType = .accessibility3
        await Task.yield()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        attachGaussian(window, size: size, name: "gaussian-accessibility3")
        XCTAssertEqual(presentation.generatedCount, 1, "Layout changes must not start another inference.")
        XCTAssertTrue(playback.matchesPausedFrame(url: url, time: try XCTUnwrap(presentation.request).time))

        // Replacing the grant also invalidates the frozen authorization identity.
        var regranted = appStore.session
        regranted.consentGrants = [SyntheticLesson.grant(scopes: [.collection, .localReflection, .researchProcessing])]
        appStore.replaceSession(regranted)
        try await assertGaussianDismissed(presentation, host: host)
        XCTAssertEqual(appStore.session.mediaAssets, [asset], "No generated scene is added as media.")
    }

    @MainActor
    func testGaussianSheetDismissesOnPausedClockChangeAndStaysOnMemoryWarning() async throws {
        try requireGaussianPresentationOptIn()
        let (appStore, playback, asset, url) = try await makeGaussianFixture()
        defer { playback.stop() }
        for memoryWarning in [false, true] {
            playback.seek(to: 400, durationMilliseconds: asset.durationMilliseconds)
            try await eventually("Synthetic seek must settle") { !playback.isSeeking }
            let presentation = GaussianHostedPresentation(playback: playback)
            presentation.request = try await prepareGaussianRequest(appStore, playback: playback, asset: asset, url: url)
            let (window, host) = try await mountGaussian(presentation, appStore: appStore)
            defer { window.isHidden = true; window.rootViewController = nil }
            try await waitForGaussian(presentation, host: host)
            if memoryWarning {
                NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
                try await eventually("A memory warning must drop the scene") { presentation.state == .unavailable }
                XCTAssertNotNil(host.presentedViewController, "The sheet stays open to say what happened")
            } else {
                playback.seek(to: 700, durationMilliseconds: asset.durationMilliseconds)
                try await assertGaussianDismissed(presentation, host: host)
            }
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func requireGaussianPresentationOptIn() throws {
        guard ProcessInfo.processInfo.environment["GAUSSIAN_PRESENTATION_TESTS"] == "1" else {
            throw XCTSkip("Manual foreground/LocalAuthentication prerequisite: set GAUSSIAN_PRESENTATION_TESTS=1 for real sheet checks.")
        }
    }

    @MainActor
    private func makeGaussianFixture() async throws -> (AppStore, ReflectionPlaybackModel, SessionMediaAsset, URL) {
        guard GaussianModels.bundled.urls[.depth] != nil else {
            if ProcessInfo.processInfo.environment["GAUSSIAN_REQUIRE_MODEL"] == "1" {
                XCTFail("The required pinned local model is not bundled.")
                throw GaussianHostedTestError.modelMissing
            }
            throw XCTSkip("Optional local model absent; prepare it to run real Gaussian presentation coverage.")
        }
        let root = try makeFixtureRoot()
        let store = SessionStore(rootDirectory: root)
        var session = SyntheticLesson.session()
        session.operatingMode = .experimentalResearch
        session.experimentalProtocol = ResearchProtocolReference(
            protocolIdentifier: "synthetic-gaussian-rendering", oversightReference: "hardware-free-test",
            expiresAt: Date().addingTimeInterval(3_600), disclosureAcknowledgedAt: Date()
        )
        session.consentGrants = [SyntheticLesson.grant(scopes: [.collection, .localReflection, .researchProcessing])]
        try store.save(session)
        let source = root.appendingPathComponent("synthetic-gaussian.mp4")
        try await SyntheticLesson.writeVideo(to: source, gaussianPattern: true)
        var asset = try store.importMedia(from: source, into: session.id)
        let metadata = try await MediaInspector().inspect(url: source)
        asset.durationMilliseconds = metadata.durationMilliseconds
        asset.sha256 = metadata.sha256
        asset.codec = metadata.codec
        asset.resolution = metadata.resolution
        asset.frameRate = metadata.frameRate
        session.mediaAssets = [asset]
        try store.save(session)
        try store.commitImportedMedia(asset, toSession: session.id)
        let appStore = AppStore(store: store, bootstrapMode: .deferred)
        await appStore.bootstrap()
        XCTAssertEqual(appStore.session.id, session.id)
        XCTAssertTrue(appStore.session.hasUsableExperimentalProtocol)
        XCTAssertTrue(appStore.session.authorizes(.localReflection))
        // Persisted JSON timestamps can differ in precision from freshly imported
        // values. Reuse the exact bootstrapped asset, not a pre-persistence copy.
        let loadedAsset = try XCTUnwrap(appStore.session.mediaAssets.first { $0.id == asset.id })
        XCTAssertEqual(loadedAsset.id, asset.id)
        XCTAssertEqual(appStore.session.mediaAssets, [loadedAsset])
        // The source remains synthetic; use its decodable URL with the committed asset identity.
        let playback = ReflectionPlaybackModel()
        playback.configure(url: source)
        try await eventually("Synthetic playback must be ready") { playback.player?.currentItem?.status == .readyToPlay }
        playback.seek(to: 400, durationMilliseconds: loadedAsset.durationMilliseconds)
        try await eventually("Synthetic seek must settle") { !playback.isSeeking }
        return (appStore, playback, loadedAsset, source)
    }

    @MainActor
    private func prepareGaussianRequest(
        _ appStore: AppStore, playback: ReflectionPlaybackModel, asset: SessionMediaAsset, url: URL
    ) async throws -> GaussianFrameRequest {
        let selection = GaussianLaunchPreparation.Selection(session: appStore.session, assetID: asset.id, mediaURL: url)
        return try await GaussianLaunchPreparation.prepare(
            selection: selection, persist: { await appStore.flushPendingChanges() },
            currentSelection: { .init(session: appStore.session, assetID: asset.id, mediaURL: url) },
            freeze: { playback.pauseForGaussianExploration() }
        )
    }

    @MainActor
    private func mountGaussian(
        _ presentation: GaussianHostedPresentation, appStore: AppStore
    ) async throws -> (UIWindow, UIViewController) {
        let size = UIDevice.current.userInterfaceIdiom == .pad
            ? CGSize(width: 1_024, height: 768) : CGSize(width: 390, height: 844)
        let host = UIHostingController(rootView: GaussianHostedTestView(presentation: presentation).environmentObject(appStore))
        print("GAUSSIAN_HOST_SCENES: app state \(UIApplication.shared.applicationState.rawValue), scenes \(UIApplication.shared.connectedScenes.map { $0.activationState.rawValue })")
        // Opt-in manual presentation runs allow time to dismiss native device
        // authentication even when Simulator launch itself is delayed.
        try await eventually("Hosted checks require an actually foreground-active scene", timeout: 180) {
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene && $0.activationState == .foregroundActive }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "Hosted checks require a foreground Simulator scene.")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.makeKeyAndVisible()
        XCTAssertTrue(window.isKeyWindow)
        XCTAssertFalse(window.isHidden)
        XCTAssertEqual(scene.activationState, .foregroundActive)
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        return (window, host)
    }

    @MainActor
    private func waitForGaussian(_ presentation: GaussianHostedPresentation, host: UIViewController) async throws {
        try await eventually("Real-model sheet must publish a generated result", timeout: 120) {
            presentation.state == .generated || presentation.state == .unavailable || presentation.state == .discarded
        }
        XCTAssertEqual(presentation.state, .generated)
        guard presentation.state == .generated else { throw GaussianHostedTestError.notGenerated }
        try await eventually("Sheet must be genuinely presented and contain Metal") {
            host.presentedViewController != nil && descendants(in: host.view.window ?? host.view).contains { $0 is MTKView }
        }
        host.presentedViewController?.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
    }

    @MainActor
    private func assertGaussianDismissed(_ presentation: GaussianHostedPresentation, host: UIViewController) async throws {
        try await eventually("Invalidation must discard the scene and actually dismiss the modal") {
            presentation.state == .discarded && presentation.didDismiss && host.presentedViewController == nil
        }
        XCTAssertNil(presentation.request)
        XCTAssertEqual(presentation.generatedCount, 1)
    }

    @MainActor
    private func eventually(_ description: String, timeout: TimeInterval = 15, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition(), description)
        if !condition() { throw GaussianHostedTestError.timedOut }
    }

    @MainActor
    private func descendants(in view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants(in: $0) } }

    @MainActor
    private func attachGaussian(_ window: UIWindow, size: CGSize, name: String) {
        window.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        XCTAssertEqual(image.size, size)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func makeFixtureRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScientificVideoSnapshotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
}

private enum GaussianHostedTestError: Error { case timedOut, generationTimedOut, modelMissing, notGenerated }

@MainActor
private final class GaussianHostedPresentation: ObservableObject {
    @Published var request: GaussianFrameRequest?
    @Published var dynamicType = DynamicTypeSize.large
    var state: GaussianPresentationState?
    var generatedCount = 0
    var didDismiss = false
    let playback: ReflectionPlaybackModel

    init(playback: ReflectionPlaybackModel) { self.playback = playback }

    func observe(_ next: GaussianPresentationState) {
        state = next
        if next == .generated { generatedCount += 1 }
    }
}

@MainActor
private struct GaussianHostedTestView: View {
    @ObservedObject var presentation: GaussianHostedPresentation

    var body: some View {
        Text("Synthetische Aufnahme · Hosted Test")
            .sheet(item: $presentation.request, onDismiss: { presentation.didDismiss = true }) { request in
                GaussianExplorationSheet(
                    request: request,
                    isCurrent: { presentation.playback.matchesPausedFrame(url: request.mediaURL, time: request.time) },
                    onPresentationState: presentation.observe
                )
                // A real foreground UIWindowScene is asserted by the host. A standalone
                // UIHostingController does not inherit the app's SwiftUI scene environment.
                .environment(\.scenePhase, .active)
                .dynamicTypeSize(presentation.dynamicType)
                .presentationDetents([.large])
                .presentationCompactAdaptation(.none)
            }
    }
}
