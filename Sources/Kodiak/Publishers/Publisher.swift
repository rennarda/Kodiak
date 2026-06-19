import Foundation

/// The write-side seam between the build pipeline and its destination.
///
/// `publish` receives the full set of artifacts in one call so a publisher can
/// batch transactions (e.g. upload to a temporary prefix and swap it in atomically).
public protocol Publisher: Sendable {
    func publish(_ artifacts: [SiteArtifact]) async throws
}

/// Errors raised by `Publisher` implementations.
public enum PublishError: Error, CustomStringConvertible, Equatable {
    /// An underlying I/O operation failed for the given artifact path.
    case ioFailed(path: String, underlying: String)

    public var description: String {
        switch self {
        case .ioFailed(let path, let underlying):
            return "Failed to publish '\(path)': \(underlying)"
        }
    }
}
