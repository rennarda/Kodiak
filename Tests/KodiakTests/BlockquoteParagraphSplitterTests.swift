import Foundation
import Markdown
import Testing
@testable import Kodiak

@Suite("BlockquoteParagraphSplitter")
struct BlockquoteParagraphSplitterTests {
    private func render(_ source: String) -> String {
        let document = Document(parsing: source)
            .removingEmptyParagraphs()
            .rewritingAlerts()
            .splittingBlockquoteParagraphs()
        return HTMLFormatter.format(document)
    }

    @Test("a two-line blockquote without a blank `>` separator becomes two paragraphs")
    func splitsTwoLineBlockquote() {
        let html = render("""
        > First line.
        > Second line.
        """)
        // Bear's expected shape: each `>` line becomes its own <p>.
        #expect(html.contains("<p>First line.</p>"))
        #expect(html.contains("<p>Second line.</p>"))
    }

    @Test("a single-paragraph blockquote stays as one paragraph")
    func singleLineBlockquoteUnchanged() {
        let html = render("> Just one line.")
        #expect(html.contains("<p>Just one line.</p>"))
        // No spurious empty paragraphs.
        #expect(!html.contains("<p></p>"))
    }

    @Test("a blockquote with an explicit blank `>` line keeps its existing paragraphs")
    func explicitParagraphBreakUnchanged() {
        let html = render("""
        > First.
        >
        > Second.
        """)
        #expect(html.contains("<p>First.</p>"))
        #expect(html.contains("<p>Second.</p>"))
    }

    @Test("soft breaks outside a blockquote stay as one paragraph")
    func outsideBlockquoteUnchanged() {
        // A plain paragraph with a soft line break should remain a single
        // paragraph — the splitter only fires inside blockquotes.
        let html = render("Line one.\nLine two.")
        // swift-markdown renders this as one <p> containing both lines.
        #expect(html.contains("<p>Line one."))
        #expect(html.contains("Line two.</p>"))
        // Not two paragraphs.
        #expect(!html.contains("<p>Line one.</p>"))
    }

    @Test("inline formatting survives the split")
    func formattingPreserved() {
        let html = render("""
        > **Bold** here.
        > *Italic* there.
        """)
        #expect(html.contains("<strong>Bold</strong>"))
        #expect(html.contains("<em>Italic</em>"))
        // Each formatted run is in its own <p>.
        #expect(html.contains("<p><strong>Bold</strong> here.</p>"))
        #expect(html.contains("<p><em>Italic</em> there.</p>"))
    }
}
