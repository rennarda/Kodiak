import Foundation
import Testing
@testable import Kodiak

@Suite("Pages")
struct PageTests {
    private static let defaultConfig = Config(
        siteTitle: "Test Site",
        author: "Tester",
        baseURL: URL(string: "http://localhost/")!,
        outputDirectory: URL(fileURLWithPath: "site"),
        sourceTag: "blog",
        draftTag: "blog/draft"
    )

    private static func iso(_ raw: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: raw)!
    }

    private static func note(
        id: String,
        title: String,
        tags: [String] = ["blog"],
        content: String = ""
    ) -> BearNote {
        let d = iso("2026-05-12T10:00:00Z")
        return BearNote(
            id: id,
            title: title,
            creationDate: d,
            modificationDate: d,
            tags: tags,
            content: content
        )
    }

    @Test("a #blog/page note is routed into the pages collection, not posts")
    func pageNoteExcludedFromPostList() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "p", title: "Real Post", tags: ["blog"]),
            Self.note(id: "a", title: "About", tags: ["blog", "blog/page"]),
        ])
        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)

        #expect(index.posts.map(\.id) == ["p"])
        #expect(index.pages.map(\.id) == ["a"])
        #expect(index.pages.first?.title == "About")
    }

    @Test("draft pages stay out of `pages` and live in `draftPages`")
    func draftPageHandling() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "p", title: "Real Post", tags: ["blog"]),
            Self.note(id: "wip", title: "About (wip)", tags: ["blog", "blog/page", "blog/draft"]),
        ])
        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)

        #expect(index.pages.isEmpty)
        #expect(index.draftPages.map(\.id) == ["wip"])
    }

    @Test("draft pages are merged into pages when includeDrafts is true")
    func includeDraftsIncludesDraftPages() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "wip", title: "About (wip)", tags: ["blog", "blog/page", "blog/draft"]),
        ])
        let index = try await PostIndexBuilder.build(
            from: store,
            config: Self.defaultConfig,
            includeDrafts: true
        )
        #expect(index.pages.map(\.id) == ["wip"])
    }

    @Test("page frontmatter overrides title and slug just like posts do")
    func pageInheritsFrontmatterOverrides() async throws {
        let body = """
        +++
        title = "Override"
        slug = "override-slug"
        +++
        Body of the page.
        """
        let store = FakeBearStore(notes: [
            Self.note(id: "a", title: "About", tags: ["blog", "blog/page"], content: body)
        ])
        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        let page = try #require(index.pages.first)
        #expect(page.title == "Override")
        #expect(page.slug == "override-slug")
    }

    @Test("page is emitted as a pageHTML artifact at pages/<slug>/index.html")
    func pageEmittedAsPageHTMLArtifact() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "a", title: "About", tags: ["blog", "blog/page"], content: "Hello.")
        ])
        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        let renderer = Renderer(slugByTitle: index.slugByTitle)
        let builder = SiteBuilder(config: Self.defaultConfig, renderer: renderer, store: store)
        let artifacts = try await builder.build(index: index)

        let page = artifacts.first { artifact in
            if case .pageHTML = artifact.kind { return true } else { return false }
        }
        let pageArtifact = try #require(page)
        #expect(pageArtifact.path == "pages/about/index.html")
        if case .text(let html) = pageArtifact.contents {
            #expect(html.contains("<h1>About</h1>"))
            #expect(html.contains("<p>Hello.</p>"))
            #expect(html.contains("<body class=\"site-page site-page--standalone\">"),
                    "expected standalone page body hooks; got: \(html)")
            #expect(html.contains("<main class=\"page-main\">"),
                    "expected standalone page main hook; got: \(html)")
            #expect(html.contains("<article class=\"page-article\">"),
                    "expected standalone page article hook; got: \(html)")
        } else {
            Issue.record("expected text contents")
        }
    }

    @Test("pages do not appear on tag-index pages")
    func pagesNotOnTagIndex() async throws {
        // A page tagged with `#blog/swift` should NOT appear on the swift
        // tag page. Pages live in their own URL space.
        let body = "Just some content"
        let store = FakeBearStore(notes: [
            Self.note(id: "post", title: "A Swift Post", tags: ["blog", "blog/swift"], content: body),
            Self.note(id: "page", title: "About Swift", tags: ["blog", "blog/page", "blog/swift"], content: body),
        ])
        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        let renderer = Renderer(slugByTitle: index.slugByTitle)
        let builder = SiteBuilder(config: Self.defaultConfig, renderer: renderer, store: store)
        let artifacts = try await builder.build(index: index)

        let swiftTag = artifacts.first { $0.kind == .tagIndexHTML(tag: "swift") }
        guard case .text(let html) = swiftTag?.contents else {
            Issue.record("expected swift tag page text")
            return
        }
        #expect(html.contains("A Swift Post"))
        #expect(!html.contains("About Swift"))
    }
}
