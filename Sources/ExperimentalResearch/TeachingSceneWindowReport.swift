import Foundation
import GuidanceEngine
import SessionCore

// MARK: - Session-level research capture report

/// Aggregated research capture report from one or more coding snapshots (seminar / study log).
public struct ResearchCaptureReport: Equatable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    public var appVersion: String
    public var captureProvenance: ResearchArtifactProvenance
    public var generatorProvenance: ResearchArtifactProvenance
    public var sessionTitle: String
    public var teachingSituation: String
    public var analysisFocus: String?
    public var snapshotCount: Int
    public var dominantSceneType: String
    public var dominantLayout: String
    public var meanPresetMatch: Double
    public var meanOverallConfidence: Double
    public var primaryTIMSS: String
    public var primaryGTI: String
    public var meanIPN: [String: Double]
    public var meanGTI: [String: Double]
    public var meanTIMSS: [String: Double]
    public var summaryDE: String
    public var researchBoundaryDE: String

    public struct Values: Sendable {
        public var id = UUID()
        public var createdAt = Date()
        public var sessionTitle = ""
        public var teachingSituation = ""
        public var analysisFocus: String?
        public var snapshotCount = 0
        public var dominantSceneType = ""
        public var dominantLayout = ""
        public var meanPresetMatch = 0.0
        public var meanOverallConfidence = 0.0
        public var primaryTIMSS = ""
        public var primaryGTI = ""
        public var meanIPN: [String: Double] = [:]
        public var meanGTI: [String: Double] = [:]
        public var meanTIMSS: [String: Double] = [:]
        public var summaryDE = ""
        public var researchBoundaryDE = "Unvalidierte Software-Hypothesen nach IPN, TIMSS und GTI. Sie ersetzen keine menschliche Kodierung."

        public init(captureProvenance: ResearchArtifactProvenance, generatorProvenance: ResearchArtifactProvenance) {
            self.captureProvenance = captureProvenance
            self.generatorProvenance = generatorProvenance
        }

        public let captureProvenance: ResearchArtifactProvenance
        public let generatorProvenance: ResearchArtifactProvenance
    }

    public init(_ values: Values) {
        id = values.id
        createdAt = values.createdAt
        appVersion = values.generatorProvenance.displayVersion
        captureProvenance = values.captureProvenance
        generatorProvenance = values.generatorProvenance
        sessionTitle = values.sessionTitle
        teachingSituation = values.teachingSituation
        analysisFocus = values.analysisFocus
        snapshotCount = values.snapshotCount
        dominantSceneType = values.dominantSceneType
        dominantLayout = values.dominantLayout
        meanPresetMatch = values.meanPresetMatch
        meanOverallConfidence = values.meanOverallConfidence
        primaryTIMSS = values.primaryTIMSS
        primaryGTI = values.primaryGTI
        meanIPN = values.meanIPN
        meanGTI = values.meanGTI
        meanTIMSS = values.meanTIMSS
        summaryDE = values.summaryDE
        researchBoundaryDE = values.researchBoundaryDE
    }

    public struct BuildInput: Sendable {
        public var id = UUID()
        public var createdAt = Date()
        public var sessionTitle = ""
        public var teachingSituation: TeachingSituationID = .frontalBoardInstruction
        public var analysisFocus: CodingAnalysisFocus?
        public var snapshots: [ResearchCodingSnapshot] = []
        public var captureProvenance: ResearchArtifactProvenance?
        public var generatorProvenance: ResearchArtifactProvenance?

        public init() {}
    }

    public static func build(_ input: BuildInput) -> ResearchCaptureReport? {
        guard let captureProvenance = input.captureProvenance,
              let generatorProvenance = input.generatorProvenance
        else { return nil }
        let snapshots = input.snapshots
        guard snapshots.allSatisfy({
                  $0.appVersion == captureProvenance.displayVersion
                      && $0.provenance == captureProvenance
              }),
              let take = ResearchCodingSnapshot.wholeTake(snapshots)
        else { return nil }

        var values = Values(captureProvenance: captureProvenance, generatorProvenance: generatorProvenance)
        values.id = input.id
        values.createdAt = input.createdAt
        values.sessionTitle = input.sessionTitle
        // The setup may have changed since the recording; the measuring points say what applied then.
        values.teachingSituation = (TeachingSituationID(rawValue: take.teachingSituation) ?? input.teachingSituation).rawValue
        values.analysisFocus = take.analysisFocus ?? input.analysisFocus?.rawValue
        values.snapshotCount = snapshots.count
        values.dominantSceneType = take.sceneType
        values.dominantLayout = take.layoutPattern
        values.meanPresetMatch = take.presetMatchScore
        values.meanOverallConfidence = take.overallConfidence
        values.primaryTIMSS = take.primaryTIMSS
        values.primaryGTI = take.primaryGTI
        values.meanIPN = levels(take.ipn)
        values.meanGTI = levels(take.gti)
        values.meanTIMSS = levels(take.timss)
        let titles = ResearchTitles(values)
        values.summaryDE = "\(pointsText(snapshots.count)): Situation \u{201E}\(titles.situation)\u{201C}, Szene \u{201E}\(titles.scene)\u{201C}, Anordnung \u{201E}\(titles.layout)\u{201C}, TIMSS \u{201E}\(titles.timss)\u{201C}, GTI \u{201E}\(titles.gti)\u{201C}, Übereinstimmung mit der Situation \(percentText(take.presetMatchScore))."
        return ResearchCaptureReport(values)
    }

    private static func levels(_ rows: [ResearchCodeRow]) -> [String: Double] {
        Dictionary(rows.map { ($0.code, $0.level) }, uniquingKeysWith: { first, _ in first })
    }

    fileprivate static func pointsText(_ count: Int) -> String {
        count == 1 ? "1 Messpunkt" : "\(count) Messpunkte"
    }
}

/// German names of the stored raw values; a value from another app version reads as unknown.
private struct ResearchTitles {
    let situation: String, scene: String, layout: String, timss: String, gti: String

    init(situation: String, scene: String, layout: String, timss: String, gti: String) {
        let unknown = "Unbekannt"
        self.situation = TeachingSituationID(rawValue: situation).map { TeachingSituationCatalogue.preset(for: $0).titleDE } ?? unknown
        self.scene = TeachingSceneType(rawValue: scene)?.titleDE ?? unknown
        self.layout = ClassroomLayoutPattern(rawValue: layout)?.titleDE ?? unknown
        self.timss = TIMSSActivityCode(rawValue: timss)?.titleDE ?? unknown
        self.gti = GTIQualityCode(rawValue: gti)?.titleDE ?? unknown
    }

    init(_ values: ResearchCaptureReport.Values) {
        self.init(situation: values.teachingSituation, scene: values.dominantSceneType, layout: values.dominantLayout,
                  timss: values.primaryTIMSS, gti: values.primaryGTI)
    }

    init(_ report: ResearchCaptureReport) {
        self.init(situation: report.teachingSituation, scene: report.dominantSceneType, layout: report.dominantLayout,
                  timss: report.primaryTIMSS, gti: report.primaryGTI)
    }
}

// MARK: - Whole take for the reflection

/// What the reflection shows about the rules' reading of one take. The view only draws it.
public struct ResearchTakeSummary: Equatable, Sendable {
    public struct Fact: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public var id: String { label }
    }

    public let headlineDE: String
    public let facts: [Fact]
    public let limitationDE: String

    public init(_ report: ResearchCaptureReport) {
        let titles = ResearchTitles(report)
        headlineDE = "Vermutete Szene: \(titles.scene)"
        facts = [
            Fact(label: "Geplante Situation", value: titles.situation),
            Fact(label: "Anordnung im Raum", value: titles.layout),
            Fact(label: "Aktivität nach TIMSS", value: titles.timss),
            Fact(label: "Merkmal nach GTI", value: titles.gti),
            Fact(label: "Übereinstimmung mit der Situation", value: percentText(report.meanPresetMatch))
        ]
        limitationDE = "Unvalidierte Regeln, ausgewertet über die ganze Aufnahme (\(ResearchCaptureReport.pointsText(report.snapshotCount))). Keine pädagogische Bewertung und kein Ersatz für menschliche Kodierung."
    }
}

extension ResearchCodingSnapshot {
    /// One snapshot that stands for the take: the most frequent labels and the mean values. The last
    /// sample alone often shows somebody walking to the device to stop the recording.
    static func wholeTake(_ snapshots: [ResearchCodingSnapshot]) -> ResearchCodingSnapshot? {
        guard var take = snapshots.last else { return nil }
        func mode(_ key: KeyPath<ResearchCodingSnapshot, String>) -> String {
            let values = snapshots.map { $0[keyPath: key] }
            return mostRecentFrequentValue(in: values, counts: values.reduce(into: [:]) { $0[$1, default: 0] += 1 }) ?? ""
        }
        func mean(_ key: KeyPath<ResearchCodingSnapshot, Double>) -> Double {
            snapshots.reduce(0) { $0 + $1[keyPath: key] } / Double(snapshots.count)
        }
        let focus = snapshots.compactMap(\.analysisFocus)
        take.teachingSituation = mode(\.teachingSituation)
        take.analysisFocus = mostRecentFrequentValue(in: focus, counts: focus.reduce(into: [:]) { $0[$1, default: 0] += 1 })
        take.sceneType = mode(\.sceneType)
        take.layoutPattern = mode(\.layoutPattern)
        take.primaryTIMSS = mode(\.primaryTIMSS)
        take.primaryGTI = mode(\.primaryGTI)
        take.presetMatchScore = mean(\.presetMatchScore)
        take.matchesPreset = snapshots.count { $0.matchesPreset } * 2 > snapshots.count
        take.sceneConfidence = mean(\.sceneConfidence)
        take.overallConfidence = mean(\.overallConfidence)
        take.boardSignal = mean(\.boardSignal)
        take.peopleSignal = mean(\.peopleSignal)
        take.coPresenceSignal = mean(\.coPresenceSignal)
        take.layoutSignal = mean(\.layoutSignal)
        take.ipn = meanRows(snapshots.map(\.ipn))
        take.timss = meanRows(snapshots.map(\.timss))
        take.gti = meanRows(snapshots.map(\.gti))
        return take
    }

    /// Mean over the samples in which a code occurs, in the order of first occurrence.
    private static func meanRows(_ samples: [[ResearchCodeRow]]) -> [ResearchCodeRow] {
        var order: [String] = []
        var rows: [String: (latest: ResearchCodeRow, level: Double, confidence: Double, count: Double)] = [:]
        for row in samples.joined() {
            if let known = rows[row.code] {
                rows[row.code] = (row, known.level + row.level, known.confidence + row.confidence, known.count + 1)
            } else {
                order.append(row.code)
                rows[row.code] = (row, row.level, row.confidence, 1)
            }
        }
        return order.compactMap { code in
            rows[code].map { sum in
                var row = sum.latest
                row.level = sum.level / sum.count
                row.confidence = sum.confidence / sum.count
                return row
            }
        }
    }
}

// MARK: - Reflection scaffolds from coding (LAF support)

/// Seeds LAF reflection prompts with software coding / scene context (not auto-answers).
/// Keys match SessionCore `ReflectionPromptID.rawValue` (lessonGoals, studentLearningEvidence, …).
public enum CodingInformedReflection: Sendable {
    public static let lessonGoalsKey = "lessonGoals"
    public static let studentLearningEvidenceKey = "studentLearningEvidence"
    public static let instructionalStrategiesKey = "instructionalStrategies"
    public static let alternativesKey = "alternatives"

    public static func scaffoldNotes(
        coding: PedagogicalCodingResult,
        scene: TeachingSceneAssessment,
        situation: TeachingSituationID
    ) -> [String: String] {
        let preset = TeachingSituationCatalogue.preset(for: situation)
        let topIPN = coding.ipnDimensions.sorted(by: stablePedagogicalAssignmentOrder).prefix(3)
        let topGTI = coding.gtiDimensions.sorted(by: stablePedagogicalAssignmentOrder).prefix(2)
        let ipnLine = topIPN.map { "\($0.labelDE) (\(percentText($0.level)))" }.joined(separator: "; ")
        let gtiLine = topGTI.map { "\($0.labelDE) (\(percentText($0.level)))" }.joined(separator: "; ")

        return [
            lessonGoalsKey: """
            Situation \u{201E}\(preset.titleDE)\u{201C}. Vermutete Szene: \(scene.sceneType.titleDE) (Übereinstimmung \(percentText(scene.presetMatchScore))). \
            Aktivität nach TIMSS: \(coding.primaryTIMSS.titleDE). \
            Zielklarheit nach IPN: \(level(of: IPNDimensionCode.goalOrientation.rawValue, in: coding.ipnDimensions)). \
            Fachliche Klarheit nach GTI: \(level(of: GTIQualityCode.subjectClarity.rawValue, in: coding.gtiDimensions)). \
            Belegen Sie die Lernziele am Video. Die Codes beruhen nur auf sichtbaren Anordnungen und sind nicht validiert.
            """,
            studentLearningEvidenceKey: """
            Sichtbarkeit der Personen \(percentText(scene.peopleSignal)), Anordnung \(scene.layoutPattern.titleDE), \
            Personen nahe der Tafel \(percentText(scene.coPresenceSignal)). \
            Beteiligung nach GTI: \(level(of: GTIQualityCode.studentEngagementProxy.rawValue, in: coding.gtiDimensions)). \
            Welche Äußerungen und Handlungen der Lernenden im Video stützen oder widerlegen diese Hypothese?
            """,
            instructionalStrategiesKey: """
            Schwerpunkte nach IPN: \(ipnLine.isEmpty ? "–" : ipnLine). \
            Schwerpunkte nach GTI: \(gtiLine.isEmpty ? "–" : gtiLine). \
            Aktivität nach TIMSS: \(coding.primaryTIMSS.titleDE). \
            Welche Strategien der Lehrperson passen zu diesen Hinweisen und welche nicht?
            """,
            alternativesKey: """
            \(preset.mismatchHintDE) \
            \(preset.captureGuidanceDE) \
            Übereinstimmung mit der Situation: \(percentText(scene.presetMatchScore)). Welche andere Kameraposition oder Unterrichtsphase würde besser zu Ihren Zielen passen?
            """
        ]
    }

    private static func level(of code: String, in rows: [PedagogicalCodeAssignment]) -> String {
        guard let row = rows.first(where: { $0.code == code }) else { return "–" }
        return percentText(row.level)
    }
}
