import Foundation

/// A `Publisher` that writes artifacts to a directory on the local filesystem.
///
/// Each artifact's `path` is interpreted as a forward-slash-separated relative
/// path under `rootDirectory`. Intermediate directories are created as needed,
/// text artifacts are written as UTF-8, and existing files are overwritten
/// atomically.
public struct FileSystemPublisher: Publisher {
    public let rootDirectory: URL

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    public func publish(_ artifacts: [SiteArtifact]) async throws {
        for artifact in artifacts {
            // `appendingPathComponent` on a URL with a forward-slash-separated
            // string preserves the inner separators on POSIX, so an artifact
            // path like "posts/foo/index.html" resolves correctly under the
            // root. We split the path into a relative URL first to ensure
            // intermediate directories are created.
            let destination = rootDirectory.appendingPathComponent(artifact.path)

            if case .removal = artifact.contents {
                // Best-effort delete. Missing paths are fine (the artifact
                // may describe a stale slug that's already been cleaned
                // up); other failures surface so the user can investigate.
                let fm = FileManager.default
                guard fm.fileExists(atPath: destination.path) else { continue }
                do {
                    try fm.removeItem(at: destination)
                } catch {
                    throw PublishError.ioFailed(
                        path: artifact.path,
                        underlying: "removeItem: \(error.localizedDescription)"
                    )
                }
                continue
            }

            let parent = destination.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(
                    at: parent,
                    withIntermediateDirectories: true
                )
            } catch {
                throw PublishError.ioFailed(
                    path: artifact.path,
                    underlying: "createDirectory: \(error.localizedDescription)"
                )
            }

            do {
                switch artifact.contents {
                case .text(let body):
                    try body.write(to: destination, atomically: true, encoding: .utf8)
                case .data(let data):
                    try data.write(to: destination, options: .atomic)
                case .removal:
                    break // handled above
                }
            } catch {
                throw PublishError.ioFailed(
                    path: artifact.path,
                    underlying: error.localizedDescription
                )
            }
        }
    }
}
