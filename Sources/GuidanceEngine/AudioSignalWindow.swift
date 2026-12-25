import Foundation

/// Holds audio evidence over time. A single delivery covers about 0.1 s: too short to read a level
/// from, and a clipping or dropout in it would disappear before anyone or any journal sees it.
public struct AudioSignalWindow: Sendable {
    public static let duration: TimeInterval = 5

    private var recent: [AudioLevelSample] = []
    private var newest: AudioLevelSample?
    private var interval = Aggregate()

    public init() {}

    /// Samples that were never measured are ignored.
    public mutating func append(_ sample: AudioLevelSample) {
        guard sample.isMeasured else { return }
        newest = sample
        recent.removeAll { sample.timestamp.timeIntervalSince($0.timestamp) >= Self.duration }
        recent.append(sample)
        interval.add(sample)
    }

    /// Maximum peak, mean average, maximum clipping and any dropout of the last five seconds.
    /// Once nothing is that recent, the last sample keeps its old timestamp so that it reads as stale.
    public func current(at now: Date) -> AudioLevelSample {
        var window = Aggregate()
        for sample in recent where now.timeIntervalSince(sample.timestamp) < Self.duration {
            window.add(sample)
        }
        return window.sample ?? newest ?? AudioLevelSample()
    }

    /// Everything since the previous drain; nil when nothing was measured.
    public mutating func drainInterval() -> AudioLevelSample? {
        defer { interval = Aggregate() }
        return interval.sample
    }

    public mutating func reset() {
        self = AudioSignalWindow()
    }

    private struct Aggregate: Sendable {
        private var count = 0
        private var peak = 0.0
        private var averageSum = 0.0
        private var clipping: Double?
        private var clippedCount = 0
        private var dropout = false
        private var newest: AudioLevelSample?

        mutating func add(_ sample: AudioLevelSample) {
            count += 1
            peak = max(peak, sample.peakLevel)
            averageSum += sample.averageLevel
            if let value = sample.clippingFraction {
                clipping = max(clipping ?? 0, value)
                clippedCount += value > 0 ? 1 : 0
            }
            dropout = dropout || sample.dropoutDetected
            newest = sample
        }

        var sample: AudioLevelSample? {
            guard var result = newest else { return nil }
            result.peakLevel = peak
            result.averageLevel = averageSum / Double(count)
            result.clippingFraction = clipping
            result.clippedDeliveries = clippedCount
            result.dropoutDetected = dropout
            return result
        }
    }
}
