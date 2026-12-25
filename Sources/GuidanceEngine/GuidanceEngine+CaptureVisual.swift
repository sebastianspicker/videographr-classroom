import Foundation

extension GuidanceEngine {
    func backlightTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        backlightSeverityTips(frame) + windowSideTips(frame)
    }

    private func backlightSeverityTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        guard frame.backlightScore >= config.backlightWarningScore else { return [] }
        return [GuidanceTip((
            id: "backlight-warning",
            category: .backlight,
            severity: .warning,
            message: CaptureObservabilityAssessment.brightnessGapDetailDE,
            actionHint: CaptureObservabilityAssessment.brightnessGapActionDE
        ))]
    }

    private func windowSideTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        guard frame.horizontalBrightnessImbalance > config.imbalanceWarning else { return [] }
        let side = frame.leftBandLuminance > frame.rightBandLuminance ? "links" : "rechts"
        return [GuidanceTip((
            id: "window-side",
            category: .backlight,
            severity: .info,
            message: "Eine Bildseite (\(side)) ist deutlich heller.",
            actionHint: "Standort so wählen, dass die helle Seite nicht hinter den Personen liegt."
        ))]
    }

    func compositionTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        compositionEdgeTips(frame) + compositionLuminanceTips(frame)
    }

    private func compositionEdgeTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        guard frame.emptyEdgeFraction > config.emptyEdgeCritical else { return [] }
        return [GuidanceTip((
            id: "composition-loose",
            category: .composition,
            severity: .info,
            message: "Die Randbereiche sind deutlich heller oder dunkler als mittleres Grau.",
            actionHint: "Bildausschnitt prüfen und bei Bedarf den Abstand ändern."
        ))]
    }

    private func compositionLuminanceTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        if frame.averageLuminance < config.tooDarkLuminance {
            return [GuidanceTip((
                id: "too-dark",
                category: .composition,
                severity: .warning,
                message: "Das Gesamtbild ist sehr dunkel.",
                actionHint: "Raumlicht einschalten."
            ))]
        }
        guard frame.averageLuminance > config.tooBrightLuminance else { return [] }
        return [GuidanceTip((
            id: "too-bright",
            category: .composition,
            severity: .info,
            message: "Das Gesamtbild ist sehr hell.",
            actionHint: "Jalousien an den Fenstern schließen."
        ))]
    }

    func exposureStructureTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        highlightClipTips(frame) + contrastTips(frame) + structureTips(frame)
    }

    private func highlightClipTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        guard frame.clippedHighlightFraction > config.maxHighlightClipFraction else { return [] }
        return [GuidanceTip((
            id: "highlight-clip",
            category: .composition,
            severity: .warning,
            message: "Große Bildteile sind überstrahlt, dort fehlen Details.",
            actionHint: "Standort so wählen, dass helle Flächen weniger Platz einnehmen."
        ))]
    }

    private func contrastTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        guard frame.globalContrast < config.minGlobalContrast else { return [] }
        return [GuidanceTip((
            id: "low-contrast",
            category: .composition,
            severity: .info,
            message: "Das Bild hat wenig Kontrast.",
            actionHint: "Licht im Raum oder Standort ändern."
        ))]
    }

    private func structureTips(_ frame: FrameMetrics) -> [GuidanceTip] {
        guard frame.edgeEnergy < config.minEdgeEnergy else { return [] }
        guard frame.boardRegionScore < config.boardMinScore else { return [] }
        return [GuidanceTip((
            id: "low-structure",
            category: .composition,
            severity: .info,
            message: "Wenig Struktur im Bild, etwa durch Unschärfe oder eine leere Fläche.",
            actionHint: "Abstand und Bildausschnitt prüfen."
        ))]
    }

    func motionTips(_ motion: MotionMetrics) -> [GuidanceTip] {
        guard !motion.isStable || motion.smoothedAngularSpeed > config.maxSmoothedAngularSpeed else { return [] }
        return [GuidanceTip((
            id: "motion-unstable",
            category: .motion,
            severity: .warning,
            message: "Die Kamera bewegt sich (\(String(format: "%.0f", motion.smoothedAngularSpeed)) °/s).",
            actionHint: "Kamera auf ein Stativ setzen und festziehen."
        ))]
    }
}
