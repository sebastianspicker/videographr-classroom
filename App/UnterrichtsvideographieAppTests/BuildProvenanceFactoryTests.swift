import SessionCore
import XCTest

@testable import Unterrichtsvideographie

final class BuildProvenanceFactoryTests: XCTestCase {
    /// Persisted algorithm identifiers must stay byte-identical across refactors.
    func testComposedAlgorithmVersionsArePinned() {
        XCTAssertEqual(
            BuildProvenanceFactory.capture(for: .evidenceSafe).algorithmVersion,
            "capture-observability-v2"
        )
        XCTAssertEqual(
            BuildProvenanceFactory.capture(for: .experimentalResearch).algorithmVersion,
            "capture-observability-v2+experimental-coding-rules-v2+frame-windows-v3"
        )
        XCTAssertEqual(BuildProvenanceFactory.export.algorithmVersion, "study-package-v1")
        XCTAssertEqual(
            BuildProvenanceFactory.researchArtifact.algorithmVersion,
            "capture-observability-v2+experimental-coding-rules-v2+frame-windows-v3"
        )
    }
}
