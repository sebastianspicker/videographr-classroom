import Foundation
import Metal

/// Compiles the production shaders and pipelines. Exit code 2 means that there is no GPU.
@main struct MetalSmoke {
    @MainActor static func main() throws {
        do {
            let renderer = try GaussianRenderer()
            print("PASS: production shaders and pipelines compiled on", renderer.device.name)
        } catch GaussianRenderer.RendererError.unavailable {
            print("SKIP: No Metal device")
            exit(2)
        }
    }
}
