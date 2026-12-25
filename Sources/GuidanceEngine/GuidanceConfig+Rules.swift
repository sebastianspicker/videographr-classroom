import Foundation

/// Structure rules read by both the tips and the observability dimensions, so the two cannot disagree.
extension GuidanceConfig {
    func isBoardMissing(score: Double) -> Bool {
        score < boardMinScore
    }

    func isBoardQualityLow(_ cv: CVFeatures) -> Bool {
        guard cv.analysisSucceeded, cv.source != .heuristic else { return false }
        return cv.multiCueBoardQuality < minMultiCueBoardQuality && cv.boardConfidence >= boardMinScore
    }

    func arePeopleMissing(_ cv: CVFeatures) -> Bool {
        !cv.hasPeople && cv.personCoverage < minPersonCoverage
    }

    func arePeopleOffZone(_ cv: CVFeatures) -> Bool {
        guard !arePeopleMissing(cv), cv.personCoverage <= maxPersonCoverage else { return false }
        return cv.peopleSpatialUsefulness < minPeopleSpatialUsefulness
            || cv.personMidBandOccupancy < minPersonMidBandOccupancy
    }

    func isCoPresenceWeak(_ cv: CVFeatures) -> Bool {
        CVFeatureFusion.coPresenceScore(from: cv) < minPersonBoardCoPresence
    }

    func isObservationUnsteady(_ cv: CVFeatures) -> Bool {
        cv.hasStabilityEstimate && cv.observationStability < minObservationStability
    }
}
