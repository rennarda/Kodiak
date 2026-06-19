import Foundation
import Testing
@testable import Kodiak

@Suite("WikiLinkTarget")
struct WikiLinkTargetTests {
    private func render(_ markdown: String, context: RenderContext,
                        slugByTitle: [String: SlugTarget]) -> String {
        Renderer(slugByTitle: slugByTitle).renderBody(markdown: markdown, context: context)
    }

    @Test("post linking to a page resolves to ../../pages/<slug>/")
    func postToPage() {
        let slugs: [String: SlugTarget] = [
            "about": SlugTarget(slug: "about", kind: .page),
        ]
        let html = render("See [[About]]", context: .post, slugByTitle: slugs)
        #expect(html.contains("<a href=\"../../pages/about/\">About</a>"))
    }

    @Test("page linking to a post resolves to ../../posts/<slug>/")
    func pageToPost() {
        let slugs: [String: SlugTarget] = [
            "hello world": SlugTarget(slug: "hello-world", kind: .post),
        ]
        let html = render("See [[Hello World]]", context: .page, slugByTitle: slugs)
        #expect(html.contains("<a href=\"../../posts/hello-world/\">Hello World</a>"))
    }

    @Test("page linking to a sibling page resolves to ../<slug>/")
    func pageToPage() {
        let slugs: [String: SlugTarget] = [
            "contact": SlugTarget(slug: "contact", kind: .page),
        ]
        let html = render("See [[Contact]]", context: .page, slugByTitle: slugs)
        #expect(html.contains("<a href=\"../contact/\">Contact</a>"))
    }

    @Test("section content inherits its containing page's path context")
    func sectionInPageContext() {
        let slugs: [String: SlugTarget] = [
            "contact": SlugTarget(slug: "contact", kind: .page),
        ]
        // A footer rendered into a page surface should resolve a page link
        // as a sibling — same as the page itself would.
        let html = render(
            "Reach me via [[Contact]]",
            context: .section(in: .page),
            slugByTitle: slugs
        )
        #expect(html.contains("<a href=\"../contact/\">Contact</a>"))
    }

    @Test("two notes with the same title throw a titleCollision PostIndexError")
    func titleCollision() async throws {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let date = isoFormatter.date(from: "2026-05-12T10:00:00Z")!
        let store = FakeBearStore(notes: [
            BearNote(
                id: "a", title: "About",
                creationDate: date, modificationDate: date,
                tags: ["blog"], content: "Body."
            ),
            BearNote(
                id: "b", title: "About",
                creationDate: date, modificationDate: date,
                tags: ["blog", "blog/page"], content: "Body."
            ),
        ])
        let config = Config(
            siteTitle: "Test Site",
            sourceTag: "blog",
            draftTag: "blog/draft"
        )

        await #expect(throws: PostIndexError.self) {
            _ = try await PostIndexBuilder.build(from: store, config: config)
        }
    }
}
