import Foundation
import Markdown

/// Where a rendered Markdown body is going to live in the published site.
/// The renderer uses this to compute the right relative path prefixes for
/// wiki-links and tag-page links — the same target page is reached via a
/// different sequence of `../` segments from a post page vs a tag page.
public enum RenderContext: Sendable, Equatable {
    /// `posts/<slug>/index.html`
    case post
    /// `pages/<slug>/index.html`
    case page
    /// A header/pinned/footer section rendered into the page identified by
    /// the associated context. The section inherits the page's path so its
    /// wiki-links resolve correctly.
    indirect case section(in: RenderContext)
    /// The site's `index.html` at the root.
    case index
    /// `posts/tags/<slug>/index.html`
    case tagPage
}

/// Composes the Bear-flavoured Markdown rendering pipeline.
///
/// Pipeline:
/// 1. `BearMarkdownPreprocessor` rewrites Bear-specific tokens
///    (`[[Note]]`, `==highlight==`, `~underline~`, `#tag`) in plain-text
///    contexts. The configured `sourceTag` is removed; every other tag is
///    wrapped in `<a class="tag" …>`.
/// 2. swift-markdown parses the preprocessed text into a `Document`.
/// 3. `EmptyParagraphRemover` drops paragraphs left with no visible content
///    (e.g. a paragraph whose only content was the source tag).
/// 4. `AlertRewriter` converts GitHub-style alert blockquotes
///    (`> [!NOTE] …`) into styled `<aside class="alert alert-…">` blocks.
/// 5. `BlockquoteParagraphSplitter` splits each `>`-line into its own
///    paragraph — matches Bear's export behaviour.
/// 6. `HTMLFormatter` serialises the document to an HTML body fragment
///    (no surrounding `<html>`/`<body>` — the SiteBuilder owns the page
///    chrome).
public struct Renderer {
    public let slugByTitle: [String: SlugTarget]
    public let sourceTag: String

    public init(slugByTitle: [String: SlugTarget], sourceTag: String = "blog") {
        self.slugByTitle = slugByTitle
        self.sourceTag = sourceTag
    }

    /// Returns an HTML body fragment for `markdown` rendered for the given
    /// `context`. The context drives the relative path prefixes used by the
    /// wiki-link and tag-link resolvers; it does not change the Markdown
    /// rules themselves.
    public func renderBody(markdown: String, context: RenderContext = .post) -> String {
        let prefixes = Renderer.prefixes(for: context)
        let preprocessor = BearMarkdownPreprocessor(
            slugByTitle: slugByTitle,
            postsPathPrefix: prefixes.posts,
            pagesPathPrefix: prefixes.pages,
            sourceTag: sourceTag,
            tagsPathPrefix: prefixes.tags
        )
        let preprocessed = preprocessor.preprocess(markdown)
        let document = Document(parsing: preprocessed)
        let cleaned = document
            .removingEmptyParagraphs()
            .rewritingAlerts()
            .splittingBlockquoteParagraphs()
        return HTMLFormatter.format(cleaned)
    }

    /// Relative URL prefixes for each render context, computed once and
    /// passed into the preprocessor.
    ///
    /// The numbers are derived from the directory each render context's
    /// HTML lives in:
    ///
    ///   - `posts/<slug>/index.html`    — two levels deep
    ///   - `pages/<slug>/index.html`    — two levels deep
    ///   - `posts/tags/<slug>/…`         — three levels deep
    ///   - `index.html`                  — at the root
    static func prefixes(for context: RenderContext) -> (posts: String, pages: String, tags: String) {
        switch context {
        case .post:
            // From posts/<slug>/: ../<other-slug>/ for posts, ../../pages/<x>/ for pages,
            // ../tags/<x>/ for tag pages.
            return (posts: "..", pages: "../../pages", tags: "../tags")
        case .page:
            // From pages/<slug>/: ../<other-page>/ for pages, ../../posts/<x>/ for posts,
            // ../../posts/tags/<x>/ for tag pages.
            return (posts: "../../posts", pages: "..", tags: "../../posts/tags")
        case .index:
            // From the site root: posts/<x>/ for posts, pages/<x>/ for pages,
            // posts/tags/<x>/ for tag pages.
            return (posts: "posts", pages: "pages", tags: "posts/tags")
        case .tagPage:
            // From posts/tags/<slug>/: ../../<post>/ for posts, ../../../pages/<x>/ for pages,
            // ../<other-tag>/ for tag pages.
            return (posts: "../..", pages: "../../../pages", tags: "..")
        case .section(let inner):
            // Section content is rendered for the page it sits in, so the
            // prefixes match that page's context exactly.
            return prefixes(for: inner)
        }
    }
}
