import Foundation
import Markdown
import Testing
@testable import Kodiak

@Suite("AlertRewriter")
struct AlertRewriterTests {
    private func render(_ source: String) -> String {
        return Renderer(slugByTitle: [:], sourceTag: "blog").renderBody(markdown: source)
    }

    @Test("a > [!NOTE] blockquote becomes an aside with alert-note class")
    func noteBecomesAside() {
        let html = render("""
        > [!NOTE]
        > Body line.
        """)
        #expect(html.contains("<aside class=\"alert alert-note\">"))
        #expect(html.contains("<p class=\"alert-title\">Note</p>"))
        #expect(html.contains("<p>Body line.</p>"))
        #expect(html.contains("</aside>"))
        // The blockquote wrapper must NOT appear in the output.
        #expect(!html.contains("<blockquote>"))
    }

    @Test("each alert type maps to its own CSS class")
    func everyAlertTypeRecognised() {
        for type in AlertType.allCases {
            let marker = "[!\(type.rawValue.uppercased())]"
            let html = render("""
            > \(marker)
            > Body
            """)
            #expect(
                html.contains("alert-\(type.rawValue)"),
                "expected alert-\(type.rawValue) class for \(marker); got: \(html)"
            )
            #expect(
                html.contains(">\(type.defaultTitle)</p>"),
                "expected default title \(type.defaultTitle) for \(marker); got: \(html)"
            )
        }
    }

    @Test("a title supplied after the marker replaces the default")
    func customTitleOverridesDefault() {
        let html = render("""
        > [!WARNING] Heads up
        > Body
        """)
        #expect(html.contains("<p class=\"alert-title\">Heads up</p>"))
    }

    @Test("inline formatting in the title is preserved")
    func titleKeepsInlineFormatting() {
        let html = render("""
        > [!NOTE] **Theory:** something
        > More.
        """)
        // The title should contain a <strong> rendered from `**Theory:**`.
        #expect(html.contains("<strong>Theory:</strong>"))
        // The "Theory:" text must not leak into the body.
        #expect(!html.contains("<p><strong>Theory:</strong>"))
    }

    @Test("the marker is matched case-insensitively")
    func markerCaseInsensitive() {
        let html = render("""
        > [!tip]
        > Body
        """)
        #expect(html.contains("alert-tip"))
    }

    @Test("a blockquote without an alert marker is left as <blockquote>")
    func plainBlockquoteUntouched() {
        let html = render("> Just a quote.")
        #expect(html.contains("<blockquote>"))
        #expect(!html.contains("alert"))
    }

    @Test("an unknown type like [!HINT] is left as a normal blockquote")
    func unknownTypeFallsThrough() {
        let html = render("""
        > [!HINT]
        > Body
        """)
        #expect(html.contains("<blockquote>"))
        #expect(!html.contains("<aside"))
        // The literal marker survives.
        #expect(html.contains("[!HINT]"))
    }
}
