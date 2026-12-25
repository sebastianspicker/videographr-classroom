import Foundation

/// The part of the recording a note will refer to. The screen always shows exactly what
/// `resolved(playhead:durationMilliseconds:)` returns, and that is what gets saved.
public enum AnnotationSelection: Equatable, Sendable {
    /// Nothing chosen yet: the current moment, moving with playback.
    case followsPlayhead
    /// Fixed as soon as the person starts writing.
    case moment(Int64)
    /// In point set; the range runs to the playhead until an out point is set.
    case open(start: Int64)
    case range(start: Int64, end: Int64)
    case wholeMedia

    public struct Interval: Equatable, Sendable {
        public let startMilliseconds: Int64
        public let endMilliseconds: Int64
    }

    /// The range of a stored note, to change it.
    public init(_ annotation: EvidenceAnnotation) {
        self = annotation.coversWholeMedia ? .wholeMedia
            : annotation.startMilliseconds == annotation.endMilliseconds
                ? .moment(annotation.startMilliseconds)
                : .range(start: annotation.startMilliseconds, end: annotation.endMilliseconds)
    }

    public mutating func startWriting(at playhead: Int64) {
        if self == .followsPlayhead { self = .moment(playhead) }
    }

    public mutating func setStart(at playhead: Int64) {
        if case let .range(_, end) = self, end > playhead {
            self = .range(start: playhead, end: end)
        } else {
            self = .open(start: playhead)
        }
    }

    public var hasStart: Bool {
        switch self {
        case .open, .range, .moment: true
        case .followsPlayhead, .wholeMedia: false
        }
    }

    /// Without an in point there is nothing to end; the control is disabled then.
    public mutating func setEnd(at playhead: Int64) {
        switch self {
        case let .open(start), let .moment(start), let .range(start, _):
            self = start == playhead ? .moment(start) : .range(start: min(start, playhead), end: max(start, playhead))
        case .followsPlayhead, .wholeMedia:
            break
        }
    }

    /// Takes over typed times. A moment moves as a whole when only its start is typed. Returns false
    /// and changes nothing if the times do not fit together or lie outside the recording.
    public mutating func enter(start: Int64?, end: Int64?, playhead: Int64, durationMilliseconds duration: Int64) -> Bool {
        let shown = resolved(playhead: playhead, durationMilliseconds: duration)
        let isMoment = shown.startMilliseconds == shown.endMilliseconds
        let newStart = start ?? shown.startMilliseconds
        let newEnd = end ?? (isMoment ? newStart : shown.endMilliseconds)
        // Times are shown in whole seconds, so equal seconds are one moment to the person typing.
        let sameSecond = newStart / 1_000 == newEnd / 1_000
        guard newStart >= 0, sameSecond || newStart < newEnd, max(newStart, newEnd) <= duration else { return false }
        self = sameSecond ? .moment(newStart) : .range(start: newStart, end: newEnd)
        return true
    }

    /// The interval in stored form. 0 to 0 means "whole video" there, so a note at the very
    /// beginning covers the first second instead.
    public func resolved(playhead: Int64, durationMilliseconds: Int64) -> Interval {
        let duration = max(0, durationMilliseconds)
        func clamp(_ value: Int64) -> Int64 { min(max(0, value), duration) }
        let bounds: (Int64, Int64)
        switch self {
        case .wholeMedia: return Interval(startMilliseconds: 0, endMilliseconds: 0)
        case .followsPlayhead: bounds = (clamp(playhead), clamp(playhead))
        case let .moment(time): bounds = (clamp(time), clamp(time))
        case let .open(start): bounds = (min(clamp(start), clamp(playhead)), max(clamp(start), clamp(playhead)))
        case let .range(start, end): bounds = (min(clamp(start), clamp(end)), max(clamp(start), clamp(end)))
        }
        // Timecodes are shown and typed in whole seconds; below one second would read as 00:00 too.
        return bounds.1 < 1_000
            ? Interval(startMilliseconds: 0, endMilliseconds: min(1_000, duration))
            : Interval(startMilliseconds: bounds.0, endMilliseconds: bounds.1)
    }
}

/// The range of each question's draft, so that a draft keeps its place while another one is written.
public struct DraftSelections: Equatable, Sendable {
    private var chosen: [ReflectionPromptID: AnnotationSelection] = [:]

    public init() {}

    public subscript(prompt: ReflectionPromptID) -> AnnotationSelection {
        get { chosen[prompt] ?? .followsPlayhead }
        set { chosen[prompt] = newValue == .followsPlayhead ? nil : newValue }
    }

    /// Somebody may mark a place first and choose the question afterwards. As long as nothing was
    /// written, the place goes along, unless the other question already has one.
    public mutating func turn(from old: ReflectionPromptID, to new: ReflectionPromptID, oldHasText: Bool) {
        guard old != new, !oldHasText, chosen[new] == nil, let selection = chosen.removeValue(forKey: old) else { return }
        chosen[new] = selection
    }
}
