import Foundation
import Testing
@testable import Kodiak

@Suite("ConfigSections")
struct ConfigSectionTests {
    @Test("header, pinned, and footer sections round-trip through loadFromBear")
    func parsesAllThreeSections() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-05-14T00:00:00Z")!
        let body = """
        # Configuration

        ```toml
        site_title = "Test"
        ```

        # header
        Welcome to the site.

        # pinned
        Currently reading [[The Three-Body Problem]].

        # footer
        © 2026 me.

        #blog/configuration
        """
        let note = BearNote(
            id: "cfg", title: "Blog Configuration",
            creationDate: now, modificationDate: now,
            tags: ["blog/configuration"], content: body
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)

        #expect(config.headerMarkdown == "Welcome to the site.")
        #expect(config.pinnedMarkdown == "Currently reading [[The Three-Body Problem]].")
        #expect(config.footerMarkdown == "© 2026 me.")
    }

    @Test("section headings are case-insensitive")
    func caseInsensitiveHeadings() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-05-14T00:00:00Z")!
        let body = """
        ```toml
        site_title = "Test"
        ```

        # HEADER
        Big shouty header.

        # Footer
        Title-cased footer.

        #blog/configuration
        """
        let note = BearNote(
            id: "cfg", title: "Config",
            creationDate: now, modificationDate: now,
            tags: ["blog/configuration"], content: body
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)

        #expect(config.headerMarkdown == "Big shouty header.")
        #expect(config.footerMarkdown == "Title-cased footer.")
    }

    @Test("an H1 that isn't a recognised section is ignored")
    func unrelatedH1Ignored() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-05-14T00:00:00Z")!
        let body = """
        # Configuration

        ```toml
        site_title = "Test"
        ```

        # Notes to self

        Random scratch space.

        # header
        The real header.

        #blog/configuration
        """
        let note = BearNote(
            id: "cfg", title: "Config",
            creationDate: now, modificationDate: now,
            tags: ["blog/configuration"], content: body
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)

        #expect(config.headerMarkdown == "The real header.")
        #expect(config.footerMarkdown == nil)
        #expect(config.pinnedMarkdown == nil)
    }

    @Test("absent section headings leave the fields nil")
    func absentSectionsAreNil() async throws {
        let now = ISO8601DateFormatter().date(from: "2026-05-14T00:00:00Z")!
        let body = """
        ```toml
        site_title = "Test"
        ```

        #blog/configuration
        """
        let note = BearNote(
            id: "cfg", title: "Config",
            creationDate: now, modificationDate: now,
            tags: ["blog/configuration"], content: body
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)

        #expect(config.headerMarkdown == nil)
        #expect(config.pinnedMarkdown == nil)
        #expect(config.footerMarkdown == nil)
    }

    @Test("wiki-links inside the pinned section resolve to real <a> tags on the index page")
    func pinnedSectionLinksAreClickable() async throws {
        // The user's complaint: pinned-section links became inactive.
        // Reproduce by rendering a real index page whose pinned section
        // references a real page, and assert the output contains a proper
        // <a href="…">, not the unresolved-wiki-link span.
        let now = ISO8601DateFormatter().date(from: "2026-05-14T10:00:00Z")!
        let pageNote = BearNote(
            id: "p1", title: "About",
            creationDate: now, modificationDate: now,
            tags: ["blog", "blog/page"],
            content: "About page body."
        )
        let postNote = BearNote(
            id: "po1", title: "Hello",
            creationDate: now, modificationDate: now,
            tags: ["blog"],
            content: "Hello."
        )
        let store = FakeBearStore(notes: [pageNote, postNote])
        let config = Config(
            siteTitle: "Test",
            sourceTag: "blog",
            draftTag: "blog/draft",
            pinnedMarkdown: "Welcome. Read [[About]]."
        )
        let index = try await PostIndexBuilder.build(from: store, config: config)
        let renderer = Renderer(slugByTitle: index.slugByTitle)
        let builder = SiteBuilder(config: config, renderer: renderer, store: store)
        let artifacts = try await builder.build(index: index)
        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }
        #expect(html.contains("<section class=\"site-pinned\">"),
                "site-pinned wrapper missing — got: \(html)")
        // A real link, not the unresolved-span fallback.
        #expect(html.contains("<a href=\"pages/about/\">About</a>"),
                "expected resolved wiki-link to pages/about/ in pinned content; got: \(html)")
        #expect(!html.contains("class=\"wiki-unresolved\""),
                "pinned content rendered unresolved — slug map didn't have the page; got: \(html)")
    }

    @Test("bulleted wiki-links to pages with punctuated titles resolve in pinned")
    func pinnedBulletedLinksToPagesResolve() async throws {
        // Reproduces the user's exact bug report: a pinned bulleted list of
        // wiki-links to pages with hyphenated titles renders as
        // <span class="wiki-unresolved"> instead of clickable <a> tags.
        let now = ISO8601DateFormatter().date(from: "2026-05-14T10:00:00Z")!
        let skwish = BearNote(
            id: "p1", title: "Skwish - video compression",
            creationDate: now, modificationDate: now,
            tags: ["blog", "blog/page"],
            content: "# Skwish - video compression\n\nSkwish is a tool for compressing videos."
        )
        let pdfHighlighter = BearNote(
            id: "p2", title: "PDF Highlighter",
            creationDate: now, modificationDate: now,
            tags: ["blog", "blog/page"],
            content: "# PDF Highlighter\n\nPDF Highlighter is a tool."
        )
        let post = BearNote(
            id: "po1", title: "Hello",
            creationDate: now, modificationDate: now,
            tags: ["blog"],
            content: "Hello."
        )
        let store = FakeBearStore(notes: [skwish, pdfHighlighter, post])
        let config = Config(
            siteTitle: "Test",
            sourceTag: "blog",
            draftTag: "blog/draft",
            pinnedMarkdown: """
            * [[Skwish - video compression]]
            * [[PDF Highlighter]]
            """
        )
        let index = try await PostIndexBuilder.build(from: store, config: config)
        let renderer = Renderer(slugByTitle: index.slugByTitle)
        let builder = SiteBuilder(config: config, renderer: renderer, store: store)
        let artifacts = try await builder.build(index: index)
        guard case .text(let html) = artifacts.first(where: { $0.kind == .indexHTML })?.contents else {
            Issue.record("expected indexHTML text"); return
        }
        #expect(!html.contains("class=\"wiki-unresolved\""),
                "pinned bulleted page links rendered unresolved — got: \(html)")
        #expect(html.contains("pages/skwish-video-compression/"),
                "expected resolved link to Skwish page; got: \(html)")
        #expect(html.contains("pages/pdf-highlighter/"),
                "expected resolved link to PDF Highlighter page; got: \(html)")
    }

    @Test("section parser ignores `#` lines inside fenced code blocks")
    func fencedCodeBlocksDontEatSections() async throws {
        // The TOML fenced block at the top contains comment lines that
        // start with `# …`. Those must not be parsed as section headings.
        let now = ISO8601DateFormatter().date(from: "2026-05-14T00:00:00Z")!
        let body = """
        ```toml
        # This is a TOML comment that resembles a section heading
        site_title = "Test"
        # header   <- still inside the code block
        ```

        # header
        Real header content.

        #blog/configuration
        """
        let note = BearNote(
            id: "cfg", title: "Config",
            creationDate: now, modificationDate: now,
            tags: ["blog/configuration"], content: body
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)
        #expect(config.headerMarkdown == "Real header content.")
    }
}
