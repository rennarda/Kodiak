import Foundation
import Testing
@testable import Kodiak

@Suite struct PreprocessorTests {
    /// Title→slug map shared by every fixture-driven test.
    private static let slugByTitle: [String: SlugTarget] = [
        "hello world": SlugTarget(slug: "hello-world", kind: .post)
    ]

    /// Drives one input/expected fixture pair through the preprocessor.
    private func runFixture(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let inputURL = try fixtureURL(name: "\(name).input.md")
        let expectedURL = try fixtureURL(name: "\(name).expected.md")
        let input = try String(contentsOf: inputURL, encoding: .utf8)
        let expected = try String(contentsOf: expectedURL, encoding: .utf8)

        let preprocessor = BearMarkdownPreprocessor(slugByTitle: Self.slugByTitle)
        let actual = preprocessor.preprocess(input)
        #expect(actual == expected, "Fixture \(name) mismatch", sourceLocation: sourceLocation)
    }

    private func fixtureURL(name: String) throws -> URL {
        guard let url = Bundle.module.url(
            forResource: name,
            withExtension: nil,
            subdirectory: "Fixtures/markdown/preprocessor"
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

    @Test func resolvedWikiLink() throws { try runFixture("resolved-wiki") }
    @Test func unresolvedWikiLink() throws { try runFixture("unresolved-wiki") }
    @Test func highlightAndUnderline() throws { try runFixture("highlight-underline") }
    @Test func fencedCodeBlockIsUntouched() throws { try runFixture("fenced-code") }
    @Test func tildeFencedCodeBlockIsUntouched() throws { try runFixture("tilde-fenced-code") }
    @Test func indentedCodeBlockIsUntouched() throws { try runFixture("indented-code") }
    @Test func inlineCodeSpanIsUntouched() throws { try runFixture("inline-code") }
    @Test func tildeInsideWordIsLeftAlone() throws { try runFixture("tilde-in-word") }

    // MARK: - Tag handling

    /// Helper for inline tag tests. Mirrors the production default
    /// `sourceTag: "blog"` so test inputs read naturally.
    private func run(_ input: String, sourceTag: String = "blog") -> String {
        BearMarkdownPreprocessor(slugByTitle: [:], sourceTag: sourceTag)
            .preprocess(input)
    }

    @Test("source tag is removed and one adjacent space is consumed")
    func sourceTagStripped() {
        #expect(run("hello #blog world") == "hello world")
    }

    @Test("source tag at end of text, before punctuation, consumes the leading space")
    func sourceTagBeforePunctuation() {
        #expect(run("done #blog.") == "done.")
    }

    @Test("non-source tag is wrapped in a clickable link to its tag page")
    func nonSourceTagWrapped() {
        // The `#` lives in a separate `<span class="tag-marker">` so themes
        // can style the marker independently of the tag name.
        #expect(run("about #swift today")
            == "about <a class=\"tag\" href=\"../tags/swift/\"><span class=\"tag-marker\">#</span>swift</a> today")
    }

    @Test("multi-segment numeric tag is wrapped as one tag, not split mid-way")
    func numericSegmentsAccepted() {
        // The author's daily-log convention: `#work/log/YYYY/MM/DD`.
        // Tag slugification flattens the slashes (`/` is not slug-safe).
        #expect(run("notes #work/log/2026/05/06 end")
            == "notes <a class=\"tag\" href=\"../tags/work-log-2026-05-06/\"><span class=\"tag-marker\">#</span>work/log/2026/05/06</a> end")
    }

    @Test("a bare `#1234` is not a tag (first segment must start with a letter)")
    func pureDigitsAreNotATag() {
        #expect(run("issue #1234 reported") == "issue #1234 reported")
    }

    @Test("`foo#bar` has no left boundary and is left alone")
    func hashInsideWordPreserved() {
        #expect(run("foo#bar baz") == "foo#bar baz")
    }

    @Test("tags inside an inline code span are not rewritten")
    func tagsInsideInlineCodePreserved() {
        #expect(run("see `#blog` and `#swift`") == "see `#blog` and `#swift`")
    }

    @Test("a custom sourceTag strips that tag instead of the default")
    func customSourceTag() {
        #expect(run("#essays welcome", sourceTag: "essays") == "welcome")
        // The previous default tag is now treated as a wrappable non-source.
        #expect(run("#blog welcome", sourceTag: "essays")
            == "<a class=\"tag\" href=\"../tags/blog/\"><span class=\"tag-marker\">#</span>blog</a> welcome")
    }

    // MARK: - Coloured highlights

    @Test("a leading coloured circle picks the highlight colour and is stripped")
    func colouredHighlightStripsEmoji() {
        #expect(run("==🟢green==") == "<mark class=\"hl-green\">green</mark>")
        #expect(run("==🔴red==")   == "<mark class=\"hl-red\">red</mark>")
        #expect(run("==🔵blue==")  == "<mark class=\"hl-blue\">blue</mark>")
        #expect(run("==🟡yellow==") == "<mark class=\"hl-yellow\">yellow</mark>")
        #expect(run("==🟣purple==") == "<mark class=\"hl-purple\">purple</mark>")
    }

    @Test("whitespace between the colour emoji and the content is consumed")
    func colouredHighlightConsumesPadding() {
        #expect(run("==🟢 green==") == "<mark class=\"hl-green\">green</mark>")
        #expect(run("==🔴\tred==")  == "<mark class=\"hl-red\">red</mark>")
    }

    @Test("a highlight with no colour emoji renders an uncoloured <mark>")
    func uncolouredHighlightUnchanged() {
        #expect(run("==plain==") == "<mark>plain</mark>")
    }

    @Test("a highlight that is only an emoji is left uncoloured")
    func emojiOnlyHighlightFallsBack() {
        // Stripping would leave an empty <mark>; preserve as-is instead.
        #expect(run("==🟢==") == "<mark>🟢</mark>")
    }

    // MARK: - Strikethrough

    @Test("~~text~~ becomes <del>text</del>")
    func strikethroughBecomesDel() {
        #expect(run("This is ~~gone~~ now.") == "This is <del>gone</del> now.")
    }

    @Test("~text~ and ~~text~~ coexist in the same line")
    func underlineAndStrikethroughCoexist() {
        #expect(run("a ~under~ b ~~strike~~ c")
            == "a <u>under</u> b <del>strike</del> c")
    }

    @Test("residual `~` runs are not mis-claimed as underline")
    func residualTildesLeftAlone() {
        // The strikethrough scanner can't pair `~~` with `~` so the run
        // survives. The underline scanner must not turn it into <u>~text</u>.
        let result = run("orphan ~~text~ tail")
        #expect(!result.contains("<u>"))
        #expect(!result.contains("<del>"))
    }

    // MARK: - Bear metadata HTML comments

    @Test("link preview metadata comment is stripped")
    func bearLinkMetadataCommentRemoved() {
        let input = "see [link](https://example.com)<!-- {\"preview\":\"true\"} --> and more"
        #expect(run(input) == "see [link](https://example.com) and more")
    }

    @Test("ordinary HTML comments are left alone")
    func ordinaryCommentsPreserved() {
        let input = "before <!-- not metadata --> after"
        #expect(run(input) == input)
    }

    // MARK: - Inline math

    @Test("$expr$ becomes a math span")
    func inlineMathSpan() {
        #expect(run("Pythagoras: $a^2 + b^2 = c^2$ done.")
            == "Pythagoras: <span class=\"math\">a^2 + b^2 = c^2</span> done.")
    }

    @Test("$ inside prose like prices is not treated as math")
    func dollarsLeftAlone() {
        #expect(run("It cost $5 then $10 at most.")
            == "It cost $5 then $10 at most.")
    }

    @Test("math content with HTML-special chars is escaped")
    func mathEscapesHTML() {
        #expect(run("$x<y & y>z$")
            == "<span class=\"math\">x&lt;y &amp; y&gt;z</span>")
    }

    // MARK: - Footnotes

    @Test("footnote references are rewritten and a section is appended")
    func footnotesProduceSection() {
        let input = """
        Body text with one[^1] reference.

        [^1]: The definition.
        """
        let output = run(input)
        #expect(output.contains("<sup class=\"footnote-ref\" id=\"fnref-1\"><a href=\"#fn-1\">1</a></sup>"))
        #expect(output.contains("<section class=\"footnotes\">"))
        #expect(output.contains("<li id=\"fn-1\">The definition. <a href=\"#fnref-1\" class=\"footnote-backref\">↩</a></li>"))
        // Definition line should not survive as raw markdown.
        #expect(!output.contains("[^1]: The definition."))
    }

    @Test("a [^id] reference with no matching definition is still rewritten")
    func unmatchedFootnoteReferenceStillLinked() {
        // The site would have a dangling link, but stripping it would be
        // worse — the author can fix the definition.
        let output = run("Body[^missing] text")
        #expect(output.contains("href=\"#fn-missing\""))
        #expect(!output.contains("<section class=\"footnotes\">"))
    }
}
