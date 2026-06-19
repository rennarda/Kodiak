import Foundation
import Testing
@testable import Kodiak

@Suite("Frontmatter")
struct FrontmatterTests {
    @Test("returns no frontmatter when the source has no '+++' opener")
    func noFrontmatter() throws {
        let source = "# Just a heading\n\nSome body text.\n"
        let split = try FrontmatterParser.split(source)
        #expect(split.frontmatter == nil)
        #expect(split.body == source)
    }

    @Test("parses every supported field from a well-formed block")
    func wellFormed() throws {
        let source = """
        +++
        title = "Hello"
        slug = "hello"
        tags = ["swift", "blog"]
        draft = false
        date = 2026-05-12T10:00:00Z
        +++
        # Body

        Paragraph one.
        """

        let split = try FrontmatterParser.split(source)
        let frontmatter = try #require(split.frontmatter)

        #expect(frontmatter.title == "Hello")
        #expect(frontmatter.slug == "hello")
        #expect(frontmatter.tags == ["swift", "blog"])
        #expect(frontmatter.draft == false)
        #expect(frontmatter.date != nil)
        // The body should NOT include the closing delimiter or its trailing newline.
        #expect(split.body.hasPrefix("# Body"))
    }

    @Test("throws unterminated when the closing '+++' is missing")
    func unterminated() throws {
        let source = """
        +++
        title = "No closing"
        date = 2026-05-12T10:00:00Z

        body text but never a closing fence
        """

        #expect(throws: FrontmatterError.unterminated) {
            _ = try FrontmatterParser.split(source)
        }
    }

    @Test("throws parseError when the TOML inside the block is malformed")
    func malformed() throws {
        let source = """
        +++
        title = "unterminated string
        +++
        body
        """

        do {
            _ = try FrontmatterParser.split(source)
            Issue.record("Expected FrontmatterError.parseError")
        } catch let error as FrontmatterError {
            switch error {
            case .parseError:
                break
            default:
                Issue.record("Expected parseError but got \(error)")
            }
        }
    }

    @Test("ignores '+++' that is not on the very first line")
    func notAtStart() throws {
        let source = """

        +++
        title = "Looks like frontmatter but isn't"
        +++

        body
        """

        let split = try FrontmatterParser.split(source)
        #expect(split.frontmatter == nil)
        #expect(split.body == source)
    }

    @Test("parses ISO 8601 date strings")
    func iso8601DateString() throws {
        // Using a string literal forces the ISO 8601 string path rather than
        // TOML's native date type — both are valid frontmatter inputs.
        let source = """
        +++
        title = "Stringly typed date"
        date = "2026-05-12T10:00:00Z"
        +++
        body
        """

        let split = try FrontmatterParser.split(source)
        let frontmatter = try #require(split.frontmatter)
        let date = try #require(frontmatter.date)

        var components = DateComponents()
        components.year = 2026
        components.month = 5
        components.day = 12
        components.hour = 10
        components.minute = 0
        components.second = 0
        components.timeZone = TimeZone(secondsFromGMT: 0)
        let expected = Calendar(identifier: .gregorian).date(from: components)
        #expect(date == expected)
    }
}
