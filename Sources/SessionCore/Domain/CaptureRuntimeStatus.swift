import Foundation

/// Device/capture facts shown to the operator and copied into the durable take manifest.
public struct CaptureRuntimeStatus: Equatable, Sendable {
    /// Battery level at or below which capture raises a resource warning and a recording blocker,
    /// unless the device is charging.
    public static let lowBatteryPercent = 15

    public var videoConfiguration: String
    public var audioRoute: String
    public var batteryPercent: Int?
    public var isCharging: Bool
    /// Persisted verbatim: "normal", "erhöht", "ernst", "kritisch" or "unbekannt".
    public var thermalState: String
    public var spokenAudioCheckCompleted: Bool
    /// `nil` means the platform did not provide an important-usage capacity value.
    public var availableCapacityBytes: Int64?

    public init(
        videoConfiguration: String = "Noch nicht ausgehandelt",
        audioRoute: String = "Keine Audioroute",
        batteryPercent: Int? = nil,
        isCharging: Bool = false,
        thermalState: String = "unbekannt",
        spokenAudioCheckCompleted: Bool = false,
        availableCapacityBytes: Int64? = nil
    ) {
        self.videoConfiguration = videoConfiguration
        self.audioRoute = audioRoute
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.thermalState = thermalState
        self.spokenAudioCheckCompleted = spokenAudioCheckCompleted
        self.availableCapacityBytes = availableCapacityBytes
    }

    public var batteryIsLow: Bool {
        !isCharging && batteryPercent.map { $0 <= Self.lowBatteryPercent } == true
    }
}

/// Capture estimates for the preflight storage check and the in-flight free-capacity reserve.
/// The planned duration is bounded by `CaptureSession` (1...240 minutes) and never caps a take.
public enum CaptureCapacity {
    public static let estimatedBytesPerSecond: Int64 = 1_500_000
    public static let minimumFreeCapacityBytes: Int64 = 500_000_000

    /// Clamps a planned duration to the 1...240 minute range `CaptureSession` admits.
    public static func boundedDurationMinutes(_ plannedDurationMinutes: Int) -> Int {
        min(240, max(1, plannedDurationMinutes))
    }

    /// Estimated file size for a planned duration. A planning value, never a recording cap.
    public static func maximumFileSize(forPlannedDurationMinutes plannedDurationMinutes: Int) -> Int64 {
        Int64(boundedDurationMinutes(plannedDurationMinutes)) * 60 * estimatedBytesPerSecond
    }

    /// Free space a take of the planned length needs, with the reserve at which a running take ends.
    public static func requiredBytes(plannedMinutes: Int) -> Int64 {
        maximumFileSize(forPlannedDurationMinutes: plannedMinutes) + minimumFreeCapacityBytes
    }

    /// Free space of a volume, read the same way for hint, start, running take and import. Some volumes
    /// answer the question about important data with 0 although there is space; the plain figure, which
    /// never exceeds the other one, counts then.
    public static func availableBytes(at directory: URL) throws -> Int64? {
        let values = try directory.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ])
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values.volumeAvailableCapacity.map(Int64.init) ?? values.volumeAvailableCapacityForImportantUsage
    }

    /// Never retain a device-provided route name: port types are stable capability categories.
    public static func normalizedAudioRoute(portTypeRawValues: [String]) -> String {
        let types = Array(Set(portTypeRawValues)).sorted()
        guard !types.isEmpty else { return "Keine Audioroute" }
        return "Eingangstypen: \(types.joined(separator: ", ")) · extern: \(isExternalInput(portTypeRawValues: types) ? "ja" : "nein")"
    }

    /// Raw values of `AVAudioSession.Port`: `headsetMic` reads "MicrophoneWired".
    public static func isExternalInput(portTypeRawValues: [String]) -> Bool {
        let externalTypes: Set<String> = ["MicrophoneWired", "USBAudio", "BluetoothHFP", "BluetoothLE", "LineIn"]
        return !externalTypes.isDisjoint(with: portTypeRawValues)
    }
}
