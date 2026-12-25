import Foundation

/// A direct, non-pedagogical measurement reported by the capture pipeline.
public struct CaptureObservabilityDimension: Equatable, Identifiable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case pass
        case warn
        case fail
        case unavailable
    }

    public var id: String
    public var labelDE: String
    public var status: Status
    public var value: Double?
    public var detailDE: String
    /// The measured value in its own unit, where one exists.
    public var readingDE: String?
    /// What to do about a warn or fail status.
    var actionDE: String?

    /// Status label; only level and exposure can block a take, so only their failures read as critical.
    public var statusTextDE: String {
        switch status {
        case .pass: return "Unauffällig"
        case .warn: return "Prüfen"
        case .fail: return id == "level" || id == "exposure" ? "Kritisch" : "Auffällig"
        case .unavailable: return "Nicht verfügbar"
        }
    }

    public struct Values: Equatable, Sendable {
        public var id: String
        public var labelDE: String
        public var status: Status
        public var value: Double?
        public var detailDE = ""
        public var readingDE: String?
        var actionDE: String?

        public init(id: String, labelDE: String, status: Status) {
            self.id = id
            self.labelDE = labelDE
            self.status = status
        }
    }

    public init(_ values: Values) {
        id = values.id
        labelDE = values.labelDE
        status = values.status
        value = values.value.map { min(1, max(0, $0)) }
        detailDE = values.detailDE
        readingDE = values.readingDE
        actionDE = values.actionDE
    }
}

/// Capture-only evidence. It deliberately does not infer teaching quality,
/// engagement, discourse, feedback, or other pedagogical constructs.
public struct CaptureObservabilityAssessment: Equatable, Sendable {
    public var dimensions: [CaptureObservabilityDimension]

    public init(dimensions: [CaptureObservabilityDimension]) {
        self.dimensions = dimensions
    }

    static func assess(_ input: GuidanceInput, config: GuidanceConfig) -> CaptureObservabilityAssessment {
        CaptureObservabilityAssessment(dimensions: [
            levelDimension(input, config: config),
            stabilityDimension(input, config: config),
            exposureDimension(input.frame, config: config),
            writingSurfaceDimension(input.cv, config: config),
            actorsDimension(input.cv, config: config),
            coPresenceDimension(input.cv, config: config),
            signalStabilityDimension(input.cv, config: config)
        ])
    }

    static let brightnessGapDetailDE = "Überstrahlte Flächen neben dunklen Bildteilen in der Mitte, etwa durch ein Fenster oder einen Bildschirm."
    static let brightnessGapActionDE = "Gesichter und Tafel in der Vorschau prüfen. Fenster abdunkeln oder Raumlicht einschalten."
    static let uncoverActionDE = "Abdeckung vor der Kamera und Raumlicht prüfen."
    private static let structureDetailDE = "Direktes Bildsignal; keine pädagogische Bewertung."

    /// Status of one dimension; `detail` and `action` apply only to warn and fail.
    private struct Finding {
        var status: CaptureObservabilityDimension.Status
        var detail: String
        var action: String
    }

    // Level and exposure fail at the limits of the critical tips; the aggregator blocks on these two.
    private static func levelDimension(
        _ input: GuidanceInput,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        guard input.motionAvailable else { return noMotion(("level", "Lage")) }
        let roll = abs(input.orientation.rollDegrees)
        let pitch = input.orientation.pitchDegrees
        let pitchLimit = pitch >= 0 ? config.pitchUpCriticalDegrees : config.pitchDownCriticalDegrees
        let error = max(roll / config.rollCriticalDegrees, pitch / pitchLimit)
        let status: CaptureObservabilityDimension.Status
        if roll > config.rollCriticalDegrees || pitch > config.pitchUpCriticalDegrees
            || pitch < config.pitchDownCriticalDegrees {
            status = .fail
        } else if roll > config.rollWarningDegrees || pitch > config.pitchUpWarningDegrees
            || pitch < config.pitchDownWarningDegrees {
            status = .warn
        } else {
            status = .pass
        }
        let tilt = "\(wholeNumber(abs(pitch)))° nach \(pitch < 0 ? "unten" : "oben") geneigt"
        var result = dimension(
            ("level", "Lage"),
            finding: Finding(status: status, detail: "Die Kamera steht schräg oder ist stark geneigt.", action: "Kamera am Stativ ausrichten."),
            value: 1 - min(1, error),
            passDetail: "Gemessen aus der Gerätelage."
        )
        result.readingDE = "\(wholeNumber(roll))° seitlich, \(tilt)"
        return result
    }

    private static func stabilityDimension(
        _ input: GuidanceInput,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        guard input.motionAvailable else { return noMotion(("stability", "Kameraruhe")) }
        let motion = input.motion
        let stable = motion.isStable && motion.smoothedAngularSpeed <= config.maxSmoothedAngularSpeed
        var result = dimension(
            ("stability", "Kameraruhe"),
            finding: Finding(status: stable ? .pass : .warn, detail: "Die Kamera bewegt sich.", action: "Stativ festziehen."),
            value: 1 - motion.smoothedAngularSpeed / 24,
            passDetail: "Gemessen aus der Winkelgeschwindigkeit."
        )
        result.readingDE = "\(wholeNumber(motion.smoothedAngularSpeed)) °/s"
        return result
    }

    private static func exposureDimension(
        _ frame: FrameMetrics,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        let worst = max(frame.clippedHighlightFraction, frame.clippedShadowFraction, frame.backlightScore)
        return dimension(
            ("exposure", "Belichtung"),
            finding: exposureFinding(frame, config: config),
            value: 1 - worst,
            passDetail: "Gemessen aus der Helligkeitsverteilung."
        )
    }

    private static func exposureFinding(_ frame: FrameMetrics, config: GuidanceConfig) -> Finding {
        if frame.averageLuminance < config.nearBlackLuminance {
            return Finding(status: .fail, detail: "Das Bild ist fast schwarz.", action: uncoverActionDE)
        }
        if frame.backlightScore >= config.backlightWarningScore {
            return Finding(status: .warn, detail: brightnessGapDetailDE, action: brightnessGapActionDE)
        }
        let clipped = max(frame.clippedHighlightFraction, frame.clippedShadowFraction)
        return Finding(
            status: clipped > config.maxHighlightClipFraction ? .warn : .pass,
            detail: "Große Bildteile sind überstrahlt oder fast schwarz.",
            action: "Standort oder Licht ändern."
        )
    }

    private static func writingSurfaceDimension(
        _ cv: CVFeatures,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        let identity = ("writingSurface", "Schreibfläche sichtbar")
        guard cv.analysisSucceeded else { return noStructure(identity) }
        let score = CVFeatureFusion.recognisedBoardScore(cv)
        let finding = config.isBoardMissing(score: score)
            ? Finding(status: .fail, detail: "Schreibfläche nicht erkannt.", action: "Ausschnitt so wählen, dass die Tafel sichtbar ist.")
            : Finding(
                status: config.isBoardQualityLow(cv) ? .warn : .pass,
                detail: "Schreibfläche nur unsicher erkannt.",
                action: "Tafel vollständiger ins Bild nehmen."
            )
        return dimension(identity, finding: finding, value: score, passDetail: structureDetailDE)
    }

    private static func actorsDimension(
        _ cv: CVFeatures,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        let identity = ("actors", "Akteure sichtbar")
        guard cv.analysisSucceeded else { return noStructure(identity) }
        let finding = config.arePeopleMissing(cv)
            ? Finding(status: .fail, detail: "Keine Personen erkannt.", action: "Kamera auf Lehrperson und Lerngruppe richten.")
            : Finding(
                status: config.arePeopleOffZone(cv) ? .warn : .pass,
                detail: "Personen liegen eher am Bildrand als in der Bildmitte.",
                action: "Ausschnitt so wählen, dass die Personen in der Bildmitte sind."
            )
        return dimension(identity, finding: finding, value: cv.peopleSpatialUsefulness, passDetail: structureDetailDE)
    }

    private static func coPresenceDimension(
        _ cv: CVFeatures,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        let identity = ("coPresence", "Akteure und Schreibfläche gemeinsam sichtbar")
        guard cv.analysisSucceeded else { return noStructure(identity) }
        let finding = Finding(
            status: config.isCoPresenceWeak(cv) ? .fail : .pass,
            detail: "Akteure und Schreibfläche nicht gemeinsam erkannt.",
            action: "Ausschnitt so wählen, dass beides sichtbar ist."
        )
        return dimension(identity, finding: finding, value: CVFeatureFusion.coPresenceScore(from: cv), passDetail: structureDetailDE)
    }

    private static func signalStabilityDimension(
        _ cv: CVFeatures,
        config: GuidanceConfig
    ) -> CaptureObservabilityDimension {
        let identity = ("signalStability", "Struktursignal stabil")
        guard cv.analysisSucceeded, cv.hasStabilityEstimate else { return noStructure(identity) }
        let finding = Finding(
            status: config.isObservationUnsteady(cv) ? .warn : .pass,
            detail: "Die Bildanalyse schwankt noch.",
            action: "Kamera kurz ruhig halten."
        )
        return dimension(identity, finding: finding, value: cv.observationStability, passDetail: structureDetailDE)
    }

    private static func noStructure(_ identity: (String, String)) -> CaptureObservabilityDimension {
        unavailable(identity, detail: "Bildstruktur gerade nicht gemessen.")
    }

    private static func noMotion(_ identity: (String, String)) -> CaptureObservabilityDimension {
        unavailable(identity, detail: "Keine Daten vom Bewegungssensor.")
    }

    private static func unavailable(_ identity: (String, String), detail: String) -> CaptureObservabilityDimension {
        var values = CaptureObservabilityDimension.Values(id: identity.0, labelDE: identity.1, status: .unavailable)
        values.detailDE = detail
        return CaptureObservabilityDimension(values)
    }

    private static func dimension(
        _ identity: (String, String),
        finding: Finding,
        value: Double,
        passDetail: String
    ) -> CaptureObservabilityDimension {
        var values = CaptureObservabilityDimension.Values(id: identity.0, labelDE: identity.1, status: finding.status)
        values.value = value
        values.detailDE = finding.status == .pass ? passDetail : finding.detail
        values.actionDE = finding.status == .pass ? nil : finding.action
        return CaptureObservabilityDimension(values)
    }

    private static func wholeNumber(_ value: Double) -> String {
        guard value.isFinite, abs(value) <= 10_000 else { return "–" }
        return String(Int(value.rounded()))
    }
}
