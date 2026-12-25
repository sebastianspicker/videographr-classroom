import Foundation

/// Far-to-near order for premultiplied alpha compositing.
enum GaussianDrawOrder {
    private static let levels = 65_536

    /// Counting sort on depth in 65,536 steps, stable by index. A million splats take a few
    /// milliseconds; within one step the order does not show.
    static func farToNear(count: Int, depth: (Int) -> Float) -> [UInt32] {
        guard count > 0 else { return [] }
        var depths = [Float](repeating: 0, count: count)
        var nearest = Float.infinity, farthest = -Float.infinity
        for index in 0..<count {
            let value = depth(index)
            depths[index] = value
            nearest = min(nearest, value)
            farthest = max(farthest, value)
        }
        let scale = farthest > nearest ? Float(levels - 1) / (farthest - nearest) : 0
        var starts = [Int](repeating: 0, count: levels + 1)
        func level(_ index: Int) -> Int { min(levels - 1, max(0, Int((farthest - depths[index]) * scale))) }
        for index in 0..<count { starts[level(index) + 1] += 1 }
        for step in 1...levels { starts[step] += starts[step - 1] }
        return [UInt32](unsafeUninitializedCapacity: count) { order, initialized in
            for index in 0..<count {
                let step = level(index)
                order[starts[step]] = UInt32(truncatingIfNeeded: index)
                starts[step] += 1
            }
            initialized = count
        }
    }
}
