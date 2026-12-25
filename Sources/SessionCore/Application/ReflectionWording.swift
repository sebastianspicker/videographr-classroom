import Foundation

/// Minutes and seconds as shown and typed in the reflection. Minutes run past 59, so that a typed
/// time never needs a third part.
public enum MediaTimecode {
    public static func text(_ milliseconds: Int64) -> String {
        let seconds = max(0, milliseconds / 1_000)
        return String(format: "%02lld:%02lld", seconds / 60, seconds % 60)
    }

    /// "45 Minuten", rounded; below one minute "35 Sekunden".
    public static func durationDE(_ milliseconds: Int64) -> String {
        let seconds = Int(max(0, milliseconds) / 1_000)
        return CaptureProgress.spokenDE(seconds: seconds < 60 ? seconds : (seconds + 30) / 60 * 60)
    }

    /// "12 Minuten 30 Sekunden von 45 Minuten", for VoiceOver.
    public static func positionDE(_ milliseconds: Int64, of duration: Int64) -> String {
        "\(CaptureProgress.spokenDE(seconds: Int(milliseconds / 1_000))) von \(CaptureProgress.spokenDE(seconds: Int(duration / 1_000)))"
    }
}

public extension ReflectionPromptID {
    /// The question's name without its number.
    var nameDE: String { titleDE.split(separator: " ", maxSplits: 1).last.map(String.init) ?? titleDE }
}

public extension EvidenceAnnotation {
    /// 0 to 0 is the stored form of "whole video".
    var coversWholeMedia: Bool { startMilliseconds == 0 && endMilliseconds == 0 }

    /// "12:34", "12:34–13:32" or "Ganzes Video".
    var timeTextDE: String {
        if coversWholeMedia { return "Ganzes Video" }
        let start = MediaTimecode.text(startMilliseconds), end = MediaTimecode.text(endMilliseconds)
        return start == end ? start : "\(start)–\(end)"
    }

    /// "Notiz bei 12:34 bis 13:32", or with the question's short name "Notiz zu Lernen bei 12:34".
    func referenceDE(namingQuestion: Bool = false) -> String {
        let question = namingQuestion ? ReflectionPromptID(rawValue: promptIdentifier).map { " zu \($0.laneTitleDE)" } ?? "" : ""
        if coversWholeMedia { return "Notiz\(question) zum ganzen Video" }
        return "Notiz\(question) bei " + timeTextDE.replacingOccurrences(of: "–", with: " bis ")
    }
}

public extension CaptureSession {
    /// Tells the recordings of a session apart: "Eigene Aufnahme, 24.12., 09:05, 45 Minuten", or the
    /// file name of an imported video with its length.
    func mediaLabelDE(for asset: SessionMediaAsset, timeZone: TimeZone = .current) -> String {
        var parts: [String]
        switch asset.role {
        case .ownRecorded:
            let start = takeManifests.first { $0.mediaAssetID == asset.id }?.startedAt ?? asset.createdAt
            parts = ["Eigene Aufnahme", start.dayAndTimeDE(timeZone: timeZone)]
        case .otherImported:
            let name = asset.originalFileName?.trimmed ?? ""
            parts = [name.isEmpty ? "Importiertes Video" : name]
        }
        if let duration = asset.durationMilliseconds, duration > 0 { parts.append(MediaTimecode.durationDE(duration)) }
        return parts.joined(separator: ", ")
    }

    /// Names how many notes on this question belong to other videos, or nil.
    func notesOnOtherMediaDE(for prompt: ReflectionPromptID, mediaAssetID: UUID) -> String? {
        let count = evidenceAnnotations.filter { $0.promptIdentifier == prompt.rawValue && $0.mediaAssetID != mediaAssetID }.count
        switch count {
        case 0: return nil
        case 1: return "1 weitere Notiz zu dieser Frage gehört zu einem anderen Video dieser Sitzung."
        default: return "\(count) weitere Notizen zu dieser Frage gehören zu anderen Videos dieser Sitzung."
        }
    }
}

public extension Date {
    /// "24.12., 09:05"
    func dayAndTimeDE(timeZone: TimeZone = .current) -> String {
        var style = Date.VerbatimFormatStyle(
            format: "\(day: .twoDigits).\(month: .twoDigits)., \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "de_DE"), timeZone: timeZone, calendar: Calendar(identifier: .gregorian)
        )
        style.timeZone = timeZone
        return formatted(style)
    }
}

public extension ReflectionTimeline {
    struct RulerLabel: Equatable, Identifiable, Sendable {
        public let id: Int64
        public let text: String
        public let fraction: Double
    }

    /// Ruler times as text; the last one carries the unit.
    func rulerLabelsDE(maximumCount: Int) -> [RulerLabel] {
        let times = rulerMilliseconds(maximumCount: maximumCount)
        let last = times.last ?? 0
        return times.map { time in
            let text: String
            if times.allSatisfy({ $0 % 60_000 == 0 }), last > 0 {
                text = "\(time / 60_000)" + (time == last ? " min" : "")
            } else if last < 60_000 {
                text = "\(time / 1_000)" + (time == last ? " s" : "")
            } else {
                text = MediaTimecode.text(time)
            }
            return RulerLabel(id: time, text: text, fraction: fraction(at: time))
        }
    }
}
