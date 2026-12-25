import Foundation

extension GuidanceEngine {
    func blackboardTips(_ cv: CVFeatures) -> [GuidanceTip] {
        guard cv.analysisSucceeded else { return [] }
        if config.isBoardMissing(score: CVFeatureFusion.recognisedBoardScore(cv)) {
            return [boardMissingTip]
        }
        // Placement needs a located board; without an accepted rectangle nothing is said about it.
        let center = CVFeatureFusion.acceptedBoardCenter(cv: cv)
        if config.isBoardQualityLow(cv) {
            return [boardLowQualityTip] + (center.map(boardHighPlacementTips) ?? [])
        }
        return center.map(boardPlacementTips) ?? []
    }

    private var boardMissingTip: GuidanceTip {
        GuidanceTip((
            id: "board-missing",
            category: .blackboard,
            severity: .warning,
            message: "Keine Tafel erkannt.",
            actionHint: "Seitlich vor die Tafel stellen, sodass Tafel und Personen sichtbar sind."
        ))
    }

    private var boardLowQualityTip: GuidanceTip {
        GuidanceTip((
            id: "board-low-quality",
            category: .blackboard,
            severity: .info,
            message: "Die Tafel wird nur unsicher erkannt.",
            actionHint: "Tafel vollständiger ins Bild nehmen."
        ))
    }

    private func boardHighPlacementTips(_ center: (x: Double, y: Double)) -> [GuidanceTip] {
        guard center.y < config.boardTooHighY else { return [] }
        return [boardTooHighTip]
    }

    private func boardPlacementTips(_ center: (x: Double, y: Double)) -> [GuidanceTip] {
        boardVerticalPlacementTips(center) + boardHorizontalPlacementTips(center)
    }

    private func boardVerticalPlacementTips(_ center: (x: Double, y: Double)) -> [GuidanceTip] {
        if center.y < config.boardTooHighY { return [boardTooHighTip] }
        guard center.y > config.boardTooLowY else { return [] }
        return [GuidanceTip((
            id: "board-too-low",
            category: .blackboard,
            severity: .info,
            message: "Die Tafel liegt tief im Bild.",
            actionHint: "Kamera leicht nach unten neigen."
        ))]
    }

    private var boardTooHighTip: GuidanceTip {
        GuidanceTip((
            id: "board-too-high",
            category: .blackboard,
            severity: .warning,
            message: "Tafel liegt am oberen Bildrand; oberhalb ist sie womöglich abgeschnitten.",
            actionHint: "Kamera leicht nach oben neigen, bis die Tafel tiefer im Bild liegt."
        ))
    }

    // Turning the camera towards a side moves the board the other way in the image.
    private func boardHorizontalPlacementTips(_ center: (x: Double, y: Double)) -> [GuidanceTip] {
        if center.x < 0.28 {
            return [GuidanceTip((
                id: "board-left",
                category: .blackboard,
                severity: .info,
                message: "Die Tafel liegt weit links im Bild.",
                actionHint: "Kamera nach links schwenken oder einen Schritt nach links gehen."
            ))]
        }
        guard center.x > 0.72 else { return [] }
        return [GuidanceTip((
            id: "board-right",
            category: .blackboard,
            severity: .info,
            message: "Die Tafel liegt weit rechts im Bild.",
            actionHint: "Kamera nach rechts schwenken oder einen Schritt nach rechts gehen."
        ))]
    }

    func peopleCVTips(_ cv: CVFeatures) -> [GuidanceTip] {
        guard cv.analysisSucceeded else { return [] }
        guard cv.source == .vision || cv.source == .fixture else { return [] }
        var tips = personPresenceTips(cv)
        if personContextEligible(cv) {
            tips += personContextTips(cv)
        }
        tips += observationStabilityTips(cv)
        return tips
    }

    private func personPresenceTips(_ cv: CVFeatures) -> [GuidanceTip] {
        if config.arePeopleMissing(cv) {
            return [GuidanceTip((
                id: "people-missing",
                category: .people,
                severity: .warning,
                message: "Keine Personen erkannt.",
                actionHint: "Kamera auf Lehrperson und Lerngruppe richten."
            ))]
        }
        guard cv.personCoverage > config.maxPersonCoverage else { return [] }
        return [GuidanceTip((
            id: "people-too-close",
            category: .people,
            severity: .info,
            message: "Personen füllen sehr viel Bildfläche, Tafel und Raum können fehlen.",
            actionHint: "Etwas weiter zurückgehen."
        ))]
    }

    private func personContextEligible(_ cv: CVFeatures) -> Bool {
        cv.personCoverage <= config.maxPersonCoverage && !config.arePeopleMissing(cv)
    }

    private func personContextTips(_ cv: CVFeatures) -> [GuidanceTip] {
        return peopleZoneTips(cv) + coPresenceTips(cv)
    }

    private func peopleZoneTips(_ cv: CVFeatures) -> [GuidanceTip] {
        guard config.arePeopleOffZone(cv) else { return [] }
        return [GuidanceTip((
            id: "people-off-zone",
            category: .people,
            severity: .warning,
            message: "Personen liegen eher am Bildrand als in der Bildmitte.",
            actionHint: "Ausschnitt so wählen, dass die Personen in der Bildmitte sind."
        ))]
    }

    private func coPresenceTips(_ cv: CVFeatures) -> [GuidanceTip] {
        let boardCue = cv.multiCueBoardQuality >= config.minMultiCueBoardQuality || cv.boardConfidence >= config.boardMinScore
        guard boardCue, config.isCoPresenceWeak(cv) else { return [] }
        return [GuidanceTip((
            id: "copresence-weak",
            category: .interaction,
            severity: .warning,
            message: "Tafel und Personen sind kaum gemeinsam zu sehen.",
            actionHint: "Seitlich vor die Tafel stellen, sodass beides sichtbar ist."
        ))]
    }

    private func observationStabilityTips(_ cv: CVFeatures) -> [GuidanceTip] {
        guard config.isObservationUnsteady(cv) else { return [] }
        return [GuidanceTip((
            id: "cv-unstable",
            category: .motion,
            severity: .info,
            message: "Die Bildanalyse schwankt noch.",
            actionHint: "Kamera kurz ruhig halten."
        ))]
    }
}
