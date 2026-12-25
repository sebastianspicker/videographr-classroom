import Foundation

/// Rotation of the recorded image. A movie file keeps the angle it started with, so the analysed
/// frames must keep it too; otherwise the observations would describe a different image.
public struct CaptureRotation: Equatable, Sendable {
    private var latest: Double?
    private var takeExists = false

    public init() {}

    /// The angle to apply now, or nil while a take exists.
    public mutating func deviceTurned(to angle: Double) -> Double? {
        latest = angle
        return takeExists ? nil : angle
    }

    public mutating func takeStarted() { takeExists = true }

    /// The angle to catch up on after the take, if one is known.
    public mutating func takeEnded() -> Double? {
        takeExists = false
        return latest
    }
}

/// How often and how thoroughly camera frames go through Vision.
public struct VisionSchedule: Equatable, Sendable {
    public enum Load: Equatable, Sendable {
        case full
        case core
        case paused
    }

    /// Pause between the end of one run and the start of the next, so a slow run gets rest too.
    public static let interval: TimeInterval = 0.55
    /// A long take in the standard mode needs no research windows; this saves heat and battery.
    public static let recordingInterval: TimeInterval = 2

    public var isRecordingInStandardMode = false

    public init() {}

    public var currentInterval: TimeInterval { isRecordingInStandardMode ? Self.recordingInterval : Self.interval }

    /// Older results no longer count as current. The margin covers the next run itself.
    public var maximumCachedAge: TimeInterval { currentInterval + 1 }

    public func isDue(at now: TimeInterval, lastEnd: TimeInterval?) -> Bool {
        lastEnd.map { now - $0 >= currentInterval } ?? true
    }

    public static func load(for thermalState: ProcessInfo.ThermalState) -> Load {
        switch thermalState {
        case .critical: return .paused
        case .serious: return .core
        default: return .full
        }
    }
}

/// When a running take has to be ended because its consent runs out.
public enum CaptureAuthorizationDeadline {
    /// Leaves time to close the file while the consent is still valid.
    public static let margin: TimeInterval = 30

    public static func delay(until expiry: Date, from now: Date) -> TimeInterval {
        max(0, expiry.timeIntervalSince(now) - margin)
    }
}

/// The microphone in use. Kept in memory only, because the identifiers belong to a device.
public struct CaptureAudioInput: Equatable, Sendable {
    public let portType: String
    public let portID: String
    public let dataSourceID: String?

    public init(portType: String, portID: String, dataSourceID: String?) {
        self.portType = portType
        self.portID = portID
        self.dataSourceID = dataSourceID
    }

    /// The data source tells the built-in microphones apart; it only counts when both sides name one.
    public func isSameMicrophone(as other: CaptureAudioInput) -> Bool {
        guard portType == other.portType, portID == other.portID else { return false }
        guard let dataSourceID, let otherSource = other.dataSourceID else { return true }
        return dataSourceID == otherSource
    }
}

/// A spoken check counts only for the microphone it listened to.
public enum SpokenAudioCheckValidity {
    public static let microphoneChangedDE = "Mikrofon gewechselt, Sprechprobe bitte wiederholen."

    /// An unknown current input, as between two routes, proves no change.
    public static func holds(checked: CaptureAudioInput?, current: CaptureAudioInput?) -> Bool {
        guard let checked, let current else { return true }
        return checked.isSameMicrophone(as: current)
    }
}

/// Reports each appearance and disappearance of a battery, heat or storage warning once.
public struct CaptureResourceWarningLog: Equatable, Sendable {
    private var active: [String: CaptureResourceWarning] = [:]
    private var thermalState: String?

    public init() {}

    /// Notes for what changed since the last call. The titles carry percentages and minutes that
    /// move all the time, so only the kind of warning and the heat level count as a change.
    public mutating func changes(for status: CaptureRuntimeStatus) -> [String] {
        let current = CaptureResourceWarning.current(for: status)
        var notes: [String] = []
        for warning in current {
            let heatChanged = warning.id == "thermal" && thermalState != status.thermalState
            guard active[warning.id] == nil || heatChanged else { continue }
            let level = warning.id == "thermal" ? " (\(status.thermalState))" : ""
            notes.append("Gerätewarnung: \(warning.titleDE)\(level).")
        }
        let ended = active.values.filter { old in !current.contains { $0.id == old.id } }
        notes += ended.sorted { $0.id < $1.id }.map { "Gerätewarnung beendet: \($0.titleDE)." }
        active = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        thermalState = status.thermalState
        return notes
    }
}

/// Whether the device may lock itself. A framed phone waiting for the lesson must stay on.
public enum CaptureIdleTimerRule {
    public static func keepsDeviceAwake(previewIsRunning: Bool, takeIsOpen: Bool) -> Bool {
        previewIsRunning || takeIsOpen
    }
}
