import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Kodiak

/// Tests for `SiteBuilder.build(index:)`.
///
/// These tests run entirely against the in-memory `FakeBearStore` and the
/// `RecordingPublisher` (where applicable) — no temporary directories are
/// created except when an attachment needs real bytes on disk to exercise the
/// image-rewrite path. In that case we use the per-test scratch directory
/// `makeScratch()` and clean up at the end of the test.
@Suite("SiteBuilder")
struct SiteBuilderTests {
    // MARK: - Test setup helpers

    /// A minimal `Config` that uses all defaults except the site title. The
    /// concrete output directory does not matter for these tests — `SiteBuilder`
    /// does not write anywhere, it only builds artifacts.
    private static func makeConfig(siteTitle: String = "Test Site") -> Config {
        Config(siteTitle: siteTitle)
    }

    /// Build a single `Post` with sensible defaults so each test can focus on
    /// the field under inspection.
    private static func makePost(
        id: String,
        title: String,
        date: Date,
        slug: String? = nil,
        markdown: String = "Hello, world.",
        attachments: [BearAttachmentRef] = [],
        tags: [String] = []
    ) -> Post {
        let resolvedSlug = slug ?? PostIndexBuilder.deriveSlug(from: title)
        return Post(
            id: id,
            title: title,
            slug: resolvedSlug,
            date: date,
            tags: tags,
            isDraft: false,
            rawMarkdown: markdown,
            frontmatter: nil,
            attachments: attachments
        )
    }

    private static func makePage(
        id: String,
        title: String,
        slug: String? = nil,
        markdown: String = "Page body.",
        attachments: [BearAttachmentRef] = []
    ) -> Page {
        let resolvedSlug = slug ?? PostIndexBuilder.deriveSlug(from: title)
        return Page(
            id: id,
            title: title,
            slug: resolvedSlug,
            isDraft: false,
            rawMarkdown: markdown,
            frontmatter: nil,
            attachments: attachments
        )
    }

    /// Construct a fresh on-disk scratch directory and return a cleanup
    /// closure the test can `defer`. The directory is created so attachment
    /// fixtures can write real bytes there.
    private static func makeScratch() throws -> (URL, () -> Void) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kodiak-sitebuilder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return (url, { try? FileManager.default.removeItem(at: url) })
    }

    private static func writePNG(width: Int, height: Int, to url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("could not create bitmap context")
            return
        }
        context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else {
            Issue.record("could not create png image")
            return
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            Issue.record("could not create png destination")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            Issue.record("could not finalize png")
            return
        }
        try (data as Data).write(to: url)
    }

    /// Build a `SiteBuilder` wired to a `FakeBearStore`. Attachments are read
    /// from disk by SiteBuilder, so the FakeBearStore returning them
    /// per-noteID is only a convenience; the canonical path is via the
    /// `Post.attachments` array.
    private static func makeBuilder(
        config: Config = makeConfig(),
        slugByTitle: [String: SlugTarget] = [:]
    ) -> SiteBuilder {
        SiteBuilder(
            config: config,
            renderer: Renderer(slugByTitle: slugByTitle),
            store: FakeBearStore()
        )
    }

    /// A deterministic date helper. Components are interpreted as UTC so the
    /// tests' assertions on ISO 8601 strings are stable across timezones.
    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    // MARK: - Artifact counts and ordering

    @Test("one tagless post emits postHTML, indexHTML, feedXML, stylesheet")
    func singlePostEmitsCoreArtifacts() async throws {
        let post = Self.makePost(
            id: "n1",
            title: "Hello World",
            date: Self.date(2026, 5, 12)
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        // No tags on the post, so no tagIndexHTML artifacts.
        let kinds = artifacts.map(\.kind)
        #expect(kinds == [
            .postHTML(postID: "n1"),
            .indexHTML,
            .feedXML,
            .stylesheet,
        ])
        #expect(artifacts.first(where: { $0.kind == .postHTML(postID: "n1") })?.path
                == "posts/hello-world/index.html")
    }

    @Test("two tagless posts emit two postHTMLs plus index, feed, stylesheet")
    func twoPostsEmitCoreArtifacts() async throws {
        let newer = Self.makePost(
            id: "n1",
            title: "Newer Post",
            date: Self.date(2026, 5, 12)
        )
        let older = Self.makePost(
            id: "n2",
            title: "Older Post",
            date: Self.date(2026, 1, 1)
        )
        let index = PostIndex(posts: [newer, older], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        let kinds = artifacts.map(\.kind)
        #expect(kinds == [
            .postHTML(postID: "n1"),
            .postHTML(postID: "n2"),
            .indexHTML,
            .feedXML,
            .stylesheet,
        ])
    }

    @Test("each distinct tag across the post set gets its own tag-index page")
    func tagsProduceTagIndexPages() async throws {
        let postA = Self.makePost(
            id: "a",
            title: "Post A",
            date: Self.date(2026, 5, 12),
            tags: ["swift", "ios"]
        )
        let postB = Self.makePost(
            id: "b",
            title: "Post B",
            date: Self.date(2026, 5, 13),
            tags: ["swift"]
        )
        let index = PostIndex(posts: [postB, postA], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        // Find tag artifacts deterministically.
        let tagKinds = artifacts.compactMap { artifact -> String? in
            if case .tagIndexHTML(let tag) = artifact.kind { return tag }
            return nil
        }
        #expect(Set(tagKinds) == ["swift", "ios"])

        // Each tag page lives at posts/tags/<slug>/index.html.
        let swiftPath = artifacts.first { $0.kind == .tagIndexHTML(tag: "swift") }?.path
        #expect(swiftPath == "posts/tags/swift/index.html")

        // The swift tag page must list both posts; the ios page only post A.
        if case .text(let swiftHTML) = artifacts.first(where: { $0.kind == .tagIndexHTML(tag: "swift") })?.contents {
            #expect(swiftHTML.contains("Post A"))
            #expect(swiftHTML.contains("Post B"))
        } else {
            Issue.record("expected swift tag page to be text")
        }
        if case .text(let iosHTML) = artifacts.first(where: { $0.kind == .tagIndexHTML(tag: "ios") })?.contents {
            #expect(iosHTML.contains("Post A"))
            #expect(!iosHTML.contains("Post B"))
        } else {
            Issue.record("expected ios tag page to be text")
        }
    }

    @Test("post, index, and tag pages all emit the mobile viewport meta tag")
    func everyPageEmitsViewportMeta() async throws {
        // Without `<meta name="viewport" content="width=device-width, initial-scale=1">`,
        // mobile browsers render the page at a fictitious ~980px viewport and
        // then shrink to fit — making the text appear tiny. Every HTML page we
        // emit needs the tag.
        let viewport = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"

        let post = Self.makePost(
            id: "n1",
            title: "Hello",
            date: Self.date(2026, 5, 14),
            tags: ["swift"]
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        let artifacts = try await Self.makeBuilder().build(index: index)

        let kinds: [SiteArtifact.Kind] = [
            .postHTML(postID: "n1"),
            .indexHTML,
            .tagIndexHTML(tag: "swift"),
        ]
        for kind in kinds {
            let artifact = try #require(
                artifacts.first { $0.kind == kind },
                "no artifact found for kind \(kind)"
            )
            guard case .text(let html) = artifact.contents else {
                Issue.record("kind \(kind) had non-text contents")
                continue
            }
            #expect(html.contains(viewport), "viewport tag missing from \(kind)")
        }
    }

    @Test("index decorates pinned page links as image-backed tiles in place")
    func indexDecoratesPinnedPageLinksWithBackgroundImagesInPlace() async throws {
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }
        let imageURL = scratch.appendingPathComponent("hero.png")
        try Self.writePNG(width: 900, height: 500, to: imageURL)

        let attachment = BearAttachmentRef(
            id: "img1",
            noteID: "page1",
            filename: "hero.png",
            fileURL: imageURL
        )
        let page = Self.makePage(
            id: "page1",
            title: "About",
            markdown: """
            Intro copy.

            ![](hero.png)
            """,
            attachments: [attachment]
        )
        let post = Self.makePost(
            id: "post1",
            title: "Hello",
            date: Self.date(2026, 5, 14)
        )
        var config = Self.makeConfig()
        config.pinnedMarkdown = """
        - [[About]]
        """
        let index = PostIndex(
            posts: [post],
            drafts: [],
            pages: [page],
            slugByTitle: ["about": SlugTarget(slug: "about", kind: .page)]
        )

        let artifacts = try await Self.makeBuilder(
            config: config,
            slugByTitle: index.slugByTitle
        ).build(index: index)

        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }
        #expect(html.contains(#"<section class="site-pinned">"#))
        #expect(!html.contains(#"<nav class="pinned-page-grid" aria-label="Pinned pages">"#))
        #expect(html.contains(#"<a class="pinned-page-tile has-background" href="pages/about/" style="--tile-background: url('pages/about/assets/hero-720w.png')"#))
        #expect(html.contains(#"<span class="pinned-page-title">About</span>"#))
    }

    @Test("index renders tiles only for pages linked from pinned markdown")
    func indexRendersTilesOnlyForPinnedPages() async throws {
        let about = Self.makePage(id: "page1", title: "About")
        let contact = Self.makePage(id: "page2", title: "Contact")
        let post = Self.makePost(
            id: "post1",
            title: "Hello",
            date: Self.date(2026, 5, 14)
        )
        var config = Self.makeConfig()
        config.pinnedMarkdown = """
        - [[About]]
        """
        let index = PostIndex(
            posts: [post],
            drafts: [],
            pages: [about, contact],
            slugByTitle: [
                "about": SlugTarget(slug: "about", kind: .page),
                "contact": SlugTarget(slug: "contact", kind: .page),
            ]
        )

        let artifacts = try await Self.makeBuilder(
            config: config,
            slugByTitle: index.slugByTitle
        ).build(index: index)

        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }
        #expect(html.contains(#"href="pages/about/""#))
        #expect(html.contains(#"<a class="pinned-page-tile" href="pages/about/">"#))
        #expect(!html.contains(#"class="pinned-page-title">Contact</span>"#))
        #expect(!html.contains(#"href="pages/contact/""#))
    }

    @Test("index post list includes feed-style excerpts below titles")
    func indexPostListIncludesFeedStyleExcerpts() async throws {
        var config = Self.makeConfig()
        config.feedExcerptParagraphs = 1
        let post = Self.makePost(
            id: "post1",
            title: "Many Paragraphs",
            date: Self.date(2026, 5, 14),
            markdown: """
            First paragraph of the post.

            Second paragraph should stay off the homepage excerpt.
            """
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])

        let artifacts = try await Self.makeBuilder(config: config).build(index: index)

        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }
        #expect(html.contains(#"<div class="post-excerpt">"#))
        #expect(html.contains("<p>First paragraph of the post. …</p>"))
        #expect(!html.contains("Second paragraph should stay off the homepage excerpt."))
        #expect(!html.contains("Continue reading"))
    }

    @Test("the atom feed lists every post and is well-formed XML")
    func atomFeedContainsEveryPost() async throws {
        let newer = Self.makePost(
            id: "n1",
            title: "Newer",
            date: Self.date(2026, 5, 13)
        )
        let older = Self.makePost(
            id: "n2",
            title: "Older",
            date: Self.date(2026, 1, 1)
        )
        let index = PostIndex(posts: [newer, older], drafts: [], slugByTitle: [:])
        let artifacts = try await Self.makeBuilder().build(index: index)
        let feed = artifacts.first(where: { $0.kind == .feedXML })
        guard case .text(let xml) = feed?.contents else {
            Issue.record("expected feed.xml to be text")
            return
        }
        #expect(xml.contains("<feed xmlns=\"http://www.w3.org/2005/Atom\">"))
        #expect(xml.contains("<entry>"))
        #expect(xml.contains("<title>Newer</title>"))
        #expect(xml.contains("<title>Older</title>"))
        // The feed-level <updated> should be the most recent post's date.
        #expect(xml.contains("<updated>2026-05-13"))
    }

    @Test("the atom feed caps the number of entries at feed_max_entries")
    func atomFeedRespectsEntryLimit() async throws {
        var config = Self.makeConfig()
        config.feedMaxEntries = 3
        // Five posts; only the three most recent should appear.
        let posts: [Post] = (1...5).map { i in
            Self.makePost(
                id: "p\(i)",
                title: "Post \(i)",
                date: Self.date(2026, 1, i)  // p5 is newest
            )
        }
        let index = PostIndex(posts: posts.reversed(), drafts: [], slugByTitle: [:])
        let builder = SiteBuilder(
            config: config,
            renderer: Renderer(slugByTitle: [:]),
            store: FakeBearStore()
        )
        let artifacts = try await builder.build(index: index)
        guard case .text(let xml) = artifacts.first(where: { $0.kind == .feedXML })?.contents else {
            Issue.record("expected feed text"); return
        }
        // Newest three present; older two absent.
        #expect(xml.contains("<title>Post 5</title>"))
        #expect(xml.contains("<title>Post 4</title>"))
        #expect(xml.contains("<title>Post 3</title>"))
        #expect(!xml.contains("<title>Post 2</title>"))
        #expect(!xml.contains("<title>Post 1</title>"))
    }

    @Test("the feed truncates each entry to feed_excerpt_paragraphs paragraphs")
    func atomFeedTruncatesContent() async throws {
        var config = Self.makeConfig()
        config.feedExcerptParagraphs = 1

        let markdown = """
        First paragraph of the post.

        Second paragraph that should not appear in the feed.

        Third paragraph likewise hidden.
        """
        let post = Self.makePost(
            id: "n1",
            title: "Many Paragraphs",
            date: Self.date(2026, 5, 13),
            markdown: markdown
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        let builder = SiteBuilder(
            config: config,
            renderer: Renderer(slugByTitle: [:]),
            store: FakeBearStore()
        )
        let artifacts = try await builder.build(index: index)
        guard case .text(let xml) = artifacts.first(where: { $0.kind == .feedXML })?.contents else {
            Issue.record("expected feed text"); return
        }
        // The first paragraph is in (XML-escaped, so '<' becomes '&lt;').
        #expect(xml.contains("First paragraph of the post."))
        // The hidden paragraphs are not.
        #expect(!xml.contains("Second paragraph that should not appear in the feed."))
        #expect(!xml.contains("Third paragraph likewise hidden."))
        // The "Continue reading" link points at the post's absolute URL.
        #expect(xml.contains("Continue reading"))
    }

    @Test("feedExcerpt returns the body unchanged when there are no paragraphs")
    func feedExcerptHandlesNonParagraphContent() {
        // Bodies that consist entirely of e.g. a code block or an aside still
        // need to round-trip — we don't want empty feed entries for those.
        let body = "<pre><code>no paragraphs here</code></pre>"
        let excerpt = Templates.feedExcerpt(body: body, paragraphCount: 1, postURL: "https://x/y")
        #expect(excerpt == body)
    }

    @Test("feedExcerpt skips the Continue reading link when the post fits inside the limit")
    func feedExcerptOmitsContinueReadingWhenWholePostFits() {
        let body = "<p>Only paragraph.</p>"
        let excerpt = Templates.feedExcerpt(body: body, paragraphCount: 3, postURL: "https://x/y")
        #expect(excerpt == body)
        #expect(!excerpt.contains("Continue reading"))
    }

    @Test("site image attachment is emitted as icon and referenced from pages and feed")
    func siteImageAttachmentEmitsIconMetadata() async throws {
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        let payload = Data([0x89, 0x50, 0x4E, 0x47])
        let iconURL = scratch.appendingPathComponent("avatar.png")
        try payload.write(to: iconURL)
        let siteImage = BearAttachmentRef(
            id: "cfg:avatar.png",
            noteID: "cfg",
            filename: "avatar.png",
            fileURL: iconURL
        )
        var config = Self.makeConfig(siteTitle: "Icon Site")
        config.baseURL = URL(string: "https://example.com/blog/")!
        config.siteImage = siteImage

        let post = Self.makePost(
            id: "n1",
            title: "Hello",
            date: Self.date(2026, 5, 12)
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        let artifacts = try await Self.makeBuilder(config: config).build(index: index)

        let icon = try #require(artifacts.first { $0.path == "icon.png" })
        #expect(icon.kind == .siteImage)
        #expect(icon.contents == .data(payload))

        guard case .text(let postHTML) = artifacts.first(where: { $0.kind == .postHTML(postID: "n1") })?.contents,
              case .text(let indexHTML) = artifacts.first(where: { $0.kind == .indexHTML })?.contents,
              case .text(let feedXML) = artifacts.first(where: { $0.kind == .feedXML })?.contents else {
            Issue.record("expected text artifacts for post, index, and feed")
            return
        }

        #expect(indexHTML.contains(#"<link rel="icon" href="icon.png">"#))
        #expect(indexHTML.contains(#"<link rel="apple-touch-icon" href="icon.png">"#))
        #expect(postHTML.contains(#"<link rel="icon" href="../../icon.png">"#))
        #expect(postHTML.contains(#"<link rel="apple-touch-icon" href="../../icon.png">"#))
        #expect(feedXML.contains("<icon>https://example.com/blog/icon.png</icon>"))
        #expect(feedXML.contains("<logo>https://example.com/blog/icon.png</logo>"))
    }

    // MARK: - Attachments

    @Test("a post with two attachments emits both as data artifacts and rewrites image refs")
    func attachmentsAreEmittedAndReferencesRewritten() async throws {
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        // Write two attachment files to disk so SiteBuilder can read them.
        // The payload is small but distinctive — we only need to verify the
        // bytes round-trip into the artifact.
        let payload1 = Data([0xDE, 0xAD, 0xBE, 0xEF])
        let payload2 = Data([0xCA, 0xFE, 0xBA, 0xBE])
        let file1 = scratch.appendingPathComponent("photo.png")
        let file2 = scratch.appendingPathComponent("diagram.png")
        try payload1.write(to: file1)
        try payload2.write(to: file2)

        let ref1 = BearAttachmentRef(
            id: "n1:photo.png",
            noteID: "n1",
            filename: "photo.png",
            fileURL: file1
        )
        let ref2 = BearAttachmentRef(
            id: "n1:diagram.png",
            noteID: "n1",
            filename: "diagram.png",
            fileURL: file2
        )

        // The markdown uses Bear's native form: `![](filename.png)`. We also
        // throw in a `./diagram.png` reference to verify both shapes rewrite.
        let markdown = """
        Top paragraph.

        ![](photo.png)

        Middle text.

        ![alt text](./diagram.png)
        """
        let post = Self.makePost(
            id: "n1",
            title: "With Attachments",
            date: Self.date(2026, 5, 12),
            markdown: markdown,
            attachments: [ref1, ref2]
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        // post HTML + 2 attachments + index + feed + stylesheet = 6
        #expect(artifacts.count == 6)

        // The first artifact is the post HTML; the next two are the
        // attachments emitted in the order they appear in `post.attachments`.
        #expect(artifacts[0].kind == .postHTML(postID: "n1"))
        #expect(artifacts[1].kind == .attachment(postID: "n1"))
        #expect(artifacts[1].path == "posts/with-attachments/assets/photo.png")
        #expect(artifacts[1].contents == .data(payload1))
        #expect(artifacts[2].kind == .attachment(postID: "n1"))
        #expect(artifacts[2].path == "posts/with-attachments/assets/diagram.png")
        #expect(artifacts[2].contents == .data(payload2))
        #expect(artifacts[3].kind == .indexHTML)
        #expect(artifacts[4].kind == .feedXML)
        #expect(artifacts[5].kind == .stylesheet)

        // The rewritten HTML must reference the assets via their new path.
        guard case .text(let html) = artifacts[0].contents else {
            Issue.record("post HTML artifact had non-text contents")
            return
        }
        #expect(html.contains("assets/photo.png"))
        #expect(html.contains("assets/diagram.png"))
        // And NOT the original bare filenames inside image src attributes.
        // (We check the rewritten form is the only `src=` for those names.)
        #expect(!html.contains("src=\"photo.png\""))
        #expect(!html.contains("src=\"./diagram.png\""))
    }

    @Test("a width comment on an attached image emits only a display-sized image")
    func resizedImageEmitsOnlyDisplaySizedImage() async throws {
        // Bear's export form: `![](file.png)<!-- {"width":347} -->` when the
        // user has dragged the resize handle in the UI. Width is in pixels.
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        let file = scratch.appendingPathComponent("iPhone.png")
        try Self.writePNG(width: 900, height: 600, to: file)
        let ref = BearAttachmentRef(
            id: "n1:iPhone.png",
            noteID: "n1",
            filename: "iPhone.png",
            fileURL: file
        )

        let markdown = "Look:\n\n![](iPhone.png)<!-- {\"width\":347} -->\n\nDone."
        let post = Self.makePost(
            id: "n1",
            title: "Resized",
            date: Self.date(2026, 5, 13),
            markdown: markdown,
            attachments: [ref]
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        let artifacts = try await Self.makeBuilder().build(index: index)

        guard case .text(let html) = artifacts.first?.contents else {
            Issue.record("expected post HTML"); return
        }
        // The img uses a resized display file at Bear's requested width, with
        // no click-through to the full-size original.
        #expect(!html.contains("<a class=\"img-link\""))
        #expect(html.contains("<img src=\"assets/iPhone-347w.png\" width=\"347\""))
        #expect(!html.contains("srcset="))
        #expect(!html.contains("assets/iPhone.png"))
        // And the metadata comment is gone.
        #expect(!html.contains("\"width\":347"))

        #expect(!artifacts.contains { artifact in
            artifact.path == "posts/resized/assets/iPhone.png"
        })
        #expect(artifacts.contains { artifact in
            artifact.path == "posts/resized/assets/iPhone-347w.png"
        })
        #expect(!artifacts.contains { artifact in
            artifact.path == "posts/resized/assets/iPhone-694w.png"
        })
    }

    @Test("non-image JSON metadata comments don't trigger resize")
    func nonWidthMetadataIgnored() async throws {
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        let file = scratch.appendingPathComponent("pic.png")
        try Data([0x01]).write(to: file)
        let ref = BearAttachmentRef(
            id: "n1:pic.png",
            noteID: "n1",
            filename: "pic.png",
            fileURL: file
        )

        // Same shape Bear uses for preview-flagged links, attached to an
        // image for argument's sake. No `width` key → we should fall back to
        // the standard markdown image emission and let the preprocessor's
        // JSON-comment stripper clean up the comment afterwards.
        let markdown = "![](pic.png)<!-- {\"foo\":\"bar\"} -->"
        let post = Self.makePost(
            id: "n1",
            title: "Plain",
            date: Self.date(2026, 5, 13),
            markdown: markdown,
            attachments: [ref]
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        let artifacts = try await Self.makeBuilder().build(index: index)

        guard case .text(let html) = artifacts.first?.contents else {
            Issue.record("expected post HTML"); return
        }
        // No `<a class="img-link">` wrapper and no `width="…"` attribute.
        #expect(!html.contains("img-link"))
        #expect(!html.contains("width=\""))
        // Standard `<img>` from swift-markdown is still emitted.
        #expect(html.contains("<img"))
    }

    @Test("unresized large attached image is downscaled to the default display width")
    func unresizedLargeAttachedImageIsDownscaled() async throws {
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        let file = scratch.appendingPathComponent("hero.png")
        try Self.writePNG(width: 1800, height: 1200, to: file)
        let ref = BearAttachmentRef(
            id: "n1:hero.png",
            noteID: "n1",
            filename: "hero.png",
            fileURL: file
        )

        let markdown = "Look:\n\n![Hero](hero.png)\n\nDone."
        let post = Self.makePost(
            id: "n1",
            title: "Unresized Large Image",
            date: Self.date(2026, 5, 13),
            markdown: markdown,
            attachments: [ref]
        )
        let artifacts = try await Self.makeBuilder().build(
            index: PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        )

        guard case .text(let html) = artifacts.first?.contents else {
            Issue.record("expected post HTML"); return
        }
        #expect(html.contains("<img src=\"assets/hero-720w.png\" width=\"720\" alt=\"Hero\">"))
        #expect(!html.contains("assets/hero.png"))
        #expect(artifacts.contains { $0.path == "posts/unresized-large-image/assets/hero-720w.png" })
        #expect(!artifacts.contains { $0.path == "posts/unresized-large-image/assets/hero.png" })
    }

    @Test("resized image omits retina variant when source is too small")
    func resizedImageOmitsRetinaVariantWhenSourceIsTooSmall() async throws {
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        let file = scratch.appendingPathComponent("photo.png")
        try Self.writePNG(width: 500, height: 300, to: file)
        let ref = BearAttachmentRef(
            id: "n1:photo.png",
            noteID: "n1",
            filename: "photo.png",
            fileURL: file
        )

        let markdown = "Look:\n\n![](photo.png)<!-- {\"width\":300} -->"
        let post = Self.makePost(
            id: "n1",
            title: "Small Source",
            date: Self.date(2026, 5, 13),
            markdown: markdown,
            attachments: [ref]
        )
        let artifacts = try await Self.makeBuilder().build(
            index: PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        )

        guard case .text(let html) = artifacts.first?.contents else {
            Issue.record("expected post HTML"); return
        }
        #expect(html.contains("<img src=\"assets/photo-300w.png\" width=\"300\""))
        #expect(!html.contains("srcset="))
        #expect(artifacts.contains { $0.path == "posts/small-source/assets/photo-300w.png" })
        #expect(!artifacts.contains { $0.path == "posts/small-source/assets/photo.png" })
        #expect(!artifacts.contains { $0.path == "posts/small-source/assets/photo-600w.png" })
    }

    @Test("attachment filenames with spaces survive Markdown parsing as <img> tags")
    func attachmentWithSpacesProducesImgTag() async throws {
        // Bear emits `![](Screenshot%202026-05-06%20at%2012.07.52.png)` for an
        // attached image whose filename contains spaces. The rewrite must
        // produce a URL the Markdown parser still recognises as an image link
        // (i.e. percent-encoded), otherwise the renderer drops `<img>` and
        // leaves the literal `![](...)` text in a `<p>`.
        let (scratch, cleanup) = try Self.makeScratch()
        defer { cleanup() }

        let filename = "Screenshot 2026-05-06 at 12.07.52.png"
        let payload = Data([0x01, 0x02, 0x03])
        let onDisk = scratch.appendingPathComponent(filename)
        try payload.write(to: onDisk)

        let ref = BearAttachmentRef(
            id: "n1:\(filename)",
            noteID: "n1",
            filename: filename,
            fileURL: onDisk
        )
        let encoded = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        let markdown = "![](\(encoded))"

        let post = Self.makePost(
            id: "n1",
            title: "With Spaces",
            date: Self.date(2026, 5, 12),
            markdown: markdown,
            attachments: [ref]
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])
        let artifacts = try await Self.makeBuilder().build(index: index)

        guard case .text(let html) = artifacts[0].contents else {
            Issue.record("post HTML artifact had non-text contents")
            return
        }
        // The output must contain a real <img> element pointing at the
        // percent-encoded path under assets/, not the literal Markdown.
        #expect(html.contains("<img"))
        #expect(html.contains("assets/\(encoded)"))
        #expect(!html.contains("![]("))
    }

    // MARK: - Draft handling

    @Test("drafts excluded from PostIndex are not emitted as post artifacts")
    func draftsExcludedFromBuild() async throws {
        // Build a FakeBearStore with one published and one draft note, run it
        // through PostIndexBuilder with `includeDrafts: false`, and confirm
        // SiteBuilder only emits the published post.
        let published = BearNote(
            id: "n1",
            title: "Published Post",
            creationDate: Self.date(2026, 5, 12),
            modificationDate: Self.date(2026, 5, 12),
            tags: ["blog"],
            content: "Just a published post."
        )
        let draft = BearNote(
            id: "n2",
            title: "Draft Post",
            creationDate: Self.date(2026, 5, 10),
            modificationDate: Self.date(2026, 5, 10),
            tags: ["blog", "blog/draft"],
            content: "Should not appear."
        )
        let store = FakeBearStore(notes: [published, draft])
        let config = Self.makeConfig()
        let index = try await PostIndexBuilder.build(
            from: store,
            config: config,
            includeDrafts: false
        )

        #expect(index.posts.count == 1)
        #expect(index.drafts.count == 1)

        let builder = SiteBuilder(
            config: config,
            renderer: Renderer(slugByTitle: index.slugByTitle),
            store: store
        )
        let artifacts = try await builder.build(index: index)

        // Only one postHTML artifact should appear — for "n1".
        let postArtifacts = artifacts.filter {
            if case .postHTML = $0.kind { return true } else { return false }
        }
        #expect(postArtifacts.count == 1)
        #expect(postArtifacts[0].kind == .postHTML(postID: "n1"))

        // The draft must not appear in the index page either.
        guard case .text(let indexHTML) = artifacts.first(where: { $0.kind == .indexHTML })!.contents else {
            Issue.record("index artifact had non-text contents")
            return
        }
        #expect(indexHTML.contains("Published Post"))
        #expect(!indexHTML.contains("Draft Post"))
    }

    // MARK: - Index ordering

    @Test("index lists posts in date-descending order")
    func indexOrdersPostsByDateDescending() async throws {
        let post1 = Self.makePost(
            id: "n-old",
            title: "Oldest",
            date: Self.date(2024, 1, 1)
        )
        let post2 = Self.makePost(
            id: "n-mid",
            title: "Middle",
            date: Self.date(2025, 6, 15)
        )
        let post3 = Self.makePost(
            id: "n-new",
            title: "Newest",
            date: Self.date(2026, 5, 12)
        )
        // Pass them in non-sorted order to verify Templates.indexPage sorts
        // defensively. (PostIndex itself sorts, but the template guarantees
        // ordering independent of caller.)
        let index = PostIndex(
            posts: [post1, post3, post2],
            drafts: [],
            slugByTitle: [:]
        )

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })!.contents else {
            Issue.record("index artifact had non-text contents")
            return
        }

        // Locate the index positions of each title — they must appear in
        // date-descending order (Newest, Middle, Oldest).
        let newest = html.range(of: "Newest")
        let middle = html.range(of: "Middle")
        let oldest = html.range(of: "Oldest")
        #expect(newest != nil)
        #expect(middle != nil)
        #expect(oldest != nil)
        if let newest, let middle, let oldest {
            #expect(newest.lowerBound < middle.lowerBound)
            #expect(middle.lowerBound < oldest.lowerBound)
        }
    }

    // MARK: - Index layout

    @Test("index page stacks title above date and lists tags at the bottom")
    func indexLayoutAndTagIndex() async throws {
        let post1 = Self.makePost(
            id: "n1",
            title: "First Post",
            date: Self.date(2026, 5, 12),
            tags: ["swift", "tools"]
        )
        let post2 = Self.makePost(
            id: "n2",
            title: "Second Post",
            date: Self.date(2026, 5, 10),
            tags: ["swift", "design"]
        )
        let index = PostIndex(posts: [post1, post2], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }

        // No "Blog" heading above the list anymore.
        #expect(!html.contains("class=\"blog-heading\""),
                "expected the 'Blog' heading to be gone; got: \(html)")

        // Each row stacks title (primary) above date (secondary).
        #expect(html.contains("class=\"post-title\">First Post</span>"),
                "expected First Post wrapped in .post-title; got: \(html)")
        #expect(html.contains("class=\"post-date\""),
                "expected dates wrapped in .post-date; got: \(html)")

        // Tag index sits at the bottom — every distinct tag across the post
        // set, deduped, alphabetically ordered, linking to the tag page URL.
        #expect(html.contains("<nav class=\"tag-index\""),
                "expected tag-index nav; got: \(html)")
        #expect(html.contains("href=\"posts/tags/design/\""))
        #expect(html.contains("href=\"posts/tags/swift/\""))
        #expect(html.contains("href=\"posts/tags/tools/\""))
        if let design = html.range(of: "posts/tags/design/"),
           let swift = html.range(of: "posts/tags/swift/"),
           let tools = html.range(of: "posts/tags/tools/") {
            #expect(design.lowerBound < swift.lowerBound)
            #expect(swift.lowerBound < tools.lowerBound)
        }
    }

    @Test("generated pages expose surface classes for theme-specific styling")
    func generatedPagesExposeSurfaceClasses() async throws {
        let post = Self.makePost(
            id: "post",
            title: "A Post",
            date: Self.date(2026, 5, 12),
            tags: ["swift"]
        )
        let page = Page(
            id: "page",
            title: "About",
            slug: "about",
            isDraft: false,
            rawMarkdown: "About body.",
            frontmatter: nil,
            attachments: []
        )
        let index = PostIndex(
            posts: [post],
            drafts: [],
            pages: [page],
            draftPages: [],
            slugByTitle: [:]
        )

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)

        guard case .text(let postHTML) = artifacts.first(where: { $0.kind == .postHTML(postID: "post") })?.contents else {
            Issue.record("expected post HTML text")
            return
        }
        #expect(postHTML.contains("<body class=\"site-page site-page--post\">"))
        #expect(postHTML.contains("<main class=\"post-main\">"))
        #expect(postHTML.contains("<article class=\"post-article\">"))

        guard case .text(let pageHTML) = artifacts.first(where: { $0.kind == .pageHTML(pageID: "page") })?.contents else {
            Issue.record("expected page HTML text")
            return
        }
        #expect(pageHTML.contains("<body class=\"site-page site-page--standalone\">"))
        #expect(pageHTML.contains("<main class=\"page-main\">"))
        #expect(pageHTML.contains("<article class=\"page-article\">"))

        guard case .text(let indexHTML) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected index HTML text")
            return
        }
        #expect(indexHTML.contains("<body class=\"site-page site-page--index\">"))
        #expect(indexHTML.contains("<main class=\"index-main\">"))
        #expect(!indexHTML.contains("Latest notes"))
        #expect(!indexHTML.contains("post-list-heading"))
        #expect(indexHTML.contains("<ul class=\"post-list\">"))

        guard case .text(let tagHTML) = artifacts.first(where: { $0.kind == .tagIndexHTML(tag: "swift") })?.contents else {
            Issue.record("expected tag HTML text")
            return
        }
        #expect(tagHTML.contains("<body class=\"site-page site-page--tag\">"))
        #expect(tagHTML.contains("<main class=\"tag-main\">"))
    }

    @Test("index without tagged posts omits the tag index block")
    func indexWithoutTagsOmitsTagIndex() async throws {
        let post = Self.makePost(
            id: "n1",
            title: "Tagless",
            date: Self.date(2026, 5, 12)
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder()
        let artifacts = try await builder.build(index: index)
        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }
        #expect(!html.contains("class=\"tag-index\""),
                "expected no tag-index nav on a blog with no tags; got: \(html)")
    }

    // MARK: - HTML escaping

    @Test("post title with angle brackets is HTML-escaped in the page chrome")
    func postTitleIsHtmlEscaped() async throws {
        let post = Self.makePost(
            id: "n1",
            title: "<script>",
            // The slug derivation would strip the angle brackets to a single
            // dash and trim, so supply an explicit slug for stability.
            date: Self.date(2026, 5, 12),
            slug: "script-tag"
        )
        let index = PostIndex(posts: [post], drafts: [], slugByTitle: [:])

        let builder = Self.makeBuilder(config: Self.makeConfig(siteTitle: "Tom & Jerry"))
        let artifacts = try await builder.build(index: index)

        guard case .text(let postHTML) = artifacts[0].contents else {
            Issue.record("post HTML artifact had non-text contents")
            return
        }

        // The `<title>` element and the `<h1>` both carry the post title —
        // both must show the escaped form, never the raw script tag.
        #expect(postHTML.contains("&lt;script&gt;"))
        #expect(!postHTML.contains("<title><script>"))
        #expect(!postHTML.contains("<h1><script></h1>"))
        // And the site title's ampersand is escaped too.
        #expect(postHTML.contains("Tom &amp; Jerry"))

        // Same check on the index page.
        guard case .text(let indexHTML) = artifacts.first(where: { $0.kind == .indexHTML })!.contents else {
            Issue.record("index artifact had non-text contents")
            return
        }
        #expect(indexHTML.contains("&lt;script&gt;"))
        #expect(indexHTML.contains("Tom &amp; Jerry"))
        #expect(!indexHTML.contains("<span><script></span>"))
    }
}
