import Foundation

/// Device attitude sample from CoreMotion (or synthetic test input).
/// Angles are in degrees. Pitch: camera elevation, positive = camera tilted up (more ceiling).
/// Roll: in-plane horizon error relative to the mount orientation (0 = level).
/// Both derive from gravity; see `init(gravityX:gravityY:gravityZ:mount:yawDegrees:)`.
public struct OrientationSample: Equatable, Sendable {
    public var pitchDegrees: Double
    public var rollDegrees: Double
    public var yawDegrees: Double

    public init(pitchDegrees: Double, rollDegrees: Double, yawDegrees: Double = 0) {
        self.pitchDegrees = pitchDegrees
        self.rollDegrees = rollDegrees
        self.yawDegrees = yawDegrees
    }
}

/// Aggregated metrics extracted from a live (or synthetic) video frame.
/// All normalized scores are in 0...1 unless noted.
public struct FrameMetrics: Equatable, Sendable {
    public typealias Values = FrameMetrics

    public var averageLuminance = 0.5
    public var topBandLuminance = 0.5
    public var bottomBandLuminance = 0.5
    public var leftBandLuminance = 0.5
    public var rightBandLuminance = 0.5
    public var boardRegionScore = 0.0
    /// Share of very bright pixels in the top fifth of the image; not a detection of a ceiling.
    public var ceilingFraction = 0.15
    /// Share of dark pixels in the bottom fifth of the image; not a detection of a floor.
    public var floorFraction = 0.12
    public var backlightScore = 0.0
    public var horizontalBrightnessImbalance = 0.0
    /// Edge-region brightness distance from mid-tone (0...1); not a detection of empty image areas.
    public var emptyEdgeFraction = 0.1
    /// Global contrast (95th minus 5th luminance percentile).
    public var globalContrast = 0.35
    /// Variance of mid-band luminance (structure / texture in interaction zone).
    public var midBandVariance = 0.02
    /// Horizontal edge energy (simple gradient magnitude mean) - board edges / desks.
    public var edgeEnergy = 0.08
    /// Fraction of pixels near white (highlight clipping risk).
    public var clippedHighlightFraction = 0.02
    /// Fraction of pixels near black (shadow crushing).
    public var clippedShadowFraction = 0.02

    public init() {}

    public init(_ values: Values) {
        self = values
    }
}

public enum GuidanceSeverity: Int, Comparable, Sendable {
    case ok = 0
    case info = 1
    case warning = 2
    case critical = 3

    public static func < (lhs: GuidanceSeverity, rhs: GuidanceSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum GuidanceCategory: String, Sendable, CaseIterable {
    case orientation
    case composition
    case blackboard
    case ceiling
    case backlight
    case general
    case interaction
    case motion
    case people
    case audio
}

public struct GuidanceTip: Equatable, Identifiable, Sendable {
    public typealias Values = (
        id: String,
        category: GuidanceCategory,
        severity: GuidanceSeverity,
        message: String,
        actionHint: String
    )

    public var id: String
    public var category: GuidanceCategory
    public var severity: GuidanceSeverity
    public var message: String
    public var actionHint: String

    public init(_ values: Values) {
        id = values.id
        category = values.category
        severity = values.severity
        message = values.message
        actionHint = values.actionHint
    }
}

/// Full live understanding input: orientation + frame metrics + optional CV + motion.
public struct GuidanceInput: Equatable, Sendable {
    public typealias Values = GuidanceInput

    public var orientation: OrientationSample
    public var frame: FrameMetrics
    public var cv = CVFeatures.empty
    public var motion = MotionMetrics.stable
    /// False when the device delivers no attitude data; orientation and motion are then not evaluated.
    public var motionAvailable = true

    public init(orientation: OrientationSample, frame: FrameMetrics) {
        self.orientation = orientation
        self.frame = frame
    }

    public init(_ values: Values) {
        self = values
    }
}

public struct GuidanceResult: Equatable, Sendable {
    public var tips: [GuidanceTip]
    /// Direct capture measurements, never pedagogical or research conclusions.
    public var observability: CaptureObservabilityAssessment

    public init(
        tips: [GuidanceTip],
        observability: CaptureObservabilityAssessment = CaptureObservabilityAssessment(dimensions: [])
    ) {
        self.tips = tips.sorted {
            $0.severity == $1.severity ? $0.id < $1.id : $0.severity > $1.severity
        }
        self.observability = observability
    }
}

/// Whole-percent text for a 0...1 measure; a non-finite or absurd value reads as unavailable instead of trapping.
public func percentText(_ value: Double) -> String {
    guard value.isFinite, abs(value) <= 1_000 else { return "– %" }
    return "\(Int((value * 100).rounded())) %"
}
