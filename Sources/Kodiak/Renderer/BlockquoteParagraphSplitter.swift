import Foundation
import Markdown

/// Splits paragraphs inside a `BlockQuote` at soft- or hard-line breaks into
/// multiple paragraphs.
///
/// CommonMark joins consecutive `> line` lines into a single paragraph with
/// soft breaks between them, but Bear treats every `>` line as its own
/// paragraph in its export — and that's what users intuitively expect when
/// writing a blockquote in Bear. This rewriter restores that behaviour
/// without changing how paragraphs work outside of blockquotes.
///
/// Pipeline ordering: run **after** `AlertRewriter`. Alert-style blockquotes
/// (`> [!NOTE]…`) have already been replaced by `HTMLBlock` at that point, so
/// the splitter only sees true regular blockquotes — no risk of breaking
/// alert title detection.
public struct BlockquoteParagraphSplitter: MarkupRewriter {
    public init() {}

    public mutating func visitBlockQuote(_ blockQuote: BlockQuote) -> Markup? {
        // Visit nested content first so any nested blockquote rewrites get
        // applied recursively before we touch this level's children.
        let rewritten = defaultVisit(blockQuote)
        guard let bq = rewritten as? BlockQuote else { return rewritten }

        var newChildren: [BlockMarkup] = []
        var didSplit = false
        for child in bq.blockChildren {
            if let paragraph = child as? Paragraph {
                let parts = Self.split(paragraph: paragraph)
                if parts.count > 1 { didSplit = true }
                newChildren.append(contentsOf: parts as [BlockMarkup])
            } else {
                newChildren.append(child)
            }
        }
        guard didSplit else { return bq }
        return BlockQuote(newChildren)
    }

    /// Walk the paragraph's inline children, splitting at every `SoftBreak`
    /// or `LineBreak`. Returns one paragraph per resulting group of
    /// non-break inlines; empty groups are dropped.
    static func split(paragraph: Paragraph) -> [Paragraph] {
        var groups: [[InlineMarkup]] = [[]]
        for inline in paragraph.inlineChildren {
            if inline is SoftBreak || inline is LineBreak {
                groups.append([])
            } else {
                groups[groups.count - 1].append(inline)
            }
        }
        let nonEmpty = groups.filter { !$0.isEmpty }
        if nonEmpty.count <= 1 { return [paragraph] }
        return nonEmpty.map { Paragraph($0) }
    }
}

public extension Document {
    /// Returns a copy of this document with each blockquote's paragraphs
    /// split at line breaks, matching Bear's per-line paragraph convention.
    func splittingBlockquoteParagraphs() -> Document {
        var rewriter = BlockquoteParagraphSplitter()
        guard let result = rewriter.visit(self) as? Document else { return self }
        return result
    }
}
