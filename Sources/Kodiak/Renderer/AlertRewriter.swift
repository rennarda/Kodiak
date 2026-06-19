import Foundation
import Markdown

/// The five GitHub-Flavored Markdown "alert" types. The raw value doubles as
/// the lowercase CSS-class suffix (`alert-note`, `alert-tip`, ...).
public enum AlertType: String, CaseIterable, Sendable {
    case note
    case tip
    case important
    case warning
    case caution

    /// Title used when the author hasn't supplied one after the marker.
    var defaultTitle: String {
        switch self {
        case .note: return "Note"
        case .tip: return "Tip"
        case .important: return "Important"
        case .warning: return "Warning"
        case .caution: return "Caution"
        }
    }

    /// Match the marker text inside `[!…]` (case-insensitive).
    static func from(markerText: String) -> AlertType? {
        return AlertType(rawValue: markerText.lowercased())
    }
}

/// Detects GitHub-style alert blockquotes and rewrites them to a styled
/// `<aside>` element. Recognised syntax:
///
/// ```
/// > [!NOTE]
/// > Body
/// ```
///
/// and Bear's variant where a title follows the marker on the same line:
///
/// ```
/// > [!WARNING] Title
/// > Body
/// ```
///
/// The matched blockquote is replaced wholesale with an `HTMLBlock`. The body
/// (every block child after the marker line) is rendered through swift-markdown's
/// standard `HTMLFormatter`. Nested blockquotes inside the alert are processed
/// first (the rewriter recurses) so an alert can contain another alert.
public struct AlertRewriter: MarkupRewriter {
    public init() {}

    public mutating func visitBlockQuote(_ blockQuote: BlockQuote) -> Markup? {
        // Recurse into children first so nested alerts (rare but possible) and
        // any other rewriters' side effects are already applied.
        let rewritten = defaultVisit(blockQuote)
        guard let bq = rewritten as? BlockQuote else { return rewritten }

        let blockChildren = Array(bq.blockChildren)
        guard let firstParagraph = blockChildren.first as? Paragraph else { return bq }

        let inlineChildren = Array(firstParagraph.inlineChildren)
        guard let firstText = inlineChildren.first as? Text else { return bq }

        guard let parsed = Self.parseMarker(in: firstText.string) else { return bq }
        let type = parsed.type
        let trailingText = parsed.trailingText

        // The first paragraph may include the body separated only by a soft
        // line break (no blank `>` line between marker and body — GitHub's
        // canonical form). Find the first soft/hard line break; everything
        // before it is the title, everything after becomes a body paragraph.
        let breakIndex = inlineChildren.dropFirst().firstIndex(where: Self.isLineBreak)
        let titleInlines = breakIndex.map { Array(inlineChildren[1..<$0]) }
            ?? Array(inlineChildren.dropFirst())
        let postBreakInlines: [InlineMarkup] = breakIndex.map { Array(inlineChildren[($0 + 1)...]) } ?? []

        // Build the title's inline HTML.
        //
        // The first text node contributes only the characters after `[!TYPE]`,
        // trimmed of leading whitespace. All other inline siblings up to the
        // first break contribute as-is — this keeps formatting like
        // `[!NOTE] **Theory:**` rendering `<strong>` inside the title.
        var titleHTML = ""
        let trimmedTrailing = Self.trimLeadingWhitespace(trailingText)
        if !trimmedTrailing.isEmpty {
            titleHTML += Self.escapeHTMLText(trimmedTrailing)
        }
        for inline in titleInlines {
            titleHTML += HTMLFormatter.format(inline)
        }
        if titleHTML.isEmpty {
            titleHTML = Self.escapeHTMLText(type.defaultTitle)
        }

        // Body: inline content after the first paragraph's line break, wrapped
        // in a <p>, followed by every subsequent block child of the original
        // blockquote rendered through the standard formatter.
        var bodyHTML = ""
        if !postBreakInlines.isEmpty {
            let inlineHTML = postBreakInlines.map { HTMLFormatter.format($0) }.joined()
            bodyHTML += "<p>\(inlineHTML)</p>\n"
        }
        bodyHTML += blockChildren.dropFirst()
            .map { HTMLFormatter.format($0) }
            .joined()

        let html = """
        <aside class="alert alert-\(type.rawValue)">
        <p class="alert-title">\(titleHTML)</p>
        \(bodyHTML)</aside>
        """
        return HTMLBlock(html)
    }

    /// True for inline nodes that swift-markdown produces from a newline inside
    /// a paragraph (either a soft break from a plain newline, or a hard break
    /// from a `\` line continuation).
    private static func isLineBreak(_ inline: InlineMarkup) -> Bool {
        return inline is SoftBreak || inline is LineBreak
    }

    /// Match `[!TYPE]` at the start of a string (case-insensitive). Returns the
    /// matched type and the remainder of the string (everything after the
    /// closing `]`), or `nil` if the prefix doesn't conform.
    static func parseMarker(in source: String) -> (type: AlertType, trailingText: String)? {
        guard source.hasPrefix("[!") else { return nil }
        guard let closing = source.range(of: "]") else { return nil }
        let inner = source[source.index(source.startIndex, offsetBy: 2)..<closing.lowerBound]
        guard !inner.isEmpty else { return nil }
        guard let type = AlertType.from(markerText: String(inner)) else { return nil }
        let trailing = source[closing.upperBound...]
        return (type, String(trailing))
    }

    private static func trimLeadingWhitespace(_ s: String) -> String {
        return String(s.drop(while: { $0.isWhitespace }))
    }

    /// HTML-escape the characters that would otherwise break out of attribute
    /// or text contexts. Used only for the title text we extract directly from
    /// a `Text` node; everything else passes through `HTMLFormatter` which
    /// already escapes.
    private static func escapeHTMLText(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&#39;")
            default: out.append(ch)
            }
        }
        return out
    }
}

public extension Document {
    /// Returns a copy of this `Document` with every GitHub-style alert
    /// blockquote rewritten to a styled `<aside>` element.
    func rewritingAlerts() -> Document {
        var rewriter = AlertRewriter()
        guard let result = rewriter.visit(self) as? Document else { return self }
        return result
    }
}
