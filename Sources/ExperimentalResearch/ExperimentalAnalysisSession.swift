import Foundation
import GuidanceEngine
import SessionCore

/// Experimental-only temporal aggregation of unvalidated IPN/TIMSS/GTI rules.
/// Owns the smoothing windows; persistence and publication stay with the caller.
public struct ExperimentalAnalysisSession: Equatable, Sendable {
    /// Scene confidence below this keeps the aggregate coding as-is instead of re-contextualizing it.
    public static let sceneConfidenceThreshold = 0.35

    public struct Output: Equatable, Sendable {
        public let coding: PedagogicalCodingResult
        /// Temporally smoothed scene.
        public let scene: TeachingSceneAssessment
        public let snapshot: ResearchCodingSnapshot
    }

    private var codingWindow = PedagogicalCodingWindow(capacity: 8)
    private var sceneWindow = TeachingSceneWindow(capacity: 6)

    public init() {}

    public mutating func reset() {
        codingWindow.reset()
        sceneWindow.reset()
    }

    /// Advances the windows exactly once for a newly analyzed frame.
    public mutating func advance(
        with experimental: ExperimentalResearchResult,
        analysisFocus: CodingAnalysisFocus,
        provenance: ResearchArtifactProvenance
    ) -> Output {
        // Temporal scene smoothing is experimental-only and never changes direct observability.
        sceneWindow.push(experimental.scene)
        let smoothedScene = sceneWindow.aggregate() ?? experimental.scene
        let coding = smoothedCoding(from: experimental.coding, scene: smoothedScene)
        var snapshot = ResearchCodingSnapshot.from(
            coding: coding,
            scene: smoothedScene,
            analysisFocus: analysisFocus,
            provenance: provenance
        )
        if coding.sceneType != smoothedScene.sceneType {
            // The coding keeps its context when the scene is uncertain, but the snapshot stores the scene.
            snapshot.summaryDE = codingWindow.summaryDE(
                timss: coding.primaryTIMSS, gti: coding.primaryGTI,
                scene: smoothedScene.sceneType, layout: coding.layoutPattern
            )
        }
        return Output(coding: coding, scene: smoothedScene, snapshot: snapshot)
    }

    private mutating func smoothedCoding(
        from source: PedagogicalCodingResult,
        scene: TeachingSceneAssessment
    ) -> PedagogicalCodingResult {
        guard hasResearchCoding(source) else { return source }
        codingWindow.push(source)
        guard let aggregate = codingWindow.aggregate() else { return source }
        guard scene.confidence >= Self.sceneConfidenceThreshold else { return aggregate }
        let layout = scene.layoutPattern != .unknown ? scene.layoutPattern : aggregate.layoutPattern
        guard scene.sceneType != aggregate.sceneType || layout != aggregate.layoutPattern else { return aggregate }
        let assignments = PedagogicalCodingResult.Assignments(
            ipnDimensions: aggregate.ipnDimensions,
            timssActivities: aggregate.timssActivities,
            gtiDimensions: aggregate.gtiDimensions
        )
        let content = PedagogicalCodingResult.Content(
            assignments: assignments,
            primaryCodes: PedagogicalCodingResult.PrimaryCodes(
                timss: aggregate.primaryTIMSS,
                gti: aggregate.primaryGTI
            ),
            overallConfidence: aggregate.overallConfidence,
            // The stored text has to name the same scene as the stored field.
            summaryDE: codingWindow.summaryDE(
                timss: aggregate.primaryTIMSS, gti: aggregate.primaryGTI, scene: scene.sceneType, layout: layout
            )
        )
        let context = PedagogicalCodingResult.Context(
            sceneType: scene.sceneType,
            teachingSituation: aggregate.teachingSituation,
            layoutPattern: layout,
            analysisFocus: aggregate.analysisFocus
        )
        return PedagogicalCodingResult(.init(content: content, context: context))
    }

    private func hasResearchCoding(_ coding: PedagogicalCodingResult) -> Bool {
        coding.overallConfidence > 0
            || !coding.ipnDimensions.isEmpty
            || !coding.timssActivities.isEmpty
            || !coding.gtiDimensions.isEmpty
    }
}
