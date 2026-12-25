/// Keeps the notes to check after a take, which would otherwise vanish with their condition. In memory only.
public struct TakeNoteCollector: Equatable, Sendable {
    /// One entry per tip id, in order of first appearance.
    public private(set) var notes: [PrioritizedTip] = []

    public init() {}

    public mutating func collect(_ tips: [PrioritizedTip]) {
        for item in tips where item.presentation == .postTakeNote {
            if !notes.contains(where: { $0.tip.id == item.tip.id }) { notes.append(item) }
        }
    }

    public mutating func reset() {
        notes = []
    }
}
