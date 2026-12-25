import AVFoundation
import CoreVideo
import SessionCore
import SwiftUI
import UIKit
import XCTest

@testable import Unterrichtsvideographie

/// Renders every area in the sizes people use. The images are attached for review and are no pixel
/// goldens; the assertions make an empty, stuck or mixed-up screen fail.
///
/// `TEST_RUNNER_SNAPSHOT_DIR=<folder> xcodebuild test …` also writes the images as PNG files.
final class ScreenRenderingTests: XCTestCase {
    private struct Screen {
        enum Page { case area(Destination), sharing }
        enum Device: Hashable { case phone, phoneLandscape, pad }

        let name: String
        let page: Page
        var device = Device.phone
        var style = UIUserInterfaceStyle.light
        var type = DynamicTypeSize.large
        var scrollsToEnd = false

        var size: CGSize {
            switch device {
            case .phone: CGSize(width: 390, height: 844)
            case .phoneLandscape: CGSize(width: 844, height: 390)
            case .pad: CGSize(width: 1_024, height: 768)
            }
        }
    }

    private static let screens = [
        Screen(name: "redesign-ipad-setup", page: .area(.setup), device: .pad),
        Screen(name: "redesign-ipad-setup-dark", page: .area(.setup), device: .pad, style: .dark),
        Screen(name: "redesign-ipad-live-unavailable", page: .area(.live), device: .pad),
        Screen(name: "redesign-ipad-reflection", page: .area(.reflect), device: .pad),
        Screen(name: "redesign-ipad-export", page: .sharing, device: .pad),
        Screen(name: "redesign-ipad-export-outcome", page: .sharing, device: .pad, scrollsToEnd: true),
        Screen(name: "redesign-ipad-reference", page: .area(.learn), device: .pad),
        Screen(name: "redesign-iphone-setup", page: .area(.setup)),
        Screen(name: "redesign-iphone-live", page: .area(.live)),
        Screen(name: "redesign-iphone-landscape-live", page: .area(.live), device: .phoneLandscape),
        Screen(name: "redesign-iphone-reflection", page: .area(.reflect)),
        Screen(name: "redesign-iphone-reflection-dark", page: .area(.reflect), style: .dark),
        Screen(name: "redesign-iphone-notes", page: .area(.reflect), scrollsToEnd: true),
        Screen(name: "redesign-iphone-export", page: .sharing),
        Screen(name: "redesign-iphone-reference", page: .area(.learn)),
        Screen(name: "redesign-iphone-info", page: .area(.info)),
        Screen(name: "redesign-accessibility-setup", page: .area(.setup), type: .accessibility3),
        Screen(name: "redesign-accessibility-live", page: .area(.live), type: .accessibility3),
        Screen(name: "redesign-accessibility-reflection", page: .area(.reflect), type: .accessibility3)
    ]

    @MainActor
    func testEveryAreaShowsItsContent() async throws {
        let appStore = try await storeWithLesson()
        var rendered: [(name: String, content: RenderedContent)] = []
        for screen in Self.screens {
            let content = try await render(screen, appStore: appStore)
            for other in rendered where other.content.pixels == content.pixels {
                XCTFail("\(screen.name) looks exactly like \(other.name).")
            }
            rendered.append((screen.name, content))
        }
    }

    @MainActor
    func testANewSessionShowsWhereToBegin() async throws {
        let appStore = AppStore(store: SessionStore(rootDirectory: try makeRoot()), bootstrapMode: .deferred)
        await appStore.bootstrap()
        _ = try await render(Screen(name: "redesign-iphone-empty", page: .area(.reflect)), appStore: appStore)
        _ = try await render(Screen(name: "redesign-iphone-empty-setup", page: .area(.setup)), appStore: appStore)
    }

    func testAnEmptyScreenIsRecognised() throws {
        let size = CGSize(width: 390, height: 844)
        func content(_ draw: @escaping (CGContext) -> Void) throws -> RenderedContent {
            try XCTUnwrap(RenderedContent(UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.black.setFill()
                draw(context.cgContext)
            }))
        }
        XCTAssertFalse(try content { _ in }.isPresent)
        // A spinner or a single short line is not the content of a page.
        XCTAssertFalse(try content { $0.fillEllipse(in: CGRect(x: 180, y: 400, width: 30, height: 30)) }.isPresent)
        let page = try content { context in
            for line in 0..<14 { context.fill(CGRect(x: 20, y: 80 + line * 50, width: 300, height: 9)) }
        }
        XCTAssertTrue(page.isPresent)
        XCTAssertNotEqual(page.pixels, try content { _ in }.pixels)
    }

    // MARK: Rendering

    @MainActor
    private func render(_ screen: Screen, appStore: AppStore) async throws -> RenderedContent {
        let interface = InterfaceState()
        interface.adopt(appStore.session)
        interface.selectAsset(appStore.session.mediaAssets.first?.id)
        interface.focusedPrompt = .studentLearningEvidence
        interface.annotationAuthor = "LK-07"
        interface.operatorPseudonym = "LK-07"
        interface.playbackMilliseconds = 1_062_000
        let liveStore = LiveStore(appStore: appStore)
        defer { liveStore.stop() }

        let page: AnyView
        switch screen.page {
        case let .area(destination):
            interface.destination = destination
            page = AnyView(RootTabView())
        case .sharing:
            page = AnyView(ReflectView(initialSection: .metadata))
        }
        let host = UIHostingController(rootView: page
            .environmentObject(appStore)
            .environmentObject(liveStore)
            .environment(interface)
            .environment(\.horizontalSizeClass, screen.device == .pad ? .regular : .compact)
            .environment(\.colorScheme, screen.style == .dark ? .dark : .light)
            .dynamicTypeSize(screen.type))
        host.overrideUserInterfaceStyle = screen.style

        let bounds = CGRect(origin: .zero, size: screen.size)
        let window = UIWindow(frame: bounds)
        window.overrideUserInterfaceStyle = screen.style
        let container = UIViewController()
        window.rootViewController = container
        container.addChild(host)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        host.view.autoresizingMask = []
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        var (image, content) = try await settledImage(of: host.view, bounds: bounds)
        if screen.scrollsToEnd {
            let scrollView = try XCTUnwrap(
                scrollViews(in: host.view).max { $0.contentSize.height < $1.contentSize.height },
                "\(screen.name) has nothing to scroll."
            )
            let end = scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
            scrollView.setContentOffset(CGPoint(x: 0, y: max(-scrollView.adjustedContentInset.top, end)), animated: false)
            (image, content) = try await settledImage(of: host.view, bounds: bounds)
        }

        XCTAssertTrue(content.isPresent, "\(screen.name) is almost empty: \(content.share) of it differs from the background.")
        XCTAssertFalse(liveStore.isRecording, "Rendering never starts a take.")
        let attachment = XCTAttachment(image: image)
        attachment.name = screen.name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], !folder.isEmpty {
            let file = URL(fileURLWithPath: folder).appendingPathComponent("\(screen.name).png")
            try XCTUnwrap(image.pngData()).write(to: file)
        }
        return content
    }

    /// Waits until the page has content and stops changing. A preview that keeps moving is taken as
    /// it is after three seconds.
    @MainActor
    private func settledImage(of view: UIView, bounds: CGRect) async throws -> (UIImage, RenderedContent) {
        func take() throws -> (UIImage, RenderedContent) {
            view.frame = bounds
            view.setNeedsLayout()
            view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: bounds.size).image { _ in
                view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            return (image, try XCTUnwrap(RenderedContent(image)))
        }
        let clock = ContinuousClock()
        let start = clock.now
        var last = try take()
        while clock.now - start < .seconds(10) {
            try await Task.sleep(for: .milliseconds(200))
            let next = try take()
            let isStill = next.1.pixels == last.1.pixels
            last = next
            if next.1.isPresent, isStill || clock.now - start > .seconds(3) { break }
        }
        return last
    }

    @MainActor
    private func scrollViews(in view: UIView) -> [UIScrollView] {
        (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
    }

    // MARK: Lesson

    @MainActor
    private func storeWithLesson() async throws -> AppStore {
        let root = try makeRoot()
        let store = SessionStore(rootDirectory: root)
        var session = SyntheticLesson.session()
        let notes = session.evidenceAnnotations
        session.evidenceAnnotations = []
        try store.save(session)

        let source = root.appendingPathComponent("Unterricht.mp4")
        try await SyntheticLesson.writeVideo(to: source, frameSeconds: SyntheticLesson.seconds / 30)
        var asset = try store.importMedia(from: source, into: session.id)
        let metadata = try await MediaInspector().inspect(url: source)
        XCTAssertEqual(metadata.codec, "avc1")
        asset.durationMilliseconds = metadata.durationMilliseconds
        asset.sha256 = metadata.sha256
        asset.codec = metadata.codec
        asset.resolution = metadata.resolution
        asset.frameRate = metadata.frameRate
        XCTAssertEqual(Double(asset.durationMilliseconds ?? 0), SyntheticLesson.seconds * 1_000, accuracy: 1_000)
        session.mediaAssets = [asset]
        session.evidenceAnnotations = notes.map {
            var note = $0
            note.mediaAssetID = asset.id
            return note
        }
        try store.save(session)
        try store.commitImportedMedia(asset, toSession: session.id)

        let appStore = AppStore(store: store, bootstrapMode: .deferred)
        await appStore.bootstrap()
        XCTAssertNil(appStore.lastStoreError)
        XCTAssertEqual(appStore.session.evidenceAnnotations.count, notes.count)
        XCTAssertEqual(appStore.session.mediaAssets.map(\.id), [asset.id])
        return appStore
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenRenderingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
}

/// A small copy of a rendered screen and how much of it is not background.
struct RenderedContent {
    /// Red, green and blue of 96 columns, in steps coarse enough to ignore rounding.
    let pixels: [UInt8]
    let share: Double

    /// Below this, only a spinner, a title or a bar is visible.
    var isPresent: Bool { share > 0.04 }

    init?(_ image: UIImage) {
        guard let source = image.cgImage, source.width > 0 else { return nil }
        let width = 96, height = max(1, source.height * width / source.width)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        var pixels: [UInt8] = []
        var counts: [Int: Int] = [:]
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let color = bytes[index..<(index + 3)].map { $0 >> 4 }
            pixels += color
            counts[Int(color[0]) << 8 | Int(color[1]) << 4 | Int(color[2]), default: 0] += 1
        }
        self.pixels = pixels
        share = 1 - Double(counts.values.max() ?? 0) / Double(width * height)
    }
}

/// An invented lesson. No recording, person or school is behind it.
enum SyntheticLesson {
    struct WriterUnavailable: Error {}

    static let seconds: Double = 2_648

    static func session() -> CaptureSession {
        func note(_ prompt: ReflectionPromptID, _ start: Int64, _ end: Int64, _ text: String) -> EvidenceAnnotation {
            var values = EvidenceAnnotation.Values()
            values.promptIdentifier = prompt.rawValue
            values.mediaAssetID = UUID()
            values.startMilliseconds = start * 1_000
            values.endMilliseconds = end * 1_000
            values.note = text
            values.authorPseudonym = "LK-07"
            return EvidenceAnnotation(values)
        }
        var export = ExportEvent.Values()
        export.operatorPseudonym = "LK-07"
        export.operatorAuthenticationMethod = "deviceOwnerAuthentication"
        export.includedScopes = [.collection, .localReflection, .secondaryUse, .externalSharing]
        export.fileDigests = ["session.json": "synthetic"]
        export.shareActivityIdentifier = "system-share"
        export.status = .completed

        var context = SessionContext.Values()
        context.subject = "Mathematik"
        context.gradeLevel = "6"
        context.lessonGoal = "Brüche mit verschiedenen Nennern vergleichen"
        context.schoolOrSite = "Beispielschule"

        var values = CaptureSession.Values()
        values.title = "Brüche vergleichen"
        values.plannedDurationMinutes = 45
        values.context = SessionContext(context)
        values.consentGrants = [grant(scopes: [.collection, .localReflection, .secondaryUse, .externalSharing])]
        values.evidenceAnnotations = [
            note(.lessonGoals, 159, 159, "Das Ziel steht an der Tafel und wird vorgelesen."),
            note(.studentLearningEvidence, 580, 815, "Partnerarbeit mit Bruchstreifen"),
            note(.studentLearningEvidence, 980, 1_125, "Begründung an der Tafel, warum 3/4 größer als 2/3 ist"),
            note(.studentLearningEvidence, 1_880, 1_880, "Fehlvorstellung bei 5/8"),
            note(.instructionalStrategies, 1_271, 1_642, "Zwei Lösungswege werden verglichen."),
            note(.alternatives, 2_100, 2_100, "Hier hätte eine Austauschphase gepasst.")
        ]
        values.exportEvents = [ExportEvent(export)]
        return CaptureSession(values)
    }

    static func grant(scopes: Set<ConsentScope>) -> ConsentGrant {
        var values = ConsentGrant.Values()
        values.scopes = scopes
        values.documentIdentifier = "EW-2026-07"
        values.documentVersion = "2"
        values.participantGroupPseudonym = "Gruppe Birke"
        values.grantedAt = Date().addingTimeInterval(-60)
        return ConsentGrant(values)
    }

    /// Thirty frames, one second long by default. A lesson of any length stays as small.
    static func writeVideo(to url: URL, frameSeconds: Double = 1.0 / 30, gaussianPattern: Bool = false) async throws {
        let size = CGSize(width: 320, height: 180)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: size.width,
                AVVideoHeightKey: size.height
            ]
        )
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: size.width,
                kCVPixelBufferHeightKey as String: size.height
            ]
        )
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        guard writer.startWriting() else {
            XCTFail(writer.error?.localizedDescription ?? "Synthetic writer could not start.")
            throw WriterUnavailable()
        }
        writer.startSession(atSourceTime: .zero)
        func time(_ frame: Int) -> CMTime { CMTime(seconds: Double(frame) * frameSeconds, preferredTimescale: 600) }

        for frame in 0..<30 {
            guard let buffer = makePixelBuffer(from: adaptor, size: size, frame: frame, gaussianPattern: gaussianPattern) else {
                writer.cancelWriting()
                XCTFail("Synthetic video frame could not allocate a pixel buffer")
                throw WriterUnavailable()
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while !input.isReadyForMoreMediaData, ContinuousClock.now < deadline, writer.status == .writing {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard writer.status == .writing, input.isReadyForMoreMediaData else {
                let failure = writer.error?.localizedDescription ?? "writer status \(writer.status.rawValue)"
                writer.cancelWriting()
                XCTFail("Synthetic video writer did not accept frame \(frame) within its bounded readiness deadline: \(failure).")
                throw WriterUnavailable()
            }
            guard adaptor.append(buffer, withPresentationTime: time(frame)) else {
                let failure = writer.error?.localizedDescription ?? "unknown writer error"
                writer.cancelWriting()
                XCTFail("Synthetic test-pattern frame \(frame) could not be appended: \(failure)")
                throw WriterUnavailable()
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: time(30))
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "Synthetic test video did not complete.")
        guard writer.status == .completed else { throw WriterUnavailable() }
    }

    private static func makePixelBuffer(
        from adaptor: AVAssetWriterInputPixelBufferAdaptor,
        size: CGSize,
        frame: Int,
        gaussianPattern: Bool
    ) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let width = Int(size.width)
        let height = Int(size.height)
        let pixels = baseAddress.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * rowBytes + x * 4
                if gaussianPattern {
                    // Same spatial gradients/checker as the actual-model macOS smoke;
                    // two repeated colours alone can yield a correctly rejected flat depth map.
                    pixels[index] = (x / 20 + y / 20).isMultiple(of: 2) ? 220 : 30
                    pixels[index + 1] = UInt8(y * 255 / height)
                    pixels[index + 2] = UInt8(x * 255 / width)
                } else {
                    let light = ((x / 32) + (y / 30) + frame / 10).isMultiple(of: 2)
                    pixels[index] = light ? 72 : 36       // blue
                    pixels[index + 1] = light ? 116 : 64  // green
                    pixels[index + 2] = light ? 164 : 92  // red
                }
                pixels[index + 3] = 255
            }
        }
        return buffer
    }
}
