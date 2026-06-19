import Foundation
import Testing
@testable import Kodiak

@Suite struct RendererTests {
    /// Title→slug map used by the resolved-wiki and mixed fixtures.
    private static let slugByTitle: [String: SlugTarget] = [
        "hello world": SlugTarget(slug: "hello-world", kind: .post)
    ]

    private func runFixture(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let mdURL = try fixtureURL(
            name: "\(name).md",
            subdirectory: "Fixtures/markdown/renderer"
        )
        let htmlURL = try fixtureURL(
            name: "\(name).html",
            subdirectory: "Fixtures/expected-html/renderer"
        )
        let markdown = try String(contentsOf: mdURL, encoding: .utf8)
        let expected = try String(contentsOf: htmlURL, encoding: .utf8)

        let renderer = Renderer(slugByTitle: Self.slugByTitle)
        let actual = renderer.renderBody(markdown: markdown)

        // Strip a single trailing newline that text editors add to fixture
        // files but `HTMLFormatter.format` does not emit.
        let normalisedExpected = expected.hasSuffix("\n")
            ? String(expected.dropLast())
            : expected

        #expect(actual == normalisedExpected, "Fixture \(name) mismatch", sourceLocation: sourceLocation)
    }

    private func fixtureURL(name: String, subdirectory: String) throws -> URL {
        guard let url = Bundle.module.url(
            forResource: name,
            withExtension: nil,
            subdirectory: subdirectory
        ) else {
            throw FixtureError.notFound(name)
        }
        return url
    }

    enum FixtureError: Error, CustomStringConvertible {
        case notFound(String)
        var description: String {
            switch self {
            case .notFound(let name): return "Fixture not found: \(name)"
            }
        }
    }

    @Test func plainParagraph() throws { try runFixture("plain-paragraph") }
    @Test func resolvedWikiLink() throws { try runFixture("resolved-wiki") }
    @Test func unresolvedWikiLink() throws { try runFixture("unresolved-wiki") }
    @Test func highlightAndUnderline() throws { try runFixture("highlight-underline") }
    @Test func inlineTagIsStripped() throws { try runFixture("inline-tag-stripped") }
    @Test func codeBlockContentIsPreserved() throws { try runFixture("code-block-preserved") }
    @Test func multiParagraphMixed() throws { try runFixture("multi-paragraph-mixed") }
    @Test func trailingTagParagraphRemoved() throws { try runFixture("trailing-tag-paragraph-removed") }
}
