import Foundation

/// Field of view of the recording camera, which decides how far apart things in the frame are.
public struct GaussianLens: Equatable, Sendable {
    /// Assumed for recordings without lens data; phone video lies between about 24 and 32 mm.
    public static let assumedFocalLength35mm: Float = 30
    /// QuickTime key of the 35 mm equivalent, as the iPhone camera writes it.
    public static let metadataIdentifier = "mdta/com.apple.quicktime.camera.focal_length.35mm_equivalent"
    private static let plausibleFocalLengths: ClosedRange<Float> = 8...400
    /// Diagonal of a 36 mm × 24 mm frame, which the 35 mm equivalent refers to.
    private static let frameDiagonal: Float = 43.266_617

    /// Tangents of half the horizontal and half the vertical field of view.
    public let tangent: SIMD2<Float>

    /// `aspectRatio` is width by height of the upright frame. A missing or implausible focal
    /// length falls back to the assumed one.
    public init(aspectRatio: Float, focalLength35mm: Float? = nil) {
        let focal = focalLength35mm.flatMap { Self.plausibleFocalLengths.contains($0) ? $0 : nil } ?? Self.assumedFocalLength35mm
        let diagonal = (aspectRatio * aspectRatio + 1).squareRoot()
        tangent = SIMD2(aspectRatio, 1) / diagonal * (Self.frameDiagonal / (2 * focal))
    }

    /// Focal length as a share of the frame width.
    public var focalLengthPerWidth: Float { 1 / (2 * tangent.x) }

    /// The 35 mm equivalent of a horizontal field of view, as capture formats report it.
    public static func focalLength35mm(horizontalDegrees: Float, aspectRatio: Float) -> Float? {
        guard horizontalDegrees.isFinite, (1..<179).contains(horizontalDegrees), aspectRatio.isFinite, aspectRatio > 0 else { return nil }
        let halfWidth = tan(horizontalDegrees * .pi / 360)
        let halfDiagonal = halfWidth * (1 + 1 / (aspectRatio * aspectRatio)).squareRoot()
        let focal = frameDiagonal / (2 * halfDiagonal)
        return plausibleFocalLengths.contains(focal) ? focal : nil
    }
}
