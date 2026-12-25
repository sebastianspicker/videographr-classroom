import Foundation
import GuidanceEngine

/// The layout already combines count, arrangement and board cues, so each layout has one scene.
func classify(_ input: SceneInput) -> (TeachingSceneType, Double) {
    guard input.peopleN > 0 else {
        return input.hasBoard ? (.boardOnly, min(0.95, 0.55 + input.effectiveBoard * 0.4)) : (.emptyOrUnusable, 0.85)
    }
    switch input.layout {
    case .frontalRows: return (.boardCentricFrontal, 0.78)
    case .presentationFocus: return presentationCandidate(input)
    case .dyadClose: return (.dialoguePair, 0.74)
    case .multiCluster: return (.multiPersonGroup, 0.76)
    case .circleLike: return (.circleDiscussion, 0.8)
    case .sparseSpread: return (.experimentSpread, 0.72)
    case .wholeRoomDense: return (.wholeRoomOverview, 0.72)
    case .seatworkScattered: return (.individualSeatwork, 0.68)
    case .unknown, .empty: return (.emptyOrUnusable, 0.85)
    }
}

/// One person at the board: the planned situation decides who that person probably is.
private func presentationCandidate(_ input: SceneInput) -> (TeachingSceneType, Double) {
    let expected = input.preset.expectedScenes
    if expected.contains(.studentAtBoard), input.co >= 0.55 {
        return (.studentAtBoard, min(0.9, 0.48 + input.co * 0.3 + input.textDensity * 0.12))
    }
    return expected.contains(.teacherDemonstration) ? (.teacherDemonstration, 0.74) : (.boardCentricFrontal, 0.72)
}
