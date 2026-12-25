import Foundation
import Combine
import CoreMotion
import GuidanceEngine

/// Publishes device attitude + motion stability metrics for the guidance engine.
///
/// Uses CoreMotion device motion. Both values are nil whenever nothing is measured, so that a
/// missing sensor never reads as a level, steady camera. Only the Simulator gets synthetic values.
@MainActor
final class MotionService: ObservableObject {
    @Published private(set) var orientation: OrientationSample?
    private(set) var motionMetrics: MotionMetrics?

    private let manager = CMMotionManager()
    private let queue = OperationQueue()
    private var tracker = MotionStabilityTracker()
    private var generation = 0

    init() { queue.maxConcurrentOperationCount = 1 }

    /// Start ~15 Hz device-motion updates (or synthetic values in Simulator).
    func start() {
        generation &+= 1
        let activeGeneration = generation
        tracker.reset()
        clear()
        guard manager.isDeviceMotionAvailable else {
#if targetEnvironment(simulator)
            startSyntheticMotion()
#endif
            return
        }
        manager.deviceMotionUpdateInterval = 1.0 / 15.0
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, error in
            guard let motion else {
                self?.handleUnavailableMotion(error, generation: activeGeneration)
                return
            }
            self?.publish(motion, error: error, generation: activeGeneration)
        }
    }

#if targetEnvironment(simulator)
    private func startSyntheticMotion() {
        motionMetrics = .stable
        orientation = OrientationSample(pitchDegrees: 3, rollDegrees: 1, yawDegrees: 0)
    }
#endif

    private func clear() {
        motionMetrics = nil
        orientation = nil
    }

    private nonisolated func handleUnavailableMotion(_ error: Error?, generation: Int) {
        guard error != nil else { return }
        Task { @MainActor [weak self] in
            guard let self, self.generation == generation else { return }
            self.manager.stopDeviceMotionUpdates()
            self.clear()
        }
    }

    private nonisolated func publish(_ motion: CMDeviceMotion, error: Error?, generation: Int) {
        let gravity = motion.gravity
        // Gravity, not Euler attitude: Euler angles are measured from a flat phone and break for an
        // upright tripod mount (yaw is unstable in portrait). Panning is covered by the gyro rate below.
        let sample = OrientationSample(
            gravityX: gravity.x,
            gravityY: gravity.y,
            gravityZ: gravity.z,
            mount: .inferred(gravityX: gravity.x, gravityY: gravity.y)
        )
        let sampleTime = Date(timeIntervalSinceNow: motion.timestamp - ProcessInfo.processInfo.systemUptime)
        let gyro = motion.rotationRate
        let gyroMagnitude = sqrt(gyro.x * gyro.x + gyro.y * gyro.y + gyro.z * gyro.z) * 180.0 / .pi
        Task { @MainActor [weak self] in
            self?.apply(sample, gyroMagnitude: gyroMagnitude, at: sampleTime, error: error, generation: generation)
        }
    }

    private func apply(
        _ sample: OrientationSample,
        gyroMagnitude: Double,
        at sampleTime: Date,
        error: Error?,
        generation: Int
    ) {
        guard self.generation == generation else { return }
        motionMetrics = tracker.update(orientation: sample, at: sampleTime, gyroDegreesPerSecond: gyroMagnitude)
        orientation = sample
    }

    /// Stop hardware updates and reset the stability tracker.
    func stop() {
        generation &+= 1
        manager.stopDeviceMotionUpdates()
        tracker.reset()
        clear()
    }
}
