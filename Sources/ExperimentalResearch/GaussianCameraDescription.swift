import Foundation
import GuidanceEngine

/// The five ways to move the virtual camera, with their German names.
public enum GaussianCameraAxis: String, CaseIterable, Identifiable, Sendable {
    case horizontal, vertical, dolly, yaw, pitch

    public var id: String { rawValue }

    public var titleDE: String {
        switch self {
        case .horizontal: return "Seitlich"
        case .vertical: return "Höhe"
        case .dolly: return "Abstand"
        case .yaw: return "Seitlicher Winkel"
        case .pitch: return "Vertikaler Winkel"
        }
    }

    public var negativeDE: String {
        switch self {
        case .horizontal, .yaw: return "nach links"
        case .vertical, .pitch: return "tiefer"
        case .dolly: return "weiter weg"
        }
    }

    public var positiveDE: String {
        switch self {
        case .horizontal, .yaw: return "nach rechts"
        case .vertical, .pitch: return "höher"
        case .dolly: return "näher"
        }
    }

    public var limit: Float {
        switch self {
        case .horizontal, .vertical: return GaussianCamera.lateralLimit
        case .dolly: return GaussianCamera.dollyLimit
        case .yaw: return GaussianCamera.yawLimitDegrees
        case .pitch: return GaussianCamera.pitchLimitDegrees
        }
    }

    public var isAngle: Bool { self == .yaw || self == .pitch }

    /// One press of a step button.
    var step: Float { isAngle ? 0.5 : limit / 10 }
}

public extension GaussianCamera {
    func value(_ axis: GaussianCameraAxis) -> Float {
        switch axis {
        case .horizontal: return horizontal
        case .vertical: return vertical
        case .dolly: return dolly
        case .yaw: return yawDegrees
        case .pitch: return pitchDegrees
        }
    }

    func setting(_ axis: GaussianCameraAxis, to value: Float) -> GaussianCamera {
        GaussianCamera(
            horizontal: axis == .horizontal ? value : horizontal,
            vertical: axis == .vertical ? value : vertical,
            dolly: axis == .dolly ? value : dolly,
            yawDegrees: axis == .yaw ? value : yawDegrees,
            pitchDegrees: axis == .pitch ? value : pitchDegrees
        )
    }

    /// Moves to the next mark of a fixed grid, so that steps in both directions meet zero exactly.
    func stepping(_ axis: GaussianCameraAxis, by steps: Int) -> GaussianCamera {
        setting(axis, to: ((value(axis) / axis.step).rounded() + Float(steps)) * axis.step)
    }

    func positionDE(_ axis: GaussianCameraAxis) -> String {
        let value = value(axis)
        guard abs(value) >= 0.0001 else { return "Originalposition" }
        let amount = axis.isAngle
            ? Self.degreesDE(value)
            : percentText(Double(max(0.01, abs(value) / axis.limit)))
        return "\(amount) \(value < 0 ? axis.negativeDE : axis.positiveDE)"
    }

    var positionDE: String {
        let moved = GaussianCameraAxis.allCases.filter { abs(value($0)) >= 0.0001 }
        guard !moved.isEmpty else { return "Ansicht an der Aufnahmeposition" }
        return moved.map { "\($0.titleDE) \(positionDE($0))" }.joined(separator: ", ")
    }

    private static func degreesDE(_ value: Float) -> String {
        let number = Double(abs(value)).formatted(
            .number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))
        )
        return "\(number) Grad"
    }
}
