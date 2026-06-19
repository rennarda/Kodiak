import Foundation
import Testing
@testable import Kodiak

@Suite("WatchSession")
struct WatchSessionTests {
    // MARK: - Fixtures

    private static let config = Config(
        siteTitle: "Test Site",
        author: "Tester",
        baseURL: URL(string: "http://localhost/")!,
        outputDirectory: URL(fileURLWithPath: "site"),
        sourceTag: "blog",
        draftTag: "blog/draft"
    )

    private static func iso(_ raw: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)!
    }

    private static func note(
        id: String,
        title: String,
        modified: String,
        tags: [String] = ["blog"],
        content: String? = nil
    ) -> BearNote {
        let date = iso(modified)
        return BearNote(
            id: id,
            title: title,
            creationDate: date,
            modificationDate: date,
            tags: tags,
            content: content ?? "Body of \(title)."
        )
    }

    /// Run a seed → tick pair against a fake store. Returns the tick result
    /// and the publisher's captured artifacts (already deduplicated to the
    /// most recent publish call).
    private static func seedAndTick(
        initialNotes: [BearNote],
        thenMutate: (FakeBearStore) -> Void
    ) async throws -> (tick: WatchTick, publisher: RecordingPublisher) {
        let store = FakeBearStore(notes: initialNotes)

        // Initial full build — required so the session can seed.
        let index = try await PostIndexBuilder.build(from: store, config: config)
        let publisher = RecordingPublisher()

        let session = WatchSession(
            config: config,
            store: store,
            publisher: publisher
        )
        let initialSummaries = try await store.listSummaries(tag: config.sourceTag)
        await session.seed(with: index, summaries: initialSummaries)

        // Apply the test's mutation to the underlying store and run one
        // tick.
        thenMutate(store)
        let tick = try await session.tick()
        return (tick, publisher)
    }

    // MARK: - Tests

    @Test("no changes since the seed produces an empty tick")
    func emptyTickWhenNoChanges() async throws {
        let (tick, publisher) = try await Self.seedAndTick(
            initialNotes: [Self.note(id: "1", title: "First", modified: "2026-05-12T10:00:00Z")],
            thenMutate: { _ in }
        )
        #expect(tick.updatedPosts.isEmpty)
        #expect(tick.artifacts.isEmpty)
        #expect(publisher.artifacts.isEmpty)
    }

    @Test("a newly-modified note is re-rendered and the index regenerated")
    func modifiedNoteIsRePublished() async throws {
        let initial = Self.note(id: "1", title: "Hello", modified: "2026-05-12T10:00:00Z")
        let (tick, publisher) = try await Self.seedAndTick(
            initialNotes: [initial],
            thenMutate: { store in
                store.notes[0] = Self.note(
                    id: "1",
                    title: "Hello",
                    modified: "2026-05-13T10:00:00Z",
                    content: "Edited body."
                )
            }
        )
        #expect(tick.updatedPosts.count == 1)
        #expect(tick.updatedPosts.first?.id == "1")
        // Artifacts: one updated post HTML + one index. (Stylesheet was
        // emitted by the initial build's full pass, so the watch session
        // does not re-emit it.)
        let kinds = publisher.artifacts.map(\.kind)
        #expect(kinds.contains(.postHTML(postID: "1")))
        #expect(kinds.contains(.indexHTML))
        #expect(!kinds.contains(.stylesheet))
        // The new post HTML must contain the edited body.
        let postArtifact = publisher.artifacts.first { $0.kind == .postHTML(postID: "1") }
        if case .text(let html) = postArtifact?.contents {
            #expect(html.contains("Edited body."))
        } else {
            Issue.record("expected text contents for the post artifact")
        }
    }

    @Test("a brand-new post is added to the index")
    func newPostAppearsInIndex() async throws {
        let existing = Self.note(id: "1", title: "Existing", modified: "2026-05-12T10:00:00Z")
        let (tick, publisher) = try await Self.seedAndTick(
            initialNotes: [existing],
            thenMutate: { store in
                store.notes.append(
                    Self.note(id: "2", title: "Brand New", modified: "2026-05-13T10:00:00Z")
                )
            }
        )
        #expect(tick.updatedPosts.map(\.id) == ["2"])
        let indexArtifact = publisher.artifacts.first { $0.kind == .indexHTML }
        if case .text(let html) = indexArtifact?.contents {
            #expect(html.contains("Brand New"))
            #expect(html.contains("Existing"))
        } else {
            Issue.record("expected the index artifact to be text")
        }
    }

    @Test("a post that becomes a draft is dropped from the live index")
    func draftRemovesFromIndex() async throws {
        let post = Self.note(id: "1", title: "Going Dark", modified: "2026-05-12T10:00:00Z")
        let (tick, publisher) = try await Self.seedAndTick(
            initialNotes: [post],
            thenMutate: { store in
                store.notes[0] = Self.note(
                    id: "1",
                    title: "Going Dark",
                    modified: "2026-05-13T10:00:00Z",
                    tags: ["blog", "blog/draft"]
                )
            }
        )
        // The draft itself is "updated" in the sense of being polled, but we
        // intentionally don't render it. Verify by inspecting the index.
        #expect(tick.updatedPosts.isEmpty)
        let indexArtifact = publisher.artifacts.first { $0.kind == .indexHTML }
        if case .text(let html) = indexArtifact?.contents {
            #expect(!html.contains("Going Dark"))
        } else {
            Issue.record("expected the index artifact to be text")
        }
    }

    @Test("a note that loses the source tag triggers a removal artifact")
    func tagRemovalEmitsDeletion() async throws {
        let post = Self.note(id: "1", title: "Hello", modified: "2026-05-12T10:00:00Z")
        let (tick, publisher) = try await Self.seedAndTick(
            initialNotes: [post],
            thenMutate: { store in
                // Note still exists but no longer has #blog.
                store.notes[0] = BearNote(
                    id: "1",
                    title: "Hello",
                    creationDate: store.notes[0].creationDate,
                    modificationDate: Self.iso("2026-05-13T10:00:00Z"),
                    tags: ["other"],
                    content: store.notes[0].content
                )
            }
        )
        #expect(tick.updatedPosts.isEmpty)
        let deletions = publisher.artifacts.filter { $0.kind == .deletion }
        #expect(deletions.count == 1)
        #expect(deletions.first?.path == "posts/hello/")
        if case .removal = deletions.first?.contents {
            // ok
        } else {
            Issue.record("expected .removal contents on the deletion artifact")
        }
    }

    @Test("a slug change deletes the old post directory")
    func slugChangeDeletesOldDirectory() async throws {
        let post = Self.note(id: "1", title: "Original", modified: "2026-05-12T10:00:00Z")
        let (tick, publisher) = try await Self.seedAndTick(
            initialNotes: [post],
            thenMutate: { store in
                // Same ID, new title → different slug.
                store.notes[0] = Self.note(
                    id: "1",
                    title: "Renamed",
                    modified: "2026-05-13T10:00:00Z"
                )
            }
        )
        #expect(tick.updatedPosts.count == 1)
        #expect(tick.updatedPosts.first?.slug == "renamed")

        let deletions = publisher.artifacts.filter { $0.kind == .deletion }
        #expect(deletions.map(\.path) == ["posts/original/"])

        let newPost = publisher.artifacts.first { $0.kind == .postHTML(postID: "1") }
        #expect(newPost?.path == "posts/renamed/index.html")
    }

    @Test("a tick re-renders the index without dropping page wiki-links")
    func tickPreservesPageLinksInIndex() async throws {
        // Reproduces a real-world regression: pages tagged `#blog/page` were
        // resolved on the initial build (so the seeded index had real
        // <a href="pages/…/"> tags), but the first watch tick rebuilt the
        // slug map from posts only — clobbering the index with
        // <span class="wiki-unresolved">. The fix carries pages through.
        let post = Self.note(
            id: "po1", title: "Hello",
            modified: "2026-05-12T10:00:00Z"
        )
        let page = Self.note(
            id: "p1", title: "About",
            modified: "2026-05-12T10:00:00Z",
            tags: ["blog", "blog/page"],
            content: "# About\n\nAbout body."
        )
        let store = FakeBearStore(notes: [post, page])
        let pinnedConfig = Config(
            siteTitle: "Test Site",
            author: "Tester",
            baseURL: URL(string: "http://localhost/")!,
            outputDirectory: URL(fileURLWithPath: "site"),
            sourceTag: "blog",
            draftTag: "blog/draft",
            pinnedMarkdown: "Welcome. See [[About]]."
        )
        let index = try await PostIndexBuilder.build(from: store, config: pinnedConfig)
        let publisher = RecordingPublisher()
        let session = WatchSession(config: pinnedConfig, store: store, publisher: publisher)
        let summaries = try await store.listSummaries(tag: pinnedConfig.sourceTag)
        await session.seed(with: index, summaries: summaries)

        // Force the tick to do work by bumping the post's modification date.
        // Otherwise the empty-change short-circuit would skip re-rendering
        // and we'd never exercise the bug path.
        if let idx = store.notes.firstIndex(where: { $0.id == "po1" }) {
            store.notes[idx] = Self.note(
                id: "po1", title: "Hello",
                modified: "2026-05-12T11:00:00Z"
            )
        }

        let tick = try await session.tick()
        let publishedIndex = tick.artifacts.first { $0.kind == .indexHTML }
        guard case .text(let html) = publishedIndex?.contents else {
            Issue.record("expected indexHTML in tick artifacts"); return
        }
        #expect(!html.contains("class=\"wiki-unresolved\""),
                "tick re-rendered the index with the page wiki-link unresolved — got: \(html)")
        #expect(html.contains("<a href=\"pages/about/\">About</a>"),
                "tick re-rendered the index without the resolved page link — got: \(html)")
    }

    @Test("the watermark advances even on a no-change tick")
    func watermarkStable() async throws {
        let n = Self.note(id: "1", title: "Stable", modified: "2026-05-12T10:00:00Z")
        let store = FakeBearStore(notes: [n])
        let index = try await PostIndexBuilder.build(from: store, config: Self.config)
        let publisher = RecordingPublisher()
        let session = WatchSession(config: Self.config, store: store, publisher: publisher)
        let summaries = try await store.listSummaries(tag: Self.config.sourceTag)
        await session.seed(with: index, summaries: summaries)

        let tick1 = try await session.tick()
        let tick2 = try await session.tick()
        #expect(tick1.watermark == tick2.watermark)
        #expect(tick1.updatedPosts.isEmpty)
        #expect(tick2.updatedPosts.isEmpty)
    }
}
