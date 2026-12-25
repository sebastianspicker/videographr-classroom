import Foundation

/// Geometry of the reflection timeline: where notes sit, which note a tap means, and which
/// times the ruler shows. Positions are fractions of the media duration, independent of size.
public struct ReflectionTimeline: Equatable, Sendable {
    public struct Mark: Equatable, Identifiable, Sendable {
        public enum Kind: Equatable, Sendable {
            case moment, range, wholeMedia

            fileprivate var rank: Int {
                switch self {
                case .moment: 0
                case .range: 1
                case .wholeMedia: 2
                }
            }
        }

        public let id: UUID
        public let prompt: ReflectionPromptID
        public let kind: Kind
        public let startMilliseconds: Int64
        public let endMilliseconds: Int64
        public let startFraction: Double
        public let endFraction: Double
    }

    public let durationMilliseconds: Int64
    /// Ordered by start time, then by creation, so that reading order matches playback.
    public let marks: [Mark]

    /// Returns nil without a known duration, because no position can be derived then.
    public init?(annotations: [EvidenceAnnotation], mediaAssetID: UUID, durationMilliseconds: Int64?) {
        guard let duration = durationMilliseconds, duration > 0 else { return nil }
        self.durationMilliseconds = duration
        marks = annotations
            .filter { $0.mediaAssetID == mediaAssetID }
            .sorted { ($0.startMilliseconds, $0.createdAt) < ($1.startMilliseconds, $1.createdAt) }
            .compactMap { annotation in
                guard let prompt = ReflectionPromptID(rawValue: annotation.promptIdentifier) else { return nil }
                // 0 to 0 is the stored form of "whole video".
                let whole = annotation.startMilliseconds == 0 && annotation.endMilliseconds == 0
                let start = min(annotation.startMilliseconds, duration)
                let end = whole ? duration : min(max(annotation.endMilliseconds, start), duration)
                return Mark(
                    id: annotation.id,
                    prompt: prompt,
                    kind: whole ? .wholeMedia : (start == end ? .moment : .range),
                    startMilliseconds: start,
                    endMilliseconds: end,
                    startFraction: Double(start) / Double(duration),
                    endFraction: Double(end) / Double(duration)
                )
            }
    }

    public func marks(for prompt: ReflectionPromptID) -> [Mark] {
        marks.filter { $0.prompt == prompt }
    }

    /// The mark a tap refers to. A moment within the tolerance wins over a range around it, then the
    /// nearest and the shorter one. A note on the whole video fills its row, so it answers only to a
    /// tap near its rail.
    public func mark(at fraction: Double, in prompt: ReflectionPromptID, tolerance: Double, isNearRail: Bool = true) -> Mark? {
        guard fraction.isFinite else { return nil }
        return marks(for: prompt)
            .filter { isNearRail || $0.kind != .wholeMedia }
            .map { mark in
                (mark, max(0, max(mark.startFraction - fraction, fraction - mark.endFraction)))
            }
            .filter { $0.1 <= tolerance }
            .min { left, right in
                (left.0.kind.rank, left.1, left.0.endFraction - left.0.startFraction)
                    < (right.0.kind.rank, right.1, right.0.endFraction - right.0.startFraction)
            }?.0
    }

    public func milliseconds(at fraction: Double) -> Int64 {
        guard fraction.isFinite else { return 0 }
        return Int64((min(1, max(0, fraction)) * Double(durationMilliseconds)).rounded())
    }

    public func fraction(at milliseconds: Int64) -> Double {
        min(1, max(0, Double(milliseconds) / Double(durationMilliseconds)))
    }

    /// Round times for the ruler, always starting at zero and never more than `maximumCount`.
    public func rulerMilliseconds(maximumCount: Int) -> [Int64] {
        let steps: [Int64] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1_800, 3_600].map { $0 * 1_000 }
        let count = Int64(max(2, maximumCount))
        let fitting = steps.first { durationMilliseconds / $0 < count }
        let step = fitting ?? ((durationMilliseconds / count / 3_600_000) + 1) * 3_600_000
        return Array(stride(from: 0, through: durationMilliseconds, by: Int64.Stride(step)))
    }
}

public extension ReflectionPromptID {
    /// Short name for a timeline row.
    var laneTitleDE: String {
        switch self {
        case .lessonGoals: "Ziele"
        case .studentLearningEvidence: "Lernen"
        case .instructionalStrategies: "Strategien"
        case .alternatives: "Alternativen"
        }
    }

    /// Position in the fixed order of the four questions, starting at 1.
    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}
