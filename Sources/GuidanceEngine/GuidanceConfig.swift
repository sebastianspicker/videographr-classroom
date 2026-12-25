/// Threshold configuration for classroom capture placement heuristics.
public struct GuidanceConfig: Equatable, Sendable {
    public var rollWarningDegrees = 5.0
    public var rollCriticalDegrees = 12.0
    public var pitchUpWarningDegrees = 12.0
    public var pitchUpCriticalDegrees = 22.0
    public var pitchDownWarningDegrees = -10.0
    /// Steep views down onto a bench or from raked seating are legitimate; from here on the image shows mostly floor.
    public var pitchDownCriticalDegrees = -40.0
    public var ceilingWarningFraction = 0.26
    public var ceilingCriticalFraction = 0.40
    public var floorWarningFraction = 0.28
    public var floorCriticalFraction = 0.42
    /// Camera pitch that has to agree before a bright top or dark bottom fifth becomes a warning.
    public var ceilingCorroborationPitchDegrees = 5.0
    public var floorCorroborationPitchDegrees = -5.0
    public var boardMinScore = 0.35
    public var boardTooHighY = 0.28
    public var boardTooLowY = 0.62
    public var backlightWarningScore = 0.45
    public var imbalanceWarning = 0.35
    public var emptyEdgeCritical = 0.38
    public var tooDarkLuminance = 0.18
    /// Below this average the image is nearly black and blocks readiness.
    public var nearBlackLuminance = 0.05
    public var tooBrightLuminance = 0.88
    public var maxHighlightClipFraction = 0.12
    public var minGlobalContrast = 0.18
    public var minEdgeEnergy = 0.02
    public var minPersonCoverage = 0.02
    /// Above this person coverage the frame is too close to judge the classroom context.
    public var maxPersonCoverage = 0.55
    public var maxSmoothedAngularSpeed = 12.0
    /// Minimum multi-cue board quality (aspect+geometry+edge+confidence) when CV ran.
    public var minMultiCueBoardQuality = 0.32
    /// Minimum spatial people signal used by the experimental actor rule.
    public var minPeopleSpatialUsefulness = 0.28
    /// Minimum mid-band occupancy of people for interaction-zone placement.
    public var minPersonMidBandOccupancy = 0.28
    /// Minimum person–board co-presence when both cues present.
    public var minPersonBoardCoPresence = 0.30
    /// Minimum multi-observation CV stability (Derry continuous takes without tip flicker).
    public var minObservationStability = 0.35

    public init() {}

    public static let `default` = GuidanceConfig()
}
