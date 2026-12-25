import ExperimentalResearch
import MetalKit
import SwiftUI

struct GaussianMetalView: UIViewRepresentable {
    let result: GaussianFrameResult
    let camera: GaussianCamera
    let marksUncertainty: Bool
    let onFailure: (String) -> Void

    func makeCoordinator() -> GaussianMetalRenderer { GaussianMetalRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.colorPixelFormat = GaussianRenderer.targetFormat
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = context.coordinator
        view.accessibilityLabel = "Experimentelle Gaussian-Splat-Ansicht aus geschätzter relativer Tiefe. Schraffierte Bereiche wurden nicht aufgenommen."
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.onFailure = onFailure
        context.coordinator.update(result: result, camera: camera, marksUncertainty: marksUncertainty, view: view)
        // Avoid state mutation during SwiftUI's synchronous update pass.
        DispatchQueue.main.async { [coordinator = context.coordinator] in coordinator.reportFailure() }
    }

    static func dismantleUIView(_ view: MTKView, coordinator: GaussianMetalRenderer) {
        view.delegate = nil
        coordinator.clear()
        view.releaseDrawables()
    }
}

/// Connects the renderer to an on-demand MTKView. MTKView callbacks are confined to the main actor.
@MainActor
final class GaussianMetalRenderer: NSObject, MTKViewDelegate {
    private static let memoryMessage = "Für die Gaussian-Splat-Darstellung ist nicht genug Grafikspeicher verfügbar."

    private let renderer: GaussianRenderer?
    private(set) var failure: String?
    private var reportedFailure = false
    var onFailure: ((String) -> Void)?

    private var sceneID: UUID?
    private var scene: GaussianScene?
    private var camera = GaussianCamera()
    private var marksUncertainty = false
    /// View direction of the order in use, and whether a newer one is being sorted.
    private var orderForward = SIMD3<Float>(0, 0, 1)
    private var isSorting = false

    var device: MTLDevice? { renderer?.device }

    override init() {
        do {
            renderer = try GaussianRenderer()
        } catch GaussianRenderer.RendererError.unavailable {
            renderer = nil
            failure = "Die Perspektivansicht benötigt ein verfügbares Metal-Grafikgerät."
        } catch {
            renderer = nil
            failure = "Die Gaussian-Splat-Darstellung konnte auf diesem Gerät nicht vorbereitet werden."
        }
        super.init()
    }

    /// Reports a failure once, so repeated SwiftUI updates do not repeat it.
    func reportFailure() {
        guard let failure, !reportedFailure else { return }
        reportedFailure = true
        onFailure?(failure)
    }

    func update(result: GaussianFrameResult, camera: GaussianCamera, marksUncertainty: Bool, view: MTKView) {
        guard let renderer, failure == nil else { return }
        guard result.id != sceneID || camera != self.camera || marksUncertainty != self.marksUncertainty else { return }
        self.camera = camera
        self.marksUncertainty = marksUncertainty
        if result.id != sceneID {
            sceneID = result.id
            scene = result.scene
            orderForward = SIMD3(0, 0, 1)
            do {
                try renderer.load(result.scene, sourceImage: result.sourceImage, sourceOrder: result.sourceOrder)
            } catch {
                fail()
                return
            }
        }
        sortIfTurned(view)
        view.setNeedsDisplay()
    }

    /// Sorting a million splats takes longer than a frame, so it runs beside the drawing. Until it
    /// is done the last order stays in use, which small turns hardly show. The newest camera wins.
    private func sortIfTurned(_ view: MTKView) {
        let forward = GaussianViewFrame(camera: camera).forward
        guard !isSorting, forward != orderForward, let scene, let id = sceneID else { return }
        isSorting = true
        Task { [weak self, weak view] in
            let order = await Task.detached(priority: .userInitiated) { scene.drawOrder(forward: forward) }.value
            guard let self else { return }
            isSorting = false
            guard let view else { return }
            if sceneID == id, let renderer {
                do { try renderer.setOrder(order) } catch { fail(); reportFailure(); return }
                orderForward = forward
                view.setNeedsDisplay()
            }
            sortIfTurned(view)
        }
    }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated { view.setNeedsDisplay() }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { drawOnMain(in: view) }
    }

    private func drawOnMain(in view: MTKView) {
        guard let renderer, failure == nil, let drawable = view.currentDrawable else { return }
        do {
            let command = try renderer.draw(GaussianViewFrame(camera: camera), marksUncertainty: marksUncertainty,
                                            hatchPeriod: 10 * Float(view.contentScaleFactor), into: drawable.texture)
            command?.present(drawable)
            command?.commit()
        } catch {
            fail()
            reportFailure()
        }
    }

    private func fail() {
        failure = Self.memoryMessage
        clear()
    }

    func clear() {
        renderer?.clear()
        scene = nil
        sceneID = nil
    }
}
