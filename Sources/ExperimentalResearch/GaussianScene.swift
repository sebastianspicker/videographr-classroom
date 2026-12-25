import Foundation

/// What the renderer draws: the depth surface of the small model or the splats of SHARP.
public enum GaussianScene: Sendable {
    case surface(GaussianDepthSurface)
    case cloud(GaussianCloud)

    public var lens: GaussianLens {
        switch self {
        case let .surface(surface): return surface.lens
        case let .cloud(cloud): return cloud.lens
        }
    }

    /// Robust depth range in display units, for the position map.
    public var depthRange: ClosedRange<Float> {
        switch self {
        case .surface: return GaussianDepthSurface.nearestDepth...GaussianDepthSurface.farthestDepth
        case let .cloud(cloud): return cloud.depthRange
        }
    }

    public var splatCount: Int {
        switch self {
        case let .surface(surface): return surface.points.count
        case let .cloud(cloud): return cloud.splats.count
        }
    }

    /// Far-to-near indices for a view direction; moving the camera without turning it keeps them.
    public func drawOrder(forward: SIMD3<Float>) -> [UInt32] {
        switch self {
        case let .surface(surface): return surface.drawOrder(forward: forward)
        case let .cloud(cloud): return cloud.drawOrder(forward: forward)
        }
    }
}
