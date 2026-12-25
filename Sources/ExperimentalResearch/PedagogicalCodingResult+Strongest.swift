import Foundation

public struct PedagogicalHypothesisGroup: Equatable, Identifiable, Sendable {
    public let titleDE: String
    public let assignments: [PedagogicalCodeAssignment]
    public var id: String { titleDE }
}

public extension PedagogicalCodingResult {
    /// Weaker activations are close to the fixed floor of the rules and carry no information.
    static let displayedMinimumLevel = 0.12

    /// The strongest codes of each family, so that a long family cannot push another one off the list.
    func strongestByFamily(limit: Int = 3) -> [PedagogicalHypothesisGroup] {
        [("IPN", ipnDimensions), ("TIMSS", timssActivities), ("GTI", gtiDimensions)].compactMap { title, assignments in
            let strongest = assignments.filter { $0.level >= Self.displayedMinimumLevel }
                .sorted { $0.level == $1.level ? $0.code < $1.code : $0.level > $1.level }
                .prefix(limit)
            return strongest.isEmpty ? nil : PedagogicalHypothesisGroup(titleDE: title, assignments: Array(strongest))
        }
    }
}
