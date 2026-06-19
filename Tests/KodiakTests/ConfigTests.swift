import Foundation
import Testing
@testable import Kodiak

@Suite("Config")
struct ConfigTests {
    /// A scratch directory under the system temp root. Each test writes its
    /// fixture file there and cleans up on deinit.
    private final class Sandbox {
        let root: URL
        init() {
            let base = FileManager.default.temporaryDirectory
            self.root = base.appendingPathComponent("KodiakConfigTests-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        deinit {
            try? FileManager.default.removeItem(at: root)
        }
        func write(_ contents: String, named filename: String = "kodiak.toml") throws -> URL {
            let url = root.appendingPathComponent(filename)
            try contents.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        func missingURL(named filename: String = "missing.toml") -> URL {
            root.appendingPathComponent(filename)
        }
    }

    @Test("loads every field from a complete TOML document")
    func loadsCompleteFile() throws {
        let sandbox = Sandbox()
        let toml = """
        site_title = "Example Notes"
        author = "Alex Example"
        base_url = "https://notes.example.com"
        output_directory = "./site"
        source_tag = "blog"
        draft_tag = "blog/draft"
        """
        let url = try sandbox.write(toml)

        let config = try Config.load(from: url)

        #expect(config.siteTitle == "Example Notes")
        #expect(config.author == "Alex Example")
        #expect(config.baseURL == URL(string: "https://notes.example.com")!)
        #expect(config.outputDirectory == URL(fileURLWithPath: "./site"))
        #expect(config.sourceTag == "blog")
        #expect(config.draftTag == "blog/draft")
    }

    @Test("applies defaults when optional fields are omitted")
    func appliesDefaults() throws {
        let sandbox = Sandbox()
        let toml = #"site_title = "Minimal""#
        let url = try sandbox.write(toml)

        let config = try Config.load(from: url)

        #expect(config.siteTitle == "Minimal")
        #expect(config.author == Config.defaults.author)
        #expect(config.baseURL == Config.defaults.baseURL)
        #expect(config.outputDirectory == Config.defaults.outputDirectory)
        #expect(config.sourceTag == Config.defaults.sourceTag)
        #expect(config.draftTag == Config.defaults.draftTag)
    }

    @Test("throws missingRequiredField when site_title is absent")
    func missingSiteTitle() throws {
        let sandbox = Sandbox()
        let toml = #"author = "Anon""#
        let url = try sandbox.write(toml)

        #expect(throws: ConfigError.missingRequiredField("site_title")) {
            _ = try Config.load(from: url)
        }
    }

    @Test("throws fileNotFound when the path does not exist")
    func fileNotFound() throws {
        let sandbox = Sandbox()
        let url = sandbox.missingURL()

        #expect(throws: ConfigError.fileNotFound(url)) {
            _ = try Config.load(from: url)
        }
    }

    @Test("throws parseError on malformed TOML")
    func parseError() throws {
        let sandbox = Sandbox()
        // An unclosed string is a guaranteed parse failure for toml++.
        let toml = "site_title = \"unterminated"
        let url = try sandbox.write(toml)

        do {
            _ = try Config.load(from: url)
            Issue.record("Expected ConfigError.parseError to be thrown")
        } catch let error as ConfigError {
            switch error {
            case .parseError:
                break // expected
            default:
                Issue.record("Expected parseError but got \(error)")
            }
        }
    }

    // MARK: - parse(toml:)

    @Test("theme and theme_path round-trip through TOML")
    func parsesThemeKeys() throws {
        let toml = """
        site_title = "Themed"
        theme = "minimal"
        theme_path = "/tmp/custom.css"
        """
        let config = try Config.parse(toml: toml)
        #expect(config.theme == "minimal")
        #expect(config.themePath?.path == "/tmp/custom.css")
    }

    @Test("absent theme keys fall back to defaults")
    func themeDefaults() throws {
        let toml = #"site_title = "Defaulty""#
        let config = try Config.parse(toml: toml)
        #expect(config.theme == "bear")
        #expect(config.themePath == nil)
    }

    @Test("site image section picks the referenced configuration attachment")
    func siteImageSectionPicksReferencedAttachment() async throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("kodiak-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let iconURL = scratch.appendingPathComponent("avatar.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: iconURL)
        let attachment = BearAttachmentRef(
            id: "cfg:avatar.png",
            noteID: "cfg",
            filename: "avatar.png",
            fileURL: iconURL
        )
        let note = BearNote(
            id: "cfg",
            title: "Blog Configuration",
            creationDate: Date(timeIntervalSince1970: 0),
            modificationDate: Date(timeIntervalSince1970: 0),
            tags: ["blog/configuration"],
            content: """
            # Blog Configuration

            ```toml
            site_title = "With Icon"
            base_url = "https://example.com"
            ```

            # Site image
            ![](avatar.png)

            #blog/configuration
            """
        )
        let store = FakeBearStore(notes: [note], attachments: ["cfg": [attachment]])

        let config = try await Config.loadFromBear(store: store)

        #expect(config.siteImage == attachment)
    }

    @Test("parse(toml:) accepts an in-memory document")
    func parsesInMemoryString() throws {
        let toml = """
        site_title = "From Memory"
        author = "Tester"
        """
        let config = try Config.parse(toml: toml)
        #expect(config.siteTitle == "From Memory")
        #expect(config.author == "Tester")
    }

    // MARK: - TOML extraction

    @Test("extractTOML returns the body unchanged when no fenced block is present")
    func extractTOMLNoFence() {
        let body = """
        # Configuration

        site_title = "Minimal"

        #blog/configuration
        """
        #expect(Config.extractTOML(from: body) == body)
    }

    @Test("extractTOML returns the content inside a fenced code block")
    func extractTOMLWithFence() {
        let body = """
        # Configuration

        ```toml
        site_title = "Inside Fence"
        author = "Me"
        ```

        #blog/configuration
        """
        let expected = """
        site_title = "Inside Fence"
        author = "Me"
        """
        #expect(Config.extractTOML(from: body) == expected)
    }

    @Test("extractTOML handles tilde-fenced blocks")
    func extractTOMLTildeFence() {
        let body = """
        ~~~toml
        site_title = "Tilde"
        ~~~
        """
        #expect(Config.extractTOML(from: body) == #"site_title = "Tilde""#)
    }

    // MARK: - loadFromBear

    @Test("loadFromBear parses the first matching note's TOML")
    func loadFromBearHappyPath() async throws {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let now = isoFormatter.date(from: "2026-05-13T10:00:00Z")!
        let note = BearNote(
            id: "cfg",
            title: "Blog Configuration",
            creationDate: now,
            modificationDate: now,
            tags: ["blog/configuration"],
            content: """
            # Blog Configuration

            ```toml
            site_title = "Loaded From Bear"
            author = "Bear User"
            ```

            #blog/configuration
            """
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)
        #expect(config.siteTitle == "Loaded From Bear")
        #expect(config.author == "Bear User")
    }

    @Test("loadFromBear throws bearConfigNoteNotFound when no note carries the tag")
    func loadFromBearMissingNote() async throws {
        let store = FakeBearStore(notes: [])
        do {
            _ = try await Config.loadFromBear(store: store)
            Issue.record("Expected ConfigError.bearConfigNoteNotFound to be thrown")
        } catch let error as ConfigError {
            switch error {
            case .bearConfigNoteNotFound(let tag):
                #expect(tag == Config.defaults.configTag)
            default:
                Issue.record("Expected bearConfigNoteNotFound but got \(error)")
            }
        }
    }

    @Test("loadFromBear works without a fenced code block (Bear comments are TOML comments)")
    func loadFromBearRawBody() async throws {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let now = isoFormatter.date(from: "2026-05-13T10:00:00Z")!
        let note = BearNote(
            id: "cfg",
            title: "Configuration",
            creationDate: now,
            modificationDate: now,
            tags: ["blog/configuration"],
            content: """
            # Configuration

            site_title = "Raw Body"
            author = "User"

            #blog/configuration
            """
        )
        let store = FakeBearStore(notes: [note])
        let config = try await Config.loadFromBear(store: store)
        #expect(config.siteTitle == "Raw Body")
        #expect(config.author == "User")
    }
}
