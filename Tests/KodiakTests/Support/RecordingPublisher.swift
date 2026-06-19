import Foundation
@testable import Kodiak

/// Test-only `Publisher` that captures every artifact handed to `publish` in
/// memory, in order. Tests inspect `artifacts` afterwards.
///
/// Repeated calls to `publish` append, mirroring the real-world case of a
/// pipeline emitting in batches.
final class RecordingPublisher: Publisher, @unchecked Sendable {
    private(set) var artifacts: [SiteArtifact] = []

    func publish(_ artifacts: [SiteArtifact]) async throws {
        self.artifacts.append(contentsOf: artifacts)
    }
}
