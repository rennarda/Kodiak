import Foundation

/// A blog post derived from a single Bear note, with frontmatter applied on top
/// of Bear's metadata. This is the value type the rest of the pipeline
/// (Renderer, SiteBuilder) consumes — it intentionally hides Bear-specific
/// details such as the source tag prefix.
///
/// Field precedence:
/// - `title`: frontmatter `title` if present, else the Bear note title.
/// - `date`: frontmatter `date` if present, else the Bear note creation date.
/// - `slug`: frontmatter `slug` if present, else a derived slug from the title.
/// - `tags`: visible categories only — the bare source tag (e.g. `"blog"`) and
///   the full draft tag (e.g. `"blog/draft"`) are stripped, and the remaining
///   nested tags keep only the suffix after `<sourceTag>/`.
public struct Post: Equatable, Sendable {
    public let id: String
    public let title: String
    public let slug: String
    public let date: Date
    /// Sub-tags only — the leading `<sourceTag>/` segment has been removed and
    /// the draft tag has been dropped entirely.
    public let tags: [String]
    public let isDraft: Bool
    /// Markdown body with any leading `+++ … +++` frontmatter block removed.
    public let rawMarkdown: String
    public let frontmatter: Frontmatter?
    public let attachments: [BearAttachmentRef]

    public init(
        id: String,
        title: String,
        slug: String,
        date: Date,
        tags: [String],
        isDraft: Bool,
        rawMarkdown: String,
        frontmatter: Frontmatter?,
        attachments: [BearAttachmentRef]
    ) {
        self.id = id
        self.title = title
        self.slug = slug
        self.date = date
        self.tags = tags
        self.isDraft = isDraft
        self.rawMarkdown = rawMarkdown
        self.frontmatter = frontmatter
        self.attachments = attachments
    }
}
