import Foundation

/// Keeps one loaded depth model between two generations. Loading cannot be cancelled, so a load
/// that began before `discard()` must not bring the model back into memory.
public final class GaussianModelCache<Model: Sendable>: @unchecked Sendable {
    public struct LoadToken: Sendable {
        fileprivate let generation: Int
    }

    private let lock = NSLock()
    private var entry: (source: URL, model: Model)?
    private var generation = 0

    public init() {}

    public func model(for source: URL) -> Model? {
        lock.withLock { entry?.source == source ? entry?.model : nil }
    }

    public func beginLoading() -> LoadToken {
        lock.withLock { LoadToken(generation: generation) }
    }

    public func insert(_ model: Model, for source: URL, token: LoadToken) {
        lock.withLock {
            guard token.generation == generation else { return }
            entry = (source, model)
        }
    }

    public func discard() {
        lock.withLock {
            generation += 1
            entry = nil
        }
    }
}
