import Foundation

private let observabilityCategories: [String: GuidanceCategory] = [
    "level": .orientation, "stability": .motion, "signalStability": .motion,
    "exposure": .backlight, "writingSurface": .blackboard, "actors": .people,
    "coPresence": .interaction
]

private let structureDimensionIDs: Set<String> = ["writingSurface", "actors", "coPresence", "signalStability"]

extension GuidanceEngine {
    func evidenceSafeResult(
        tips: [GuidanceTip],
        observability: CaptureObservabilityAssessment
    ) -> GuidanceResult {
        // A dimension tip only adds news when no tip already says it as strongly.
        let directTips = observability.dimensions.compactMap(observabilityTip).filter { direct in
            !tips.contains { covers($0, direct) }
        }
        return GuidanceResult(
            tips: tips + directTips + unmeasuredStructureTips(observability),
            observability: observability
        )
    }

    private func covers(_ tip: GuidanceTip, _ direct: GuidanceTip) -> Bool {
        guard tip.severity >= direct.severity else { return false }
        if tip.category == direct.category { return true }
        // A missing board or missing people already explain why the two are not seen together.
        return direct.category == .interaction && (tip.category == .people || tip.category == .blackboard)
    }

    private func observabilityTip(_ dimension: CaptureObservabilityDimension) -> GuidanceTip? {
        let severity: GuidanceSeverity
        switch dimension.status {
        case .pass, .unavailable: return nil
        case .warn where dimension.id == "writingSurface" || dimension.id == "signalStability": severity = .info
        case .warn: severity = .warning
        case .fail: severity = (dimension.id == "level" || dimension.id == "exposure") ? .critical : .warning
        }
        return GuidanceTip((
            id: "observability-\(dimension.id)",
            category: observabilityCategories[dimension.id] ?? .general,
            severity: severity,
            message: dimension.detailDE,
            actionHint: dimension.actionDE ?? "Ausschnitt prüfen."
        ))
    }

    /// One tip for all unmeasured structure dimensions. A stability estimate that still lacks its
    /// second observation is not worth a tip on its own.
    private func unmeasuredStructureTips(_ observability: CaptureObservabilityAssessment) -> [GuidanceTip] {
        let unmeasured = observability.dimensions.contains {
            $0.status == .unavailable && structureDimensionIDs.contains($0.id) && $0.id != "signalStability"
        }
        guard unmeasured else { return [] }
        return [GuidanceTip((
            id: "observability-structure",
            category: .general,
            severity: .info,
            message: "Bildstruktur gerade nicht gemessen.",
            actionHint: "Ausschnitt in der Vorschau prüfen."
        ))]
    }
}
