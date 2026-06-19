import Foundation

/// The two-pass build product: every non-draft `Post` and `Page` ready to
/// render, drafts split out for `kodiak list`, and a case-insensitive
/// `title → SlugTarget` map used by the wiki-link resolver in the renderer.
public struct PostIndex: Equatable, Sendable {
    /// Posts that should appear on the public site. Sorted by `date`
    /// descending. If the index was built with `includeDrafts == true`, draft
    /// posts are merged in (still sorted by date descending).
    public let posts: [Post]
    /// Posts flagged as drafts (either via the `<draftTag>` Bear tag or
    /// `draft = true` in frontmatter). Sorted by `date` descending.
    public let drafts: [Post]
    /// Stand-alone pages — notes tagged `<pageTag>`. Pages do not appear in
    /// any chronological listing; they are reachable only by direct URL or
    /// wiki-link. Sorted alphabetically by title for deterministic iteration.
    public let pages: [Page]
    /// Pages flagged as drafts. Same shape as `drafts` for posts.
    public let draftPages: [Page]
    /// Lowercased title → `SlugTarget`. Covers both posts and pages so a
    /// single wiki-link lookup can resolve to either kind. The renderer reads
    /// the `kind` to build the right relative href.
    public let slugByTitle: [String: SlugTarget]

    public init(
        posts: [Post],
        drafts: [Post],
        pages: [Page] = [],
        draftPages: [Page] = [],
        slugByTitle: [String: SlugTarget]
    ) {
        self.posts = posts
        self.drafts = drafts
        self.pages = pages
        self.draftPages = draftPages
        self.slugByTitle = slugByTitle
    }
}

/// Errors raised while assembling a `PostIndex`.
public enum PostIndexError: Error, CustomStringConvertible, Equatable {
    /// Two or more distinct notes produced the same slug; the build cannot
    /// continue because either output would silently overwrite the other.
    case slugCollision(slug: String, noteIDs: [String])
    /// A note's frontmatter block was present but failed to parse. The build
    /// surfaces this rather than silently dropping the note — a malformed block
    /// is almost always an authoring mistake the user wants to see.
    case frontmatterFailed(noteID: String, underlying: String)
    /// Two or more notes (any combination of posts and pages) share the same
    /// title, so the wiki-link resolver cannot disambiguate them.
    case titleCollision(title: String, noteIDs: [String])

    public var description: String {
        switch self {
        case .slugCollision(let slug, let noteIDs):
            return "Slug collision on '\(slug)' across notes: \(noteIDs.joined(separator: ", "))"
        case .frontmatterFailed(let noteID, let underlying):
            return "Failed to parse frontmatter for note \(noteID): \(underlying)"
        case .titleCollision(let title, let noteIDs):
            return "Title collision on '\(title)' across notes: \(noteIDs.joined(separator: ", "))"
        }
    }
}

/// Builds a `PostIndex` by reading every note tagged with the configured
/// `sourceTag` and resolving frontmatter on top of Bear's metadata.
public enum PostIndexBuilder {
    /// Read all notes tagged `config.sourceTag` (and descendants), split
    /// pages out, parse optional frontmatter, derive slugs, separate
    /// drafts, and detect collisions.
    public static func build(
        from store: BearStoreProtocol,
        config: Config,
        includeDrafts: Bool = false
    ) async throws -> PostIndex {
        // Bear's search for `#blog` returns descendants too. Two of those are
        // structural and must not become posts: the configuration carrier
        // (`#blog/configuration`) and page notes (`#blog/page`). The latter
        // are routed into the `pages` collection further down.
        let allMatching = try await store.search(tag: config.sourceTag).filter {
            !$0.tags.contains(config.configTag)
        }
        let pageNotes = allMatching.filter { $0.tags.contains(config.pageTag) }
        let postNotes = allMatching.filter { !$0.tags.contains(config.pageTag) }

        // First pass: build a Post for each non-page note. Slug collision
        // detection runs afterwards so the error can list every conflicting id.
        var posts: [Post] = []
        posts.reserveCapacity(postNotes.count)
        for note in postNotes {
            posts.append(try await buildPost(from: note, config: config, store: store))
        }

        // Detect post-slug collisions.
        var postIDsBySlug: [String: [String]] = [:]
        for post in posts {
            postIDsBySlug[post.slug, default: []].append(post.id)
        }
        for (slug, ids) in postIDsBySlug where Set(ids).count > 1 {
            throw PostIndexError.slugCollision(slug: slug, noteIDs: ids.sorted())
        }

        // Pages: same per-note parsing logic, plus alphabetical sort.
        var pages: [Page] = []
        pages.reserveCapacity(pageNotes.count)
        for note in pageNotes {
            pages.append(try await buildPage(from: note, config: config, store: store))
        }
        pages.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        // Build the title → SlugTarget map across both posts and pages. The
        // map can only carry one entry per (lowercased) title; a collision
        // is fatal because wiki-links would silently pick whichever entry
        // happened to be inserted last.
        var slugByTitle: [String: SlugTarget] = [:]
        var titleOwnerIDs: [String: [String]] = [:]
        for post in posts {
            let key = post.title.lowercased()
            titleOwnerIDs[key, default: []].append(post.id)
            slugByTitle[key] = SlugTarget(slug: post.slug, kind: .post)
        }
        for page in pages {
            let key = page.title.lowercased()
            titleOwnerIDs[key, default: []].append(page.id)
            // Pages override post entries when titles collide — this is the
            // "page wins" rule from the design. The collision check below
            // still throws.
            slugByTitle[key] = SlugTarget(slug: page.slug, kind: .page)
        }
        for (title, ids) in titleOwnerIDs where Set(ids).count > 1 {
            throw PostIndexError.titleCollision(title: title, noteIDs: ids.sorted())
        }

        let drafts = posts.filter { $0.isDraft }.sorted { $0.date > $1.date }
        let nonDrafts = posts.filter { !$0.isDraft }.sorted { $0.date > $1.date }
        let visiblePosts: [Post]
        if includeDrafts {
            visiblePosts = (nonDrafts + drafts).sorted { $0.date > $1.date }
        } else {
            visiblePosts = nonDrafts
        }

        let draftPages = pages.filter { $0.isDraft }
        let visiblePages: [Page]
        if includeDrafts {
            visiblePages = pages
        } else {
            visiblePages = pages.filter { !$0.isDraft }
        }

        return PostIndex(
            posts: visiblePosts,
            drafts: drafts,
            pages: visiblePages,
            draftPages: draftPages,
            slugByTitle: slugByTitle
        )
    }

    // MARK: - Per-note assembly

    /// Build a single `Post` from a `BearNote`. Public so the incremental
    /// watch loop can reuse the same parsing/derivation logic for one note
    /// at a time without rebuilding the full index.
    public static func buildPost(
        from note: BearNote,
        config: Config,
        store: BearStoreProtocol
    ) async throws -> Post {
        let split = try parseFrontmatter(note: note)
        let frontmatter = split.frontmatter
        let title = frontmatter?.title ?? note.title
        let date = frontmatter?.date ?? note.creationDate
        let slug = frontmatter?.slug ?? deriveSlug(from: title)

        let hasDraftTag = note.tags.contains(config.draftTag)
        let isDraft = (frontmatter?.draft ?? false) || hasDraftTag

        let visibleTags: [String]
        if let explicit = frontmatter?.tags {
            visibleTags = explicit
        } else {
            visibleTags = deriveVisibleTags(
                from: note.tags,
                sourceTag: config.sourceTag,
                draftTag: config.draftTag
            )
        }

        let attachments = try await store.attachments(noteID: note.id)
        let body = stripLeadingTitleHeading(from: split.body, title: title)

        return Post(
            id: note.id,
            title: title,
            slug: slug,
            date: date,
            tags: visibleTags,
            isDraft: isDraft,
            rawMarkdown: body,
            frontmatter: frontmatter,
            attachments: attachments
        )
    }

    /// Build a single `Page` from a `BearNote` tagged with the page tag.
    /// Mirrors `buildPost` but drops the date/tags fields — pages are
    /// timeless and don't appear on tag-index pages, so neither value is
    /// useful downstream.
    public static func buildPage(
        from note: BearNote,
        config: Config,
        store: BearStoreProtocol
    ) async throws -> Page {
        let split = try parseFrontmatter(note: note)
        let frontmatter = split.frontmatter
        let title = frontmatter?.title ?? note.title
        let slug = frontmatter?.slug ?? deriveSlug(from: title)

        let hasDraftTag = note.tags.contains(config.draftTag)
        let isDraft = (frontmatter?.draft ?? false) || hasDraftTag

        let attachments = try await store.attachments(noteID: note.id)
        let body = stripLeadingTitleHeading(from: split.body, title: title)

        return Page(
            id: note.id,
            title: title,
            slug: slug,
            isDraft: isDraft,
            rawMarkdown: body,
            frontmatter: frontmatter,
            attachments: attachments
        )
    }

    private static func parseFrontmatter(note: BearNote) throws -> FrontmatterSplit {
        do {
            return try FrontmatterParser.split(note.content)
        } catch {
            throw PostIndexError.frontmatterFailed(
                noteID: note.id,
                underlying: String(describing: error)
            )
        }
    }

    /// If `body` begins with `# <title>` (case-insensitive, whitespace-tolerant),
    /// return `body` with that line and one optional blank line that follows it
    /// removed. Otherwise return `body` unchanged.
    static func stripLeadingTitleHeading(from body: String, title: String) -> String {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        guard let firstLine = lines.first else { return body }

        let trimmedFirst = firstLine.trimmingCharacters(in: .whitespaces)
        guard trimmedFirst.hasPrefix("# ") else { return body }

        let headingText = trimmedFirst.dropFirst(2).trimmingCharacters(in: .whitespaces)
        let normalizedTitle = title.trimmingCharacters(in: .whitespaces)
        guard headingText.compare(normalizedTitle, options: .caseInsensitive) == .orderedSame else {
            return body
        }

        var remaining = Array(lines.dropFirst())
        if remaining.first?.isEmpty == true {
            remaining.removeFirst()
        }
        return remaining.joined(separator: "\n")
    }

    // MARK: - Slug + tag derivation

    /// Slugify a title: lowercase, collapse any run of non-`[a-z0-9]`
    /// characters to a single `-`, then trim leading/trailing dashes.
    ///
    /// Public so the renderer can derive tag-page slugs from tag names with
    /// the same rule (a nested tag like `work/log/2026/05/06` becomes
    /// `work-log-2026-05-06`).
    public static func deriveSlug(from title: String) -> String {
        let lower = title.lowercased()
        var output = ""
        var lastWasDash = false
        for scalar in lower.unicodeScalars {
            let isAlnum = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9")
            if isAlnum {
                output.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash {
                output.append("-")
                lastWasDash = true
            }
        }
        while output.hasPrefix("-") { output.removeFirst() }
        while output.hasSuffix("-") { output.removeLast() }
        return output
    }

    /// Drop the bare source tag and the full draft tag, and strip the
    /// `<sourceTag>/` prefix from anything that remains. Anything outside the
    /// source-tag hierarchy is preserved as-is so users can apply unrelated
    /// tags to a note without having them disappear from the rendered site.
    static func deriveVisibleTags(
        from tags: [String],
        sourceTag: String,
        draftTag: String
    ) -> [String] {
        let prefix = "\(sourceTag)/"
        var result: [String] = []
        for tag in tags {
            if tag == sourceTag { continue }
            if tag == draftTag { continue }
            if tag.hasPrefix(prefix) {
                let rest = String(tag.dropFirst(prefix.count))
                if !rest.isEmpty {
                    result.append(rest)
                }
            } else {
                result.append(tag)
            }
        }
        return result
    }
}
