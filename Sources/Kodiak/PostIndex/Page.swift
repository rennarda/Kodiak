import Foundation

/// A standalone, timeless page — rendered at `pages/<slug>/index.html`,
/// reachable only by direct URL or wiki-link, and absent from the
/// chronological post list, tag-index pages, and the Atom feed.
///
/// Pages share most of their per-note plumbing with `Post`
/// (frontmatter, slug derivation, draft flag, attachments). They differ
/// in that they have no `date` and no `tags` — sub-tags on a page note
/// are ignored for routing.
public struct Page: Equatable, Sendable {
    public let id: String
    public let title: String
    public let slug: String
    public let isDraft: Bool
    public let rawMarkdown: String
    public let frontmatter: Frontmatter?
    public let attachments: [BearAttachmentRef]

    public init(
        id: String,
        title: String,
        slug: String,
        isDraft: Bool,
        rawMarkdown: String,
        frontmatter: Frontmatter?,
        attachments: [BearAttachmentRef]
    ) {
        self.id = id
        self.title = title
        self.slug = slug
        self.isDraft = isDraft
        self.rawMarkdown = rawMarkdown
        self.frontmatter = frontmatter
        self.attachments = attachments
    }
}
