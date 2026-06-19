import Foundation
import Markdown

/// Removes `Paragraph` nodes that have no visible content.
///
/// After `TagStripper` runs, a paragraph whose only content was a bare `#tag`
/// (very common in Bear notes — the tag list sits at the bottom of the body)
/// is left with a single empty `Text` child. The paragraph still renders as
/// `<p></p>` in the final HTML. This rewriter drops such paragraphs.
///
/// A paragraph is treated as empty only when every inline child is a `Text`
/// whose trimmed contents are empty. Paragraphs containing an image (even one
/// with no alt text), a link, inline HTML, or inline code are preserved.
public struct EmptyParagraphRemover: MarkupRewriter {
    public init() {}

    public mutating func visitParagraph(_ paragraph: Paragraph) -> Markup? {
        let rewritten = defaultVisit(paragraph)
        guard let para = rewritten as? Paragraph else { return rewritten }
        return Self.isEffectivelyEmpty(para) ? nil : para
    }

    static func isEffectivelyEmpty(_ paragraph: Paragraph) -> Bool {
        for child in paragraph.inlineChildren {
            if let text = child as? Text {
                if !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return false
                }
            } else {
                return false
            }
        }
        return true
    }
}

public extension Document {
    /// Returns a copy of this `Document` with paragraphs that have no visible
    /// content removed. Intended to run after `strippingBearTags()`.
    func removingEmptyParagraphs() -> Document {
        var rewriter = EmptyParagraphRemover()
        guard let result = rewriter.visit(self) as? Document else { return self }
        return result
    }
}
