import Foundation

extension GuidanceEngine {
    func orientationTips(_ orientation: OrientationSample) -> [GuidanceTip] {
        rollTips(orientation) + upwardPitchTips(orientation) + downwardPitchTips(orientation)
    }

    private func rollTips(_ orientation: OrientationSample) -> [GuidanceTip] {
        let roll = abs(orientation.rollDegrees)
        if roll > config.rollCriticalDegrees {
            return [GuidanceTip((
                id: "roll-critical",
                category: .orientation,
                severity: .critical,
                message: "Die Kamera steht stark schräg (\(Int(roll))° seitlich).",
                actionHint: "Stativkopf lösen und die Bildkante parallel zum Boden ausrichten."
            ))]
        }
        guard roll > config.rollWarningDegrees else { return [] }
        return [GuidanceTip((
            id: "roll-warning",
            category: .orientation,
            severity: .warning,
            message: "Die Kamera steht leicht schräg (\(Int(roll))° seitlich).",
            actionHint: "Kamera um etwa \(Int(roll))° gerade ausrichten."
        ))]
    }

    private func upwardPitchTips(_ orientation: OrientationSample) -> [GuidanceTip] {
        if orientation.pitchDegrees > config.pitchUpCriticalDegrees {
            return [GuidanceTip((
                id: "pitch-up-critical",
                category: .orientation,
                severity: .critical,
                message: "Die Kamera ist zu steil nach oben geneigt (\(Int(orientation.pitchDegrees))°).",
                actionHint: "Kamera nach unten neigen, bis Tafel und Lernende in der Bildmitte liegen."
            ))]
        }
        guard orientation.pitchDegrees > config.pitchUpWarningDegrees else { return [] }
        return [GuidanceTip((
            id: "pitch-up-warning",
            category: .orientation,
            severity: .warning,
            message: "Die Kamera ist leicht nach oben geneigt (\(Int(orientation.pitchDegrees))°).",
            actionHint: "Kamera etwas nach unten neigen."
        ))]
    }

    private func downwardPitchTips(_ orientation: OrientationSample) -> [GuidanceTip] {
        if orientation.pitchDegrees < config.pitchDownCriticalDegrees {
            return [GuidanceTip((
                id: "pitch-down-critical",
                category: .orientation,
                severity: .critical,
                message: "Die Kamera ist zu steil nach unten geneigt (\(Int(-orientation.pitchDegrees))°).",
                actionHint: "Kamera nach oben neigen, bis das Geschehen im Bild liegt."
            ))]
        }
        guard orientation.pitchDegrees < config.pitchDownWarningDegrees else { return [] }
        return [GuidanceTip((
            id: "pitch-down-warning",
            category: .orientation,
            severity: .warning,
            message: "Die Kamera ist etwas nach unten geneigt (\(Int(-orientation.pitchDegrees))°).",
            actionHint: "Kamera etwas nach oben neigen."
        ))]
    }

    /// A located board says more about the framing than the camera pitch or a bright top fifth. Where
    /// they would ask for opposite tilts, only the board counts, and distance or height is the way out.
    func withoutOppositeTilts(_ tips: [GuidanceTip]) -> [GuidanceTip] {
        let ids = Set(tips.map(\.id))
        let conflict: (board: String, pitch: String, band: String, action: String)
        if ids.contains("board-too-high") {
            conflict = ("board-too-high", "pitch-up", "ceiling", "Weiter zurückgehen oder das Stativ höher stellen.")
        } else if ids.contains("board-too-low") {
            conflict = ("board-too-low", "pitch-down", "floor", "Weiter zurückgehen oder das Stativ tiefer stellen.")
        } else {
            return tips
        }
        let isTilted = ids.contains { $0.hasPrefix(conflict.pitch) }
        return tips.filter { !$0.id.hasPrefix(conflict.band) }.map { tip in
            guard isTilted, tip.id == conflict.board || tip.id == conflict.pitch + "-warning" else { return tip }
            return GuidanceTip((
                id: tip.id, category: tip.category, severity: tip.severity, message: tip.message, actionHint: conflict.action
            ))
        }
    }

    /// The top and bottom signals are luminance shares of a fifth of the image; they cannot tell a ceiling
    /// from a white wall or a floor from dark clothing, so only a matching camera pitch makes them a warning.
    func ceilingAndFloorTips(_ orientation: OrientationSample?, frame: FrameMetrics) -> [GuidanceTip] {
        let pitch = orientation?.pitchDegrees
        return ceilingTips(frame, pitch: pitch) + floorTips(frame, pitch: pitch)
    }

    private func ceilingTips(_ frame: FrameMetrics, pitch: Double?) -> [GuidanceTip] {
        let ceiling = frame.ceilingFraction
        let pitchedUp = pitch.map { $0 > config.ceilingCorroborationPitchDegrees } ?? false
        if ceiling > config.ceilingCriticalFraction {
            return [GuidanceTip((
                id: "ceiling-critical",
                category: .ceiling,
                severity: pitchedUp ? .warning : .info,
                message: "Oberes Bildfünftel überwiegend sehr hell (Decke, Fenster oder helle Wand).",
                actionHint: pitchedUp
                    ? "Kamera etwas nach unten neigen."
                    : "Falls das die Decke ist, die Kamera etwas nach unten neigen."
            ))]
        }
        if ceiling > config.ceilingWarningFraction {
            return [GuidanceTip((
                id: "ceiling-warning",
                category: .ceiling,
                severity: .info,
                message: "Oberes Bildfünftel teilweise sehr hell (Decke, Fenster oder helle Wand).",
                actionHint: "Falls das die Decke ist, die Kamera etwas nach unten neigen."
            ))]
        }
        return []
    }

    private func floorTips(_ frame: FrameMetrics, pitch: Double?) -> [GuidanceTip] {
        let floor = frame.floorFraction
        let pitchedDown = pitch.map { $0 < config.floorCorroborationPitchDegrees } ?? false
        if floor > config.floorCriticalFraction {
            return [GuidanceTip((
                id: "floor-critical",
                category: .composition,
                severity: pitchedDown ? .warning : .info,
                message: "Unteres Bildfünftel überwiegend dunkel (Boden, Tische oder dunkle Kleidung).",
                actionHint: pitchedDown
                    ? "Kamera etwas nach oben neigen."
                    : "Falls das Boden oder Tische sind, die Kamera etwas nach oben neigen."
            ))]
        }
        guard floor > config.floorWarningFraction else { return [] }
        return [GuidanceTip((
            id: "floor-warning",
            category: .composition,
            severity: .info,
            message: "Unteres Bildfünftel teilweise dunkel (Boden, Tische oder dunkle Kleidung).",
            actionHint: "Falls das Boden oder Tische sind, die Kamera etwas nach oben neigen."
        ))]
    }
}
