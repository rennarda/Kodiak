import Foundation
import Markdown
import Testing
@testable import Kodiak

@Suite("EmptyParagraphRemover")
struct EmptyParagraphRemoverTests {
    private func render(_ source: String) -> String {
        // The full Renderer pipeline applies the preprocessor (which strips
        // the source tag) and then EmptyParagraphRemover. Driving it through
        // Renderer here is the most representative way to verify the latter.
        return Renderer(slugByTitle: [:], sourceTag: "blog").renderBody(markdown: source)
    }

    @Test("a paragraph whose only content was the source tag is removed")
    func sourceTagOnlyParagraphRemoved() {
        let html = render("Body paragraph.\n\n#blog\n")
        #expect(html.contains("<p>Body paragraph.</p>"))
        #expect(!html.contains("<p></p>"))
    }

    @Test("a paragraph containing only an image is preserved")
    func imageOnlyParagraphPreserved() {
        let html = render("![](pic.png)\n")
        #expect(html.contains("<img"))
    }

    @Test("a paragraph containing inline HTML is preserved even with no text")
    func inlineHTMLOnlyParagraphPreserved() {
        // Inline raw HTML in a paragraph context shouldn't be discarded.
        let html = render("<span class=\"x\">y</span>\n")
        #expect(html.contains("<span class=\"x\">y</span>"))
    }

    @Test("paragraphs with non-tag text survive")
    func normalParagraphsSurvive() {
        let html = render("First.\n\nSecond.\n")
        #expect(html.contains("<p>First.</p>"))
        #expect(html.contains("<p>Second.</p>"))
    }

    @Test("a paragraph that contains a non-source tag is preserved as a tag link")
    func nonSourceTagParagraphPreserved() {
        let html = render("Body.\n\n#swift\n")
        #expect(html.contains("<p>Body.</p>"))
        #expect(html.contains("class=\"tag\""))
        // The `#` lives in a tag-marker span; the name follows.
        #expect(html.contains("<span class=\"tag-marker\">#</span>swift</a>"))
    }
}
