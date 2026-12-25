import Foundation

/// Pure, testable capture observability guidance. It reports direct camera,
/// frame, CV, and motion signals without interpreting teaching or research quality.
public struct GuidanceEngine: Sendable {
    public var config: GuidanceConfig

    public init(config: GuidanceConfig = .default) {
        self.config = config
    }

    public func evaluate(_ input: GuidanceInput) -> GuidanceResult {
        let observability = CaptureObservabilityAssessment.assess(input, config: config)
        return evidenceSafeResult(tips: captureTips(input), observability: observability)
    }

    private func captureTips(_ input: GuidanceInput) -> [GuidanceTip] {
        var tips = input.motionAvailable ? orientationTips(input.orientation) : []
        // Without attitude data no pitch can corroborate the bright-top or dark-bottom signal.
        tips += ceilingAndFloorTips(input.motionAvailable ? input.orientation : nil, frame: input.frame)
        tips += blackboardTips(input.cv)
        tips += backlightTips(input.frame)
        tips += compositionTips(input.frame)
        tips += exposureStructureTips(input.frame)
        tips += peopleCVTips(input.cv)
        if input.motionAvailable { tips += motionTips(input.motion) }
        return withoutOppositeTilts(tips)
    }
}
