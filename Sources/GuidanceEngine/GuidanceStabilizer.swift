import Foundation

/// Holds tips and dimension statuses still while a value hovers around a limit.
public struct GuidanceStabilizer: Sendable {
    private static let appearAfter: TimeInterval = 1
    private static let disappearAfter: TimeInterval = 2
    private static let statusAfter: TimeInterval = 1

    /// Tips that differ only in strength share one state, so that hovering between them hides neither.
    private struct TipState: Sendable {
        var tip: GuidanceTip
        var isShown = false
        var presentSince: Date?
        var firstRun: Int?
        var absentSince: Date?
        /// When the shown strength was last reported.
        var confirmedAt: Date
    }

    private struct DimensionState: Sendable {
        var shown: CaptureObservabilityDimension
        var pending: (status: CaptureObservabilityDimension.Status, since: Date, run: Int?)?
    }

    private static let recognitionCategories: Set<GuidanceCategory> = [.blackboard, .people, .interaction]
    private static let recognitionDimensions: Set<String> = ["writingSurface", "actors", "coPresence", "signalStability"]

    private var tips: [String: TipState] = [:]
    private var dimensions: [String: DimensionState] = [:]

    public init() {}

    /// `recognitionRun` counts the runs of the image recognition. One run is repeated until the next,
    /// for seconds during a take, so a second run has to agree before a miss becomes a hint.
    public mutating func stabilize(_ result: GuidanceResult, at now: Date, recognitionRun: Int? = nil) -> GuidanceResult {
        GuidanceResult(
            tips: stableTips(result.tips, at: now, run: recognitionRun),
            observability: CaptureObservabilityAssessment(
                dimensions: result.observability.dimensions.map { stableDimension($0, at: now, run: recognitionRun) }
            )
        )
    }

    public mutating func reset() {
        self = GuidanceStabilizer()
    }

    private static func family(_ id: String) -> String {
        for suffix in ["-critical", "-warning"] where id.hasSuffix(suffix) { return String(id.dropLast(suffix.count)) }
        return id
    }

    private static func strength(_ tip: GuidanceTip) -> (Int, Int) {
        (tip.severity == .critical ? 3 : tip.severity == .warning ? 2 : 1, tip.id.hasSuffix("-critical") ? 1 : 0)
    }

    private static func isConfirmed(since: Date, now: Date, after delay: TimeInterval, firstRun: Int?, run: Int?, recognised: Bool) -> Bool {
        guard now.timeIntervalSince(since) >= delay else { return false }
        guard recognised, let firstRun, let run else { return true }
        return run != firstRun
    }

    private mutating func stableTips(_ incoming: [GuidanceTip], at now: Date, run: Int?) -> [GuidanceTip] {
        for tip in incoming {
            let family = Self.family(tip.id)
            var state = tips[family] ?? TipState(tip: tip, confirmedAt: now)
            // Rises at once, falls only after the weaker form has held for a while.
            if tip.id == state.tip.id || Self.strength(tip) > Self.strength(state.tip)
                || now.timeIntervalSince(state.confirmedAt) >= Self.disappearAfter {
                state.tip = tip
                state.confirmedAt = now
            }
            state.absentSince = nil
            if state.presentSince == nil {
                state.presentSince = now
                state.firstRun = run
            }
            state.isShown = state.isShown || Self.isConfirmed(
                since: state.presentSince ?? now, now: now, after: Self.appearAfter, firstRun: state.firstRun, run: run,
                recognised: Self.recognitionCategories.contains(tip.category)
            )
            tips[family] = state
        }
        let present = Set(incoming.map { Self.family($0.id) })
        for (family, var state) in tips where !present.contains(family) {
            let since = state.absentSince ?? now
            state.absentSince = since
            state.presentSince = nil
            let expired = !state.isShown || now.timeIntervalSince(since) >= Self.disappearAfter
            tips[family] = expired ? nil : state
        }
        return tips.values.filter(\.isShown).map(\.tip)
    }

    private mutating func stableDimension(
        _ dimension: CaptureObservabilityDimension,
        at now: Date,
        run: Int?
    ) -> CaptureObservabilityDimension {
        guard var state = dimensions[dimension.id],
              state.shown.status != dimension.status,
              state.shown.status != .unavailable,
              dimension.status != .unavailable
        else {
            dimensions[dimension.id] = DimensionState(shown: dimension)
            return dimension
        }
        let pending = state.pending.flatMap { $0.status == dimension.status ? $0 : nil } ?? (status: dimension.status, since: now, run: run)
        guard !Self.isConfirmed(
            since: pending.since, now: now, after: Self.statusAfter, firstRun: pending.run, run: run,
            recognised: Self.recognitionDimensions.contains(dimension.id)
        ) else {
            dimensions[dimension.id] = DimensionState(shown: dimension)
            return dimension
        }
        state.pending = pending
        // The texts belong to the status still shown; only the measured values move on.
        state.shown.value = dimension.value
        state.shown.readingDE = dimension.readingDE
        dimensions[dimension.id] = state
        return state.shown
    }
}
