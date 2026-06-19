import Foundation
import Testing
@testable import Kodiak

/// End-to-end smoke test for the build pipeline.
///
/// Wires up the real `PostIndexBuilder`, `Renderer`, `SiteBuilder`, and
/// `RecordingPublisher` against a `FakeBearStore` containing three notes: two
/// publishable posts and one draft tagged via `blog/draft`. We then assert
/// that the resulting artifact set matches the spec:
///
/// - Exactly two `.postHTML` artifacts (the draft is excluded).
/// - Exactly one `.indexHTML` artifact whose body contains both post titles.
/// - Exactly one `.stylesheet` artifact.
/// - A `[[Other Post]]` wiki link in post A resolves to the rendered slug
///   for that post, using a `../<slug>/` path relative to the source post.
/// - The inline `#blog` tag is stripped from rendered post HTML.
@Suite("EndToEnd")
struct EndToEndTests {

    /// Construct a deterministic date in UTC so the date-desc sort produces
    /// a stable order across test machines.
    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    @Test("Full pipeline produces expected artifacts")
    func fullPipeline() async throws {
        // Two regular posts plus one draft. Post A links to "Other Post" via
        // a wiki link and contains an inline `#blog` tag; both behaviours
        // must be observable in the rendered HTML.
        let notes = [
            BearNote(
                id: "note-a",
                title: "First Post",
                creationDate: Self.date(2026, 5, 10),
                modificationDate: Self.date(2026, 5, 10),
                tags: ["blog"],
                content: """
                See [[Other Post]] for more. #blog

                Hello, world.
                """
            ),
            BearNote(
                id: "note-b",
                title: "Other Post",
                creationDate: Self.date(2026, 5, 8),
                modificationDate: Self.date(2026, 5, 8),
                tags: ["blog"],
                content: """
                A second post.
                """
            ),
            BearNote(
                id: "note-c",
                title: "Hidden Draft",
                creationDate: Self.date(2026, 5, 9),
                modificationDate: Self.date(2026, 5, 9),
                // Tagged with the draft tag so the index excludes it from
                // the public `posts` list.
                tags: ["blog", "blog/draft"],
                content: """
                Not ready yet.
                """
            ),
        ]
        let store = FakeBearStore(notes: notes)
        let config = Config(siteTitle: "End to End")

        // Real builder, real renderer, real SiteBuilder — only the store and
        // publisher are test doubles.
        let index = try await PostIndexBuilder.build(from: store, config: config)
        #expect(index.posts.count == 2)
        #expect(index.drafts.count == 1)

        let renderer = Renderer(slugByTitle: index.slugByTitle)
        let builder = SiteBuilder(config: config, renderer: renderer, store: store)
        let artifacts = try await builder.build(index: index)

        let publisher = RecordingPublisher()
        try await publisher.publish(artifacts)
        let recorded = publisher.artifacts

        // Two post pages, drafts excluded.
        let postArtifacts = recorded.filter { artifact in
            if case .postHTML = artifact.kind { return true }
            return false
        }
        #expect(postArtifacts.count == 2)
        // The draft must not have produced a post artifact.
        let draftWasRendered = postArtifacts.contains { artifact in
            if case .postHTML(let postID) = artifact.kind {
                return postID == "note-c"
            }
            return false
        }
        #expect(draftWasRendered == false)

        // One index artifact, listing both publishable titles.
        let indexArtifacts = recorded.filter { artifact in
            if case .indexHTML = artifact.kind { return true }
            return false
        }
        #expect(indexArtifacts.count == 1)
        let indexHTML = try #require(indexArtifacts.first.flatMap { artifact -> String? in
            if case .text(let body) = artifact.contents { return body }
            return nil
        })
        #expect(indexHTML.contains("First Post"))
        #expect(indexHTML.contains("Other Post"))
        // The draft title must not leak into the index.
        #expect(indexHTML.contains("Hidden Draft") == false)

        // Exactly one stylesheet artifact.
        let stylesheetArtifacts = recorded.filter { $0.kind == .stylesheet }
        #expect(stylesheetArtifacts.count == 1)

        // Resolve post A's rendered body and assert the wiki link resolved
        // and the `#blog` tag was stripped.
        let postA = try #require(postArtifacts.first { artifact in
            if case .postHTML(let postID) = artifact.kind {
                return postID == "note-a"
            }
            return false
        })
        let postAHTML = try #require({ () -> String? in
            if case .text(let body) = postA.contents { return body }
            return nil
        }())

        // The wiki link should have been rewritten to a Markdown link to the
        // other post's slug directory. From inside posts/<source-slug>/index.html
        // the sibling post lives at ../<other-slug>/.
        let otherSlug = try #require(index.posts.first { $0.id == "note-b" }?.slug)
        #expect(
            postAHTML.contains("../\(otherSlug)/"),
            "expected post A HTML to contain a link to ../\(otherSlug)/; got: \(postAHTML)"
        )

        // The inline `#blog` token must be absent from every post artifact.
        for artifact in postArtifacts {
            guard case .text(let body) = artifact.contents else { continue }
            #expect(
                body.contains("#blog") == false,
                "expected no `#blog` tag in post HTML; got: \(body)"
            )
        }
    }
}
