import Foundation

/// A single Bear note as returned by the underlying `bearcli` data source.
///
/// `content` is the raw Markdown body Bear stores, which may begin with a TOML
/// `+++` frontmatter block — the `PostIndex` layer is responsible for parsing
/// that out.
public struct BearNote: Equatable, Sendable {
    public let id: String
    public let title: String
    public let creationDate: Date
    public let modificationDate: Date
    /// Full tag paths as Bear reports them (e.g. `["blog", "blog/swift"]`).
    public let tags: [String]
    /// Raw Markdown source for the note, including any frontmatter.
    public let content: String

    public init(
        id: String,
        title: String,
        creationDate: Date,
        modificationDate: Date,
        tags: [String],
        content: String
    ) {
        self.id = id
        self.title = title
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.tags = tags
        self.content = content
    }
}

/// Metadata-only summary of a note used by the incremental watch loop to
/// detect changes without paying for full-content fetches.
public struct BearNoteSummary: Equatable, Sendable {
    public let id: String
    public let title: String
    public let modificationDate: Date
    public let tags: [String]

    public init(id: String, title: String, modificationDate: Date, tags: [String]) {
        self.id = id
        self.title = title
        self.modificationDate = modificationDate
        self.tags = tags
    }
}

/// A reference to a file that Bear has stored as an attachment of a note.
///
/// `fileURL` points at the on-disk location Bear uses; downstream code copies
/// or reads the bytes from there when emitting the static site.
public struct BearAttachmentRef: Equatable, Sendable {
    public let id: String
    public let noteID: String
    public let filename: String
    public let fileURL: URL

    public init(id: String, noteID: String, filename: String, fileURL: URL) {
        self.id = id
        self.noteID = noteID
        self.filename = filename
        self.fileURL = fileURL
    }
}
