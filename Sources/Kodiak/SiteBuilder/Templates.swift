import Foundation

public struct PinnedPageTile: Equatable, Sendable {
    public let title: String
    public let slug: String
    public let backgroundPath: String?

    public init(title: String, slug: String, backgroundPath: String?) {
        self.title = title
        self.slug = slug
        self.backgroundPath = backgroundPath
    }
}

/// HTML page templates and the shared stylesheet for the v1 site.
///
/// Templates are deliberately plain Swift string interpolation (per the spec's
/// non-goals: no templating engine). Two pages exist — `postPage` for a single
/// post under `posts/<slug>/index.html`, and `indexPage` for the site root.
/// Each page links to a single hand-written stylesheet at the site root.
///
/// HTML escaping is applied to any value that originates outside the renderer
/// (titles, site title). The rendered HTML body coming in from `Renderer` is
/// trusted — `swift-markdown`'s `HTMLFormatter` produces escaped output.
public enum Templates {
    // MARK: - Post page

    /// Wraps a pre-rendered HTML body in the standard page chrome for a single
    /// post.
    ///
    /// `body` is the raw output of `Renderer.renderBody(markdown:)` and is
    /// inserted unchanged. `post.title` and `config.siteTitle` are HTML-escaped
    /// because they may contain characters that would otherwise inject markup
    /// (a note titled `<script>` must not break the page).
    ///
    /// Stylesheet and header links use the relative path `../../` because a
    /// post page lives at `posts/<slug>/index.html`, two levels below the site
    /// root.
    public static func postPage(
        post: Post,
        body: String,
        config: Config,
        headerHTML: String? = nil,
        footerHTML: String? = nil
    ) -> String {
        let escapedTitle = escapeHTML(post.title)
        let escapedSiteTitle = escapeHTML(config.siteTitle)
        let iso = isoDateFormatter.string(from: post.date)
        let humanDate = humanDateFormatter.string(from: post.date)
        let header = sectionElement(class: "site-header", html: headerHTML)
        let footer = sectionElement(class: "site-footer", html: footerHTML, tag: "footer")
        let siteIcon = siteIconLinks(relativePath: "../../icon.png", config: config)

        return """
        <!doctype html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(escapedTitle) — \(escapedSiteTitle)</title>
            <link rel="stylesheet" href="../../style.css">
            <link rel="alternate" type="application/atom+xml" title="\(escapedSiteTitle)" href="../../feed.xml">
        \(siteIcon)
          </head>
          <body class="site-page site-page--post">
            <header class="site-brand"><a href="../../">\(escapedSiteTitle)</a></header>
        \(header)    <main class="post-main">
              <article class="post-article">
                <h1>\(escapedTitle)</h1>
                <time datetime="\(iso)">\(humanDate)</time>
        \(body)      </article>
            </main>
        \(footer)  </body>
        </html>
        """
    }

    // MARK: - Page (standalone)

    /// Wraps a pre-rendered HTML body in the standard page chrome for a
    /// standalone page rendered at `pages/<slug>/index.html`.
    public static func pagePage(
        page: Page,
        body: String,
        config: Config,
        headerHTML: String? = nil,
        footerHTML: String? = nil
    ) -> String {
        let escapedTitle = escapeHTML(page.title)
        let escapedSiteTitle = escapeHTML(config.siteTitle)
        let header = sectionElement(class: "site-header", html: headerHTML)
        let footer = sectionElement(class: "site-footer", html: footerHTML, tag: "footer")
        let siteIcon = siteIconLinks(relativePath: "../../icon.png", config: config)

        return """
        <!doctype html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(escapedTitle) — \(escapedSiteTitle)</title>
            <link rel="stylesheet" href="../../style.css">
            <link rel="alternate" type="application/atom+xml" title="\(escapedSiteTitle)" href="../../feed.xml">
        \(siteIcon)
          </head>
          <body class="site-page site-page--standalone">
            <header class="site-brand"><a href="../../">\(escapedSiteTitle)</a></header>
        \(header)    <main class="page-main">
              <article class="page-article">
                <h1>\(escapedTitle)</h1>
        \(body)      </article>
            </main>
        \(footer)  </body>
        </html>
        """
    }

    // MARK: - Index page

    /// Produces the site index page that lists every published post in date
    /// descending order. The caller is expected to pass `index.posts` which is
    /// already sorted, but we sort defensively to keep this function pure.
    public static func indexPage(
        posts: [Post],
        postExcerptByID: [String: String] = [:],
        config: Config,
        pinnedHTML: String? = nil,
        footerHTML: String? = nil
    ) -> String {
        let escapedSiteTitle = escapeHTML(config.siteTitle)
        let sorted = posts.sorted { $0.date > $1.date }

        // Build the `<li>` list. Each link points to the post's directory
        // (`posts/<slug>/`) so the directory's `index.html` is served. The
        // title is the primary affordance with the date stacked underneath
        // as secondary metadata.
        let list = postListItems(
            posts: sorted,
            postsPrefix: "posts/",
            excerptByPostID: postExcerptByID
        )
        let pinned = sectionElement(class: "site-pinned", html: pinnedHTML)
        let footer = sectionElement(class: "site-footer", html: footerHTML, tag: "footer")
        let siteIcon = siteIconLinks(relativePath: "icon.png", config: config)
        let tagIndex = tagIndexNav(
            posts: sorted,
            tagsPrefix: "posts/tags/"
        )

        return """
        <!doctype html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(escapedSiteTitle)</title>
            <link rel="stylesheet" href="style.css">
            <link rel="alternate" type="application/atom+xml" title="\(escapedSiteTitle)" href="feed.xml">
        \(siteIcon)
          </head>
          <body class="site-page site-page--index">
            <header class="site-brand"><a href="./">\(escapedSiteTitle)</a></header>
            <main class="index-main">
        \(pinned)      <ul class="post-list">
        \(list)
              </ul>
        \(tagIndex)    </main>
        \(footer)  </body>
        </html>
        """
    }

    // MARK: - Tag page

    /// Page listing every post that carries `tag`, rendered at
    /// `posts/tags/<slug>/index.html`. Stylesheet href climbs three levels
    /// (`../../../style.css`); the header link goes to the site root.
    public static func tagPage(
        tag: String,
        posts: [Post],
        config: Config,
        headerHTML: String? = nil,
        footerHTML: String? = nil
    ) -> String {
        let escapedSiteTitle = escapeHTML(config.siteTitle)
        let escapedTag = escapeHTML(tag)
        let sorted = posts.sorted { $0.date > $1.date }

        // Tag pages live three levels deep, so each post's directory is
        // reached by climbing back to `posts/` (../../).
        let list = postListItems(posts: sorted, postsPrefix: "../../")
        let header = sectionElement(class: "site-header", html: headerHTML)
        let footer = sectionElement(class: "site-footer", html: footerHTML, tag: "footer")
        let siteIcon = siteIconLinks(relativePath: "../../../icon.png", config: config)

        return """
        <!doctype html>
        <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>#\(escapedTag) — \(escapedSiteTitle)</title>
            <link rel="stylesheet" href="../../../style.css">
            <link rel="alternate" type="application/atom+xml" title="\(escapedSiteTitle)" href="../../../feed.xml">
        \(siteIcon)
          </head>
          <body class="site-page site-page--tag">
            <header class="site-brand"><a href="../../../">\(escapedSiteTitle)</a></header>
        \(header)    <main class="tag-main">
              <h1>Posts tagged <span class="tag">#\(escapedTag)</span></h1>
              <ul class="post-list">
        \(list)
              </ul>
            </main>
        \(footer)  </body>
        </html>
        """
    }

    // MARK: - Atom feed

    /// Produces an Atom 1.0 feed document for the published posts.
    ///
    /// We use Atom (RFC 4287) over RSS 2.0 because the spec is unambiguous,
    /// content escaping is explicit, and modern feed readers handle it
    /// without quirks. URLs are absolute (built from `config.baseURL`) so
    /// the feed is meaningful when served from any path.
    ///
    /// The feed is bounded on two axes by the configuration:
    ///   * `feed_max_entries` caps the number of `<entry>` elements.
    ///   * `feed_excerpt_paragraphs` truncates each entry's `<content>` to
    ///     the first N paragraphs of the rendered body, with a
    ///     "Continue reading" link to the post page when truncation
    ///     actually happened.
    ///
    /// `bodyByPostID` should be the pre-rendered HTML body for each post —
    /// it is expected to be the output of `Renderer.renderBody`.
    public static func atomFeed(
        posts: [Post],
        bodyByPostID: [String: String],
        config: Config
    ) -> String {
        let sorted = posts.sorted { $0.date > $1.date }
        let limited = Array(sorted.prefix(max(0, config.feedMaxEntries)))
        let updated = limited.first?.date ?? Date(timeIntervalSince1970: 0)
        let feedID = absoluteURL("feed.xml", baseURL: config.baseURL)
        let siteURL = absoluteURL("", baseURL: config.baseURL)
        let siteImageXML: String
        if config.siteImage != nil {
            let iconURL = absoluteURL("icon.png", baseURL: config.baseURL)
            siteImageXML = """
              <icon>\(escapeXML(iconURL))</icon>
              <logo>\(escapeXML(iconURL))</logo>
            """
        } else {
            siteImageXML = ""
        }

        var entries: [String] = []
        entries.reserveCapacity(limited.count)
        for post in limited {
            let postURL = absoluteURL("posts/\(post.slug)/", baseURL: config.baseURL)
            let fullBody = bodyByPostID[post.id] ?? ""
            let excerpt = feedExcerpt(
                body: fullBody,
                paragraphCount: config.feedExcerptParagraphs,
                postURL: postURL
            )
            // Atom <content type="html"> requires the body to be HTML-escaped
            // as XML character data. We escape once here.
            let escapedBody = escapeXML(excerpt)
            entries.append("""
              <entry>
                <id>\(escapeXML(postURL))</id>
                <title>\(escapeXML(post.title))</title>
                <link href="\(escapeXML(postURL))" />
                <updated>\(rfc3339String(from: post.date))</updated>
                <content type="html">\(escapedBody)</content>
              </entry>
            """)
        }

        return """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <id>\(escapeXML(feedID))</id>
          <title>\(escapeXML(config.siteTitle))</title>
          <link href="\(escapeXML(siteURL))" />
          <link rel="self" href="\(escapeXML(feedID))" />
        \(siteImageXML)
          <updated>\(rfc3339String(from: updated))</updated>
          <author><name>\(escapeXML(config.author))</name></author>
        \(entries.joined(separator: "\n"))
        </feed>
        """
    }

    /// Take the first N `<p>...</p>` blocks of `body`. If the body has more
    /// than N paragraphs, the result is followed by a "Continue reading"
    /// paragraph linking to `postURL`. If `paragraphCount` is zero or
    /// negative, returns an empty string. If the body has no paragraphs,
    /// returns the body unchanged (e.g. a body that's only a code block
    /// or an aside).
    static func feedExcerpt(body: String, paragraphCount: Int, postURL: String) -> String {
        htmlExcerpt(body: body, paragraphCount: paragraphCount, continueReadingURL: postURL)
    }

    /// Same paragraph extraction as `feedExcerpt`, but without the trailing
    /// "Continue reading" paragraph because homepage rows are already links.
    /// The visible ellipsis makes the excerpt read as intentionally truncated.
    static func homepageExcerpt(body: String, paragraphCount: Int) -> String {
        htmlExcerpt(
            body: body,
            paragraphCount: paragraphCount,
            continueReadingURL: nil,
            trailingEllipsis: true
        )
    }

    private static func htmlExcerpt(
        body: String,
        paragraphCount: Int,
        continueReadingURL: String?,
        trailingEllipsis: Bool = false
    ) -> String {
        guard paragraphCount > 0 else { return "" }
        // Match `<p>...</p>` (with optional attributes), single-line mode so
        // `.` crosses newlines. Non-greedy so consecutive paragraphs don't
        // collapse into one.
        let pattern = #"(?s)<p\b[^>]*>.*?</p>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return body
        }
        let nsBody = body as NSString
        let matches = regex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
        guard !matches.isEmpty else { return body }

        let kept = matches.prefix(paragraphCount)
        let truncated = matches.count > paragraphCount
        let extracted = kept.map { nsBody.substring(with: $0.range) }.joined(separator: "\n")
        let visibleExcerpt = trailingEllipsis
            ? appendEllipsisToLastParagraph(in: extracted)
            : extracted

        guard truncated, let continueReadingURL else { return visibleExcerpt }
        let continueReading = #"<p><a href="\#(continueReadingURL)">Continue reading →</a></p>"#
        return visibleExcerpt + "\n" + continueReading
    }

    // MARK: - Post-list helper

    /// Render the index/tag-page post list rows. Each `<li>` stacks the post
    /// title on top and the date below in smaller secondary text. `postsPrefix`
    /// is everything up to (but not including) the post's slug directory —
    /// `"posts/"` on the index and `"../../"` on a tag page, which sits three
    /// levels deep.
    static func postListItems(
        posts: [Post],
        postsPrefix: String,
        excerptByPostID: [String: String] = [:]
    ) -> String {
        var items: [String] = []
        items.reserveCapacity(posts.count)
        for post in posts {
            let iso = isoDateFormatter.string(from: post.date)
            let human = humanDateFormatter.string(from: post.date)
            let escapedTitle = escapeHTML(post.title)
            let excerpt = postListExcerpt(excerptByPostID[post.id])
            items.append("""
                      <li><a href="\(postsPrefix)\(post.slug)/">
                        <span class="post-title">\(escapedTitle)</span>
                        <time class="post-date" datetime="\(iso)">\(human)</time>
            \(excerpt)
                      </a></li>
            """)
        }
        return items.joined(separator: "\n")
    }

    private static func postListExcerpt(_ excerpt: String?) -> String {
        guard let excerpt, !excerpt.isEmpty else { return "" }
        return """
                        <div class="post-excerpt">
        \(excerpt)              </div>
        """
    }

    static func decoratePinnedPageLinks(in html: String, tiles: [PinnedPageTile]) -> String {
        guard !html.isEmpty, !tiles.isEmpty else { return html }
        var decorated = html
        var replacedAnyLink = false
        for tile in tiles {
            let href = "pages/\(tile.slug)/"
            let escapedTitle = escapeHTML(tile.title)
            let original = #"<a href="\#(href)">\#(escapedTitle)</a>"#
            let replacementAnchor: String
            if let backgroundPath = tile.backgroundPath {
                let escapedBackground = escapeHTML(backgroundPath)
                replacementAnchor = #"<a class="pinned-page-tile has-background" href="\#(href)" style="--tile-background: url('\#(escapedBackground)')"><span class="pinned-page-title">\#(escapedTitle)</span></a>"#
            } else {
                replacementAnchor = #"<a class="pinned-page-tile" href="\#(href)"><span class="pinned-page-title">\#(escapedTitle)</span></a>"#
            }
            let paragraphListItem = "<li><p>\(original)</p>\n</li>"
            let plainListItem = "<li>\(original)</li>"
            let replacementListItem = "<li>\(replacementAnchor)</li>"
            if decorated.contains(paragraphListItem) || decorated.contains(plainListItem) {
                replacedAnyLink = true
                decorated = decorated
                    .replacingOccurrences(of: paragraphListItem, with: replacementListItem)
                    .replacingOccurrences(of: plainListItem, with: replacementListItem)
            }
        }
        guard replacedAnyLink else { return decorated }
        return decorated.replacingOccurrences(
            of: "<ul>",
            with: #"<ul class="pinned-page-grid">"#
        )
    }

    private static func appendEllipsisToLastParagraph(in html: String) -> String {
        guard let closingRange = html.range(of: "</p>", options: [.backwards]) else {
            return html
        }
        let beforeClosing = html[..<closingRange.lowerBound]
        let trimmed = beforeClosing.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("…") || trimmed.hasSuffix("&hellip;") {
            return html
        }
        return beforeClosing + " …" + html[closingRange.lowerBound...]
    }

    /// Render the tag index that appears at the bottom of the home page —
    /// every distinct tag across the visible post set as a chip-style link to
    /// its tag page. Returns an empty string when no posts carry any tags so
    /// the home page degrades cleanly on a blog that hasn't tagged anything.
    ///
    /// Tag URLs use the same slugification rule as the tag-page output
    /// (`PostIndexBuilder.deriveSlug`), so links match the artifacts that
    /// SiteBuilder writes.
    static func tagIndexNav(posts: [Post], tagsPrefix: String) -> String {
        var seen: Set<String> = []
        var tags: [String] = []
        for post in posts {
            for tag in post.tags where !seen.contains(tag) {
                seen.insert(tag)
                tags.append(tag)
            }
        }
        guard !tags.isEmpty else { return "" }
        tags.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        var rows: [String] = []
        rows.reserveCapacity(tags.count)
        for tag in tags {
            let slug = PostIndexBuilder.deriveSlug(from: tag)
            guard !slug.isEmpty else { continue }
            let escaped = escapeHTML(tag)
            rows.append("""
                      <li><a class="tag-chip" href="\(tagsPrefix)\(slug)/">#\(escaped)</a></li>
            """)
        }
        let list = rows.joined(separator: "\n")
        return """
              <nav class="tag-index" aria-label="Tags">
                <h2>Tags</h2>
                <ul>
        \(list)
                </ul>
              </nav>

        """
    }

    // MARK: - Section element helper

    /// Wrap pre-rendered HTML in a `<section>` (or named tag) with the given
    /// class, indented to slot into the page template. Returns an empty
    /// string when the content is nil so the template emits nothing in
    /// that spot.
    static func sectionElement(class className: String, html: String?, tag: String = "section") -> String {
        guard let html, !html.isEmpty else { return "" }
        // Strip a trailing newline if present so we control spacing.
        let trimmed = html.hasSuffix("\n") ? String(html.dropLast()) : html
        return """
            <\(tag) class="\(className)">
        \(trimmed)    </\(tag)>

        """
    }

    private static func siteIconLinks(relativePath: String, config: Config) -> String {
        guard config.siteImage != nil else { return "" }
        let escaped = escapeHTML(relativePath)
        return """
            <link rel="icon" href="\(escaped)">
            <link rel="apple-touch-icon" href="\(escaped)">
        """
    }

    // MARK: - Helpers

    /// Escape the five characters that have special meaning inside HTML text
    /// or attribute values. Sufficient for the small set of trusted inputs we
    /// interpolate (post titles, site title).
    private static func escapeHTML(_ string: String) -> String {
        var output = ""
        output.reserveCapacity(string.count)
        for character in string {
            switch character {
            case "&": output.append("&amp;")
            case "<": output.append("&lt;")
            case ">": output.append("&gt;")
            case "\"": output.append("&quot;")
            case "'": output.append("&#39;")
            default: output.append(character)
            }
        }
        return output
    }

    /// ISO 8601 date for the `<time datetime="…">` attribute. We use the
    /// "date" form (`YYYY-MM-DD`) rather than the full timestamp because the
    /// granularity of a blog post's date rarely warrants more, and a bare
    /// date is still valid `datetime` per the HTML spec.
    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Human-readable date for the visible body of `<time>` (e.g. `May 12, 2026`).
    private static let humanDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    /// RFC 3339 timestamp (`yyyy-MM-ddTHH:mm:ssZ`) used by the Atom feed.
    static func rfc3339String(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Resolve a relative path against `baseURL`, returning the absolute form
    /// used in feeds and metadata. Trailing slashes on the base are tolerated.
    static func absoluteURL(_ relative: String, baseURL: URL) -> String {
        let base = baseURL.absoluteString.hasSuffix("/")
            ? baseURL.absoluteString
            : baseURL.absoluteString + "/"
        return base + relative
    }

    /// XML escaping for body text and attribute values. A superset of HTML's
    /// rules; safe to use for both contexts.
    static func escapeXML(_ string: String) -> String {
        var out = ""
        out.reserveCapacity(string.count)
        for ch in string {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&apos;")
            default: out.append(ch)
            }
        }
        return out
    }
}
