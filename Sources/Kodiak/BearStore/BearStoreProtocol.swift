import Foundation

/// The read-only seam between the rest of the library and whatever happens to
/// be supplying Bear notes (the real `bearcli` shell-out, an in-memory fake in
/// tests, or a future Bear-database backend).
///
/// Conformers should be safe to use from any concurrency domain — pure value
/// types or actor-isolated implementations both satisfy this.
public protocol BearStoreProtocol: Sendable {
    /// Returns every note whose tag list contains `tag` or any descendant tag
    /// (e.g. searching for `"blog"` should also return notes tagged
    /// `"blog/swift"`).
    func search(tag: String) async throws -> [BearNote]

    /// Returns the attachments associated with a single note.
    func attachments(noteID: String) async throws -> [BearAttachmentRef]

    /// Lightweight metadata-only listing of notes tagged `tag` (or any
    /// descendant). Returns the id, title, modification date, and tags for
    /// each matching note — no content. Used by the incremental watch loop
    /// to discover which notes have changed since the last poll without
    /// paying for full-content fetches.
    func listSummaries(tag: String) async throws -> [BearNoteSummary]

    /// Returns the full note with the given id (metadata + content).
    func note(id: String) async throws -> BearNote
}

/// Errors raised by `BearStoreProtocol` implementations.
public enum BearStoreError: Error, CustomStringConvertible, Equatable {
    /// The `bearcli` executable could not be located on disk.
    case bearcliNotFound(URL)
    /// `bearcli` exited with a non-zero status; the captured stderr is provided
    /// for diagnostics.
    case bearcliFailed(exitCode: Int32, stderr: String)
    /// `bearcli`'s JSON output failed to decode into the expected DTO shape.
    case decodingFailed(String)

    public var description: String {
        switch self {
        case .bearcliNotFound(let url):
            return "bearcli not found at \(url.path)"
        case .bearcliFailed(let exitCode, let stderr):
            return "bearcli failed with exit code \(exitCode): \(stderr)"
        case .decodingFailed(let message):
            return "Failed to decode bearcli output: \(message)"
        }
    }
}
