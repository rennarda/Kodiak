import Foundation
import Testing
@testable import Kodiak

@Suite("PostIndex")
struct PostIndexTests {
    // MARK: - Fixtures

    private static let defaultConfig = Config(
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
        creation: String = "2026-01-01T00:00:00Z",
        modification: String? = nil,
        tags: [String] = ["blog"],
        content: String = ""
    ) -> BearNote {
        BearNote(
            id: id,
            title: title,
            creationDate: iso(creation),
            modificationDate: iso(modification ?? creation),
            tags: tags,
            content: content
        )
    }

    // MARK: - Tests

    @Test("derives slug, title, date, and tags from Bear metadata when no frontmatter")
    func simpleNoFrontmatter() async throws {
        let store = FakeBearStore(notes: [
            Self.note(
                id: "1",
                title: "Hello World",
                creation: "2026-05-12T10:00:00Z",
                tags: ["blog", "blog/swift", "personal"],
                content: "# Hello World\n\nBody text."
            )
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)

        #expect(index.posts.count == 1)
        let post = try #require(index.posts.first)
        #expect(post.id == "1")
        #expect(post.title == "Hello World")
        #expect(post.slug == "hello-world")
        #expect(post.date == Self.iso("2026-05-12T10:00:00Z"))
        #expect(post.tags == ["swift", "personal"])
        #expect(post.isDraft == false)
        // Leading `# Hello World` matches the post title and is stripped to
        // avoid a duplicate H1 in the rendered page (the post template emits
        // its own `<h1>` from `post.title`).
        #expect(post.rawMarkdown == "Body text.")
        #expect(post.frontmatter == nil)
        #expect(index.drafts.isEmpty)
    }

    @Test("frontmatter overrides title, date, slug, and tags")
    func frontmatterOverrides() async throws {
        let content = """
        +++
        title = "Override Title"
        slug = "custom-slug"
        date = 2026-06-01T12:00:00Z
        tags = ["one", "two"]
        +++
        Body content.
        """

        let store = FakeBearStore(notes: [
            Self.note(
                id: "n1",
                title: "Bear Title",
                creation: "2026-01-01T00:00:00Z",
                tags: ["blog", "blog/ignored"],
                content: content
            )
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        let post = try #require(index.posts.first)

        #expect(post.title == "Override Title")
        #expect(post.slug == "custom-slug")
        #expect(post.date == Self.iso("2026-06-01T12:00:00Z"))
        // Frontmatter-supplied tags win wholesale over derived tags.
        #expect(post.tags == ["one", "two"])
        #expect(post.rawMarkdown == "Body content.")
        #expect(post.frontmatter?.title == "Override Title")
    }

    @Test("draft tag (#blog/draft) puts the post in drafts, not posts")
    func draftViaTag() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "d1", title: "Draft Post", tags: ["blog", "blog/draft"]),
            Self.note(id: "p1", title: "Real Post", tags: ["blog"]),
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)

        #expect(index.posts.count == 1)
        #expect(index.posts.first?.id == "p1")
        #expect(index.drafts.count == 1)
        #expect(index.drafts.first?.id == "d1")
        #expect(index.drafts.first?.isDraft == true)
    }

    @Test("draft = true in frontmatter routes the post into drafts")
    func draftViaFrontmatter() async throws {
        let content = """
        +++
        draft = true
        +++
        Hi.
        """
        let store = FakeBearStore(notes: [
            Self.note(id: "d2", title: "FM Draft", tags: ["blog"], content: content)
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.posts.isEmpty)
        #expect(index.drafts.count == 1)
        #expect(index.drafts.first?.isDraft == true)
    }

    @Test("includeDrafts merges drafts into the posts list, keeping date-desc order")
    func includeDraftsMerges() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "d1", title: "Old Draft", creation: "2026-01-01T00:00:00Z", tags: ["blog", "blog/draft"]),
            Self.note(id: "p1", title: "New Post", creation: "2026-03-01T00:00:00Z", tags: ["blog"]),
            Self.note(id: "d2", title: "Newer Draft", creation: "2026-04-01T00:00:00Z", tags: ["blog", "blog/draft"]),
        ])

        let index = try await PostIndexBuilder.build(
            from: store,
            config: Self.defaultConfig,
            includeDrafts: true
        )

        #expect(index.posts.map(\.id) == ["d2", "p1", "d1"])
        #expect(index.drafts.map(\.id) == ["d2", "d1"])
    }

    @Test("two notes producing the same slug throw slugCollision")
    func slugCollisionThrows() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "a", title: "Hello World", tags: ["blog"]),
            Self.note(id: "b", title: "Hello, world!", tags: ["blog"]),
        ])

        await #expect(throws: PostIndexError.self) {
            _ = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        }

        // Confirm the precise error shape.
        do {
            _ = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
            Issue.record("expected slug collision")
        } catch let PostIndexError.slugCollision(slug, ids) {
            #expect(slug == "hello-world")
            #expect(Set(ids) == ["a", "b"])
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("posts are sorted by date descending")
    func sortOrder() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "old", title: "Old", creation: "2025-01-01T00:00:00Z", tags: ["blog"]),
            Self.note(id: "mid", title: "Mid", creation: "2025-06-01T00:00:00Z", tags: ["blog"]),
            Self.note(id: "new", title: "New", creation: "2026-01-01T00:00:00Z", tags: ["blog"]),
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.posts.map(\.id) == ["new", "mid", "old"])
    }

    @Test("slugByTitle is keyed by lowercased title")
    func slugByTitleLowercased() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "1", title: "Hello World", tags: ["blog"]),
            Self.note(id: "2", title: "Other Post", tags: ["blog"]),
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.slugByTitle["hello world"] == SlugTarget(slug: "hello-world", kind: .post))
        #expect(index.slugByTitle["other post"] == SlugTarget(slug: "other-post", kind: .post))
        #expect(index.slugByTitle["Hello World"] == nil)
    }

    @Test("the configuration carrier note is excluded from the site")
    func configNoteIsExcluded() async throws {
        let store = FakeBearStore(notes: [
            Self.note(id: "post", title: "Real Post", tags: ["blog"]),
            Self.note(id: "cfg", title: "Blog Config", tags: ["blog/configuration"]),
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.posts.map(\.id) == ["post"])
        #expect(index.drafts.isEmpty)
    }

    @Test("sub-tags drop the source tag and draft tag, keeping the suffix")
    func subTagDerivation() async throws {
        let store = FakeBearStore(notes: [
            Self.note(
                id: "1",
                title: "Tagged",
                tags: ["blog", "blog/swift", "blog/draft", "unrelated"]
            )
        ])

        let index = try await PostIndexBuilder.build(
            from: store,
            config: Self.defaultConfig,
            includeDrafts: true
        )
        let post = try #require(index.posts.first)
        // "blog" dropped; "blog/draft" dropped; "blog/swift" reduced to "swift";
        // "unrelated" kept as-is.
        #expect(post.tags == ["swift", "unrelated"])
    }

    @Test("leading `# title` heading is stripped when it matches the post title")
    func leadingTitleHeadingStripped() async throws {
        // No blank line between heading and body.
        let withoutBlank = "# Hello\nThe content."
        // With a blank line between heading and body — common in Bear notes.
        let withBlank = "# Bye\n\nMore content."
        let store = FakeBearStore(notes: [
            Self.note(id: "1", title: "Hello", tags: ["blog"], content: withoutBlank),
            Self.note(id: "2", title: "Bye", tags: ["blog"], content: withBlank),
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        let byID = Dictionary(uniqueKeysWithValues: index.posts.map { ($0.id, $0) })
        #expect(byID["1"]?.rawMarkdown == "The content.")
        #expect(byID["2"]?.rawMarkdown == "More content.")
    }

    @Test("leading H1 is preserved when its text does not match the post title")
    func leadingHeadingPreservedWhenNotTitle() async throws {
        let content = "# Some other heading\n\nBody."
        let store = FakeBearStore(notes: [
            Self.note(id: "1", title: "Different Title", tags: ["blog"], content: content)
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        let post = try #require(index.posts.first)
        #expect(post.rawMarkdown == content)
    }

    @Test("title match is case-insensitive and whitespace-tolerant")
    func titleMatchCaseInsensitive() async throws {
        let content = "#   hello world  \nBody."
        let store = FakeBearStore(notes: [
            Self.note(id: "1", title: "Hello World", tags: ["blog"], content: content)
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.posts.first?.rawMarkdown == "Body.")
    }

    @Test("malformed frontmatter surfaces frontmatterFailed for the offending note")
    func frontmatterFailurePropagates() async throws {
        let content = """
        +++
        title = "broken
        +++
        body
        """
        let store = FakeBearStore(notes: [
            Self.note(id: "bad", title: "Bad", tags: ["blog"], content: content)
        ])

        do {
            _ = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
            Issue.record("expected frontmatterFailed to be thrown")
        } catch let PostIndexError.frontmatterFailed(noteID, _) {
            #expect(noteID == "bad")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("frontmatter slug overrides the derived slug")
    func frontmatterSlugOverride() async throws {
        let content = """
        +++
        slug = "totally-different"
        +++
        body
        """
        let store = FakeBearStore(notes: [
            Self.note(id: "1", title: "Hello World", tags: ["blog"], content: content)
        ])

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.posts.first?.slug == "totally-different")
    }

    @Test("attachments returned by the store are attached to the post")
    func attachmentsAttached() async throws {
        let attachment = BearAttachmentRef(
            id: "att1",
            noteID: "1",
            filename: "image.png",
            fileURL: URL(fileURLWithPath: "/tmp/image.png")
        )
        let store = FakeBearStore(
            notes: [Self.note(id: "1", title: "Hello", tags: ["blog"])],
            attachments: ["1": [attachment]]
        )

        let index = try await PostIndexBuilder.build(from: store, config: Self.defaultConfig)
        #expect(index.posts.first?.attachments == [attachment])
    }
}
