import Foundation

/// Measures the production models on one synthetic room against ray-traced ground truth.
/// The floors guard against regressions. They say nothing about real classrooms.
@main struct QualityBench {
    private typealias Floor = (psnr: Double, ssim: Double, missedHatch: Double)

    /// Slightly below the measured values of each room.
    private static func floor(_ model: GaussianModel, in room: ClassroomFixture.Room) -> Floor {
        switch (model, room) {
        case (.depth, .classroom): return (22, 0.79, 0.32)
        case (.depth, .seminar): return (23.5, 0.86, 0.24)
        case (.depth, .hall): return (23.3, 0.81, 0.28)
        case (.sharp, .classroom): return (23.4, 0.815, 0.18)
        case (.sharp, .seminar): return (23.2, 0.855, 0.15)
        case (.sharp, .hall): return (27, 0.895, 0.08)
        }
    }

    static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst()), models = BenchModels(arguments: arguments)
        guard arguments.count > 3, let room = ClassroomFixture.Room(rawValue: arguments[3]) else { return require(false, "Expected a room") }
        let bench = try await BenchRoom(room, models: models.models), truths = BenchTruth(room: bench.fixture)
        for (model, scene) in bench.scenes {
            let mean = runViews(truths, scale: scene.unitsPerMetre(bench.truth, tangent: bench.fixture.tangent),
                                label: "\(room.rawValue)-\(model)", out: models.output, verbose: false) {
                scene.composed($0, width: $1, height: $2)
            }
            let floor = floor(model, in: room)
            require(mean.psnr >= floor.psnr && mean.ssim >= floor.ssim && mean.missedHatch <= floor.missedHatch,
                    "\(model) fell below its quality floor in \(room.rawValue): PSNR \(floor.psnr), SSIM \(floor.ssim), missed \(floor.missedHatch)")
        }
        print("PASS: moved views of the \(room.rawValue) stay above the quality floors")
    }
}
