import Foundation

/// A single file the build pipeline emits — a rendered HTML page, the shared
/// stylesheet, or a copied attachment.
///
/// Artifacts are passed to a `Publisher` for materialisation. `path` is always
/// a forward-slash-separated relative path; the publisher is responsible for
/// translating that to its target medium (filesystem, S3 keys, etc.).
public struct SiteArtifact: Equatable, Sendable {
    /// What the artifact's bytes are. Text is held as `String` so publishers
    /// can choose an encoding (default UTF-8); binary blobs travel as `Data`.
    /// `removal` carries no payload — it signals "make this path not exist",
    /// used by the watch loop to clean up orphaned post directories.
    public enum Contents: Equatable, Sendable {
        case text(String)
        case data(Data)
        case removal
    }

    /// Classification of the artifact. Publishers may inspect this to apply
    /// content-type defaults, but the path remains authoritative.
    public enum Kind: Equatable, Sendable {
        case postHTML(postID: String)
        case pageHTML(pageID: String)
        case indexHTML
        case stylesheet
        case attachment(postID: String)
        case tagIndexHTML(tag: String)
        case feedXML
        case siteImage
        case deletion
    }

    /// Forward-slash, relative path (e.g. `"posts/my-post/index.html"`).
    public let path: String
    public let contents: Contents
    public let kind: Kind

    public init(path: String, contents: Contents, kind: Kind) {
        self.path = path
        self.contents = contents
        self.kind = kind
    }
}
