import Foundation

/// Rewrites Bear-specific Markdown tokens (`[[Note Name]]`, `::highlight::`,
/// `~underline~`, and `#tag`) into plain Markdown / HTML before the source is
/// handed to swift-markdown.
///
/// The preprocessor only touches plain-text contexts. It skips:
///   * Fenced code blocks delimited by ``` ``` ``` or `~~~`.
///   * Indented code blocks (a line beginning with four spaces that follows
///     a blank line).
///   * Inline code spans delimited by `` ` ``.
///
/// Note that `~~~` is also a valid CommonMark fenced-code delimiter. Fenced
/// block detection therefore runs first; the `~text~` underline rule never
/// fires on a fence opener line.
///
/// Tag handling: the configured `sourceTag` (e.g. `"blog"`) is removed wholesale
/// from the output because every published post carries it and it would be
/// redundant noise. Every other tag is wrapped in
/// `<span class="tag">#name</span>` so a site stylesheet can render it as a
/// chip / link / whatever the author wants.
public struct BearMarkdownPreprocessor {
    /// Maps lower-cased note titles to their slug target (post or page).
    public let slugByTitle: [String: SlugTarget]

    /// The relative directory prefix used when resolving a wiki-link to a
    /// **post**. Defaults to `posts` (correct when the renderer is being
    /// invoked from the site root). The caller supplies the right prefix
    /// for the current render context.
    public let postsPathPrefix: String

    /// The relative directory prefix used when resolving a wiki-link to a
    /// **page**. Defaults to `pages` (correct from the site root).
    public let pagesPathPrefix: String

    /// The bare tag name (without the leading `#`) that marks a note as a blog
    /// post. Tags matching this name exactly are removed from the rendered
    /// output. All other tags are wrapped in a styled link.
    public let sourceTag: String

    /// URL prefix used when emitting `<a class="tag" href="…/…">`. Defaults
    /// to `../tags`, which is correct for a post page rendered at
    /// `posts/<slug>/index.html` linking to `posts/tags/<tagSlug>/`.
    public let tagsPathPrefix: String

    public init(
        slugByTitle: [String: SlugTarget],
        postsPathPrefix: String = "posts",
        pagesPathPrefix: String = "pages",
        sourceTag: String = "blog",
        tagsPathPrefix: String = "../tags"
    ) {
        self.slugByTitle = slugByTitle
        self.postsPathPrefix = postsPathPrefix
        self.pagesPathPrefix = pagesPathPrefix
        self.sourceTag = sourceTag
        self.tagsPathPrefix = tagsPathPrefix
    }

    /// Rewrites Bear tokens in `source` and returns the transformed Markdown.
    public func preprocess(_ source: String) -> String {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var output: [String] = []
        output.reserveCapacity(lines.count)

        var inFencedBlock = false
        var fenceDelimiter: Character? = nil
        var fenceLength = 0
        var inIndentedBlock = false
        var previousLineWasBlank = true // top-of-file counts as "after a blank line"

        // Footnote definitions encountered at the line level. The list
        // preserves first-seen order, which is what we render in the
        // appended footnotes section.
        var footnoteOrder: [String] = []
        var footnoteDefinitions: [String: String] = [:]

        for line in lines {
            let isBlank = line.allSatisfy { $0 == " " || $0 == "\t" }

            // Fenced-block handling takes precedence over every inline rule.
            if inFencedBlock {
                output.append(line)
                if isClosingFence(line: line, delimiter: fenceDelimiter!, openLength: fenceLength) {
                    inFencedBlock = false
                    fenceDelimiter = nil
                    fenceLength = 0
                }
                previousLineWasBlank = isBlank
                continue
            }

            if let (delim, count) = openingFence(line: line) {
                inFencedBlock = true
                fenceDelimiter = delim
                fenceLength = count
                inIndentedBlock = false
                output.append(line)
                previousLineWasBlank = false
                continue
            }

            // Indented code block: enter when a 4-space-indented line follows
            // a blank line, and remain inside it until a non-indented
            // non-blank line appears (blank lines inside the block are kept).
            if inIndentedBlock {
                if isBlank || isIndentedCodeLine(line) {
                    output.append(line)
                    previousLineWasBlank = isBlank
                    continue
                } else {
                    inIndentedBlock = false
                }
            } else if previousLineWasBlank && isIndentedCodeLine(line) {
                inIndentedBlock = true
                output.append(line)
                previousLineWasBlank = isBlank
                continue
            }

            // Footnote definition: `[^id]: text` at the start of a line.
            // Collect, drop the line entirely (we'll append a rendered
            // footnotes section to the output below). Definitions inside
            // code blocks are caught by the earlier code-handling branches.
            if let (id, text) = parseFootnoteDefinition(line: line) {
                if footnoteDefinitions[id] == nil {
                    footnoteOrder.append(id)
                }
                footnoteDefinitions[id] = text
                // Don't append a line, but treat as blank for the
                // next iteration's indented-block detection so we don't
                // erroneously start one.
                previousLineWasBlank = true
                continue
            }

            // Plain-text-ish line: do the inline rewrite, respecting inline
            // code spans.
            output.append(rewriteLine(line))
            previousLineWasBlank = isBlank
        }

        var result = output.joined(separator: "\n")
        if !footnoteOrder.isEmpty {
            result += "\n\n" + renderFootnoteSection(
                order: footnoteOrder,
                definitions: footnoteDefinitions
            )
        }
        return result
    }

    // MARK: - Fenced block detection

    /// Returns the fence delimiter character and run length if `line` opens a
    /// fenced code block, otherwise `nil`. Fence openers may be indented up to
    /// three spaces per CommonMark.
    private func openingFence(line: String) -> (Character, Int)? {
        let trimmed = stripLeadingSpaces(line, max: 3)
        return fenceRun(trimmed)
    }

    /// Returns true if `line` closes a fenced block opened with `delimiter` and
    /// at least `openLength` characters. CommonMark requires the closing fence
    /// to use the same character and be at least as long, with no info string.
    private func isClosingFence(line: String, delimiter: Character, openLength: Int) -> Bool {
        let trimmed = stripLeadingSpaces(line, max: 3)
        guard let (char, count) = fenceRun(trimmed) else { return false }
        guard char == delimiter, count >= openLength else { return false }
        // After the run, only whitespace is allowed for it to be a closer.
        let afterRun = trimmed.dropFirst(count)
        return afterRun.allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// Detects a run of three-or-more identical fence characters at the start
    /// of `line`. Returns `(character, runLength)` or `nil`.
    private func fenceRun(_ line: Substring) -> (Character, Int)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in line {
            if ch == first { count += 1 } else { break }
        }
        return count >= 3 ? (first, count) : nil
    }

    private func stripLeadingSpaces(_ line: String, max: Int) -> Substring {
        var idx = line.startIndex
        var stripped = 0
        while idx < line.endIndex, line[idx] == " ", stripped < max {
            idx = line.index(after: idx)
            stripped += 1
        }
        return line[idx...]
    }

    private func isIndentedCodeLine(_ line: String) -> Bool {
        // Four leading spaces (or a leading tab) marks an indented code line.
        if line.hasPrefix("    ") { return true }
        if line.hasPrefix("\t") { return true }
        return false
    }

    // MARK: - Inline rewriting

    /// Rewrites Bear tokens on a single line, skipping inline code spans.
    private func rewriteLine(_ line: String) -> String {
        // Split the line into alternating non-code / code segments based on
        // backtick spans, rewrite only the non-code segments, and reassemble.
        let segments = splitOnInlineCode(line)
        var result = ""
        result.reserveCapacity(line.count)
        for segment in segments {
            if segment.isCode {
                result.append(segment.text)
            } else {
                result.append(rewriteTokens(segment.text))
            }
        }
        return result
    }

    private struct Segment {
        let text: String
        let isCode: Bool
    }

    /// Splits a line into alternating non-code and code segments. A code span
    /// is a run of `n` backticks followed by content followed by a matching run
    /// of `n` backticks (CommonMark rule, simplified). Unmatched openers are
    /// treated as regular text.
    private func splitOnInlineCode(_ line: String) -> [Segment] {
        var segments: [Segment] = []
        let chars = Array(line)
        var i = 0
        var plainStart = 0

        while i < chars.count {
            if chars[i] == "`" {
                // Measure the opener run length.
                var openLen = 0
                var j = i
                while j < chars.count, chars[j] == "`" {
                    openLen += 1
                    j += 1
                }
                // Search for a matching closer of the same length.
                var k = j
                var closerStart: Int? = nil
                while k < chars.count {
                    if chars[k] == "`" {
                        var closeLen = 0
                        var m = k
                        while m < chars.count, chars[m] == "`" {
                            closeLen += 1
                            m += 1
                        }
                        if closeLen == openLen {
                            closerStart = k
                            break
                        }
                        k = m
                    } else {
                        k += 1
                    }
                }

                if let closerStart {
                    // Emit any plain text accumulated before the opener.
                    if plainStart < i {
                        segments.append(Segment(text: String(chars[plainStart..<i]), isCode: false))
                    }
                    let codeEnd = closerStart + openLen
                    segments.append(Segment(text: String(chars[i..<codeEnd]), isCode: true))
                    i = codeEnd
                    plainStart = i
                } else {
                    // Unmatched opener — treat the backticks as plain text and
                    // keep scanning past them.
                    i = j
                }
            } else {
                i += 1
            }
        }

        if plainStart < chars.count {
            segments.append(Segment(text: String(chars[plainStart..<chars.count]), isCode: false))
        }
        return segments
    }

    /// Applies the Bear-token rewrites to a single non-code text run.
    ///
    /// Order matters:
    /// 1. Bear's JSON metadata comments (`<!-- {...} -->`) are stripped first
    ///    so they can't accidentally satisfy a delimiter pair later.
    /// 2. Wiki links — they may contain text we don't want to re-interpret.
    /// 3. Strikethrough (`~~…~~`) before underline so the longer `~~` pair
    ///    can't be eaten by the single-`~` underline matcher.
    /// 4. Underline (`~…~`), highlight (`==…==`).
    /// 5. Inline math (`$…$`).
    /// 6. Tags (`#name`) before footnote references — the footnote rewriter
    ///    emits `href="#fn-id"` which contains a `#`, and the tag scanner
    ///    would otherwise eat `#fn` out of it.
    /// 7. Footnote references (`[^id]` — definitions are stripped at the
    ///    line level before we reach here).
    private func rewriteTokens(_ text: String) -> String {
        var s = text
        s = stripBearMetadataComments(s)
        s = rewriteWikiLinks(s)
        s = rewriteStrikethrough(s)
        s = rewriteUnderlines(s)
        s = rewriteHighlights(s)
        s = rewriteInlineMath(s)
        s = rewriteTags(s)
        s = rewriteFootnoteReferences(s)
        return s
    }

    /// `[[Note Name]]` → resolved link or unresolved span.
    private func rewriteWikiLinks(_ text: String) -> String {
        var result = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count, chars[i] == "[", chars[i + 1] == "[" {
                // Look for the closing `]]`.
                var j = i + 2
                var found = false
                while j + 1 < chars.count {
                    if chars[j] == "]" && chars[j + 1] == "]" {
                        found = true
                        break
                    }
                    // Don't span across nested `[[`.
                    if chars[j] == "[" && j + 1 < chars.count && chars[j + 1] == "[" {
                        break
                    }
                    j += 1
                }
                if found {
                    let inner = String(chars[(i + 2)..<j])
                    result.append(renderWikiLink(noteName: inner))
                    i = j + 2
                    continue
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    private func renderWikiLink(noteName: String) -> String {
        let trimmed = noteName.trimmingCharacters(in: .whitespaces)
        let key = trimmed.lowercased()
        guard let target = slugByTitle[key] else {
            return "<span class=\"wiki-unresolved\">\(trimmed)</span>"
        }
        let prefix: String
        switch target.kind {
        case .post: prefix = postsPathPrefix
        case .page: prefix = pagesPathPrefix
        }
        return "[\(trimmed)](\(prefix)/\(target.slug)/)"
    }

    /// `==text==` → `<mark>text</mark>`. Bear's standard-markdown export uses
    /// this form; the inner text must not start or end with whitespace and
    /// must be non-empty.
    ///
    /// Bear lets the author colour-tint a highlight by prefixing the inner
    /// text with a coloured-circle emoji (🟢🔴🔵🟡🟣). When we find one we
    /// strip the emoji and tag the `<mark>` with a colour class so the
    /// stylesheet can theme each variant independently.
    private func rewriteHighlights(_ text: String) -> String {
        return rewritePairedDelimiter(
            text,
            delimiter: "==",
            requireWordBoundary: false,
            wrap: { inner in
                if let (color, remaining) = Self.extractHighlightColor(from: inner) {
                    return "<mark class=\"hl-\(color)\">\(remaining)</mark>"
                }
                return "<mark>\(inner)</mark>"
            }
        )
    }

    /// Map of Bear's coloured-circle emojis to the CSS-class colour name. The
    /// keys are the literal emojis Bear emits.
    private static let highlightColorByEmoji: [Character: String] = [
        "🟢": "green",
        "🔴": "red",
        "🔵": "blue",
        "🟡": "yellow",
        "🟣": "purple",
    ]

    /// If the inner text of a highlight starts with one of Bear's coloured
    /// circles (followed by optional whitespace), return the colour name and
    /// the remaining text. Otherwise return `nil`.
    private static func extractHighlightColor(from inner: String) -> (color: String, remaining: String)? {
        guard let first = inner.first, let color = highlightColorByEmoji[first] else {
            return nil
        }
        let rest = inner.dropFirst().drop(while: { $0.isWhitespace })
        // If the emoji was the entire inner content, treat the highlight as
        // uncoloured rather than emitting an empty `<mark>`.
        guard !rest.isEmpty else { return nil }
        return (color, String(rest))
    }

    /// `~~text~~` → `<del>text</del>`. GitHub-Flavoured strikethrough. Runs
    /// before the underline rule so the `~~` pair can't be misinterpreted as
    /// two adjacent single-tilde underlines.
    private func rewriteStrikethrough(_ text: String) -> String {
        return rewritePairedDelimiter(
            text,
            delimiter: "~~",
            requireWordBoundary: false,
            wrap: { "<del>\($0)</del>" }
        )
    }

    /// `~text~` → `<u>text</u>`. Conservative bounds: the opening `~` must be
    /// preceded by start-of-string, whitespace, or punctuation; the closing
    /// `~` must be followed by end-of-string, whitespace, or punctuation. The
    /// inner text must not begin or end with whitespace and must be non-empty.
    /// `foo~bar~baz` is therefore left alone. Adjacent `~` characters are not
    /// treated as openers/closers, so `~~strikethrough~~` is left for the
    /// strikethrough pass.
    private func rewriteUnderlines(_ text: String) -> String {
        return rewritePairedDelimiter(
            text,
            delimiter: "~",
            requireWordBoundary: true,
            // Reject any `~` that is adjacent to another `~`. After the
            // strikethrough pass this is rare, but residual unmatched `~~`
            // sequences (e.g. `~~~text~`) must not be mis-claimed as an
            // underline span.
            forbidAdjacentChar: "~",
            wrap: { "<u>\($0)</u>" }
        )
    }

    /// Generic paired-delimiter rewriter shared by the highlight, strikethrough,
    /// and underline rules.
    private func rewritePairedDelimiter(
        _ text: String,
        delimiter: String,
        requireWordBoundary: Bool,
        forbidAdjacentChar: Character? = nil,
        wrap: (String) -> String
    ) -> String {
        let chars = Array(text)
        let delimChars = Array(delimiter)
        let delimLen = delimChars.count
        var result = ""
        var i = 0

        // Helper: is the character immediately before / after the supplied
        // index the forbidden adjacent character? Used by the underline rule
        // to refuse openers/closers next to another `~`.
        func isForbiddenBefore(_ index: Int) -> Bool {
            guard let f = forbidAdjacentChar, index > 0 else { return false }
            return chars[index - 1] == f
        }
        func isForbiddenAfter(_ index: Int) -> Bool {
            guard let f = forbidAdjacentChar, index < chars.count else { return false }
            return chars[index] == f
        }

        while i < chars.count {
            if matches(chars: chars, at: i, pattern: delimChars) {
                // Reject openers that abut the forbidden character on either
                // side of the delimiter run.
                if isForbiddenBefore(i) || isForbiddenAfter(i + delimLen) {
                    result.append(chars[i])
                    i += 1
                    continue
                }

                // For underline, the opener requires a left word boundary.
                let leftOK: Bool
                if requireWordBoundary {
                    leftOK = isLeftBoundary(chars: chars, openerStart: i)
                } else {
                    leftOK = true
                }

                if leftOK {
                    // Find a matching closer. Inner text must not start with
                    // whitespace (so the immediate character after the opener
                    // must be non-whitespace) and must be non-empty.
                    let innerStart = i + delimLen
                    if innerStart < chars.count, !chars[innerStart].isWhitespace {
                        // Scan for a closer.
                        var j = innerStart
                        var matchEnd: Int? = nil
                        while j < chars.count {
                            if matches(chars: chars, at: j, pattern: delimChars) {
                                // Inner text must not END with whitespace and
                                // the closer must not abut the forbidden
                                // adjacent character on either side.
                                let closerEnd = j + delimLen
                                let abutsForbidden = isForbiddenBefore(j) || isForbiddenAfter(closerEnd)
                                if j > innerStart, !chars[j - 1].isWhitespace, !abutsForbidden {
                                    let rightOK: Bool
                                    if requireWordBoundary {
                                        rightOK = isRightBoundary(chars: chars, closerEnd: closerEnd)
                                    } else {
                                        rightOK = true
                                    }
                                    if rightOK {
                                        matchEnd = j
                                        break
                                    }
                                }
                                // Skip past this delimiter run and keep
                                // searching for another candidate closer.
                                j += delimLen
                            } else {
                                j += 1
                            }
                        }
                        if let matchEnd {
                            let inner = String(chars[innerStart..<matchEnd])
                            result.append(wrap(inner))
                            i = matchEnd + delimLen
                            continue
                        }
                    }
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    private func matches(chars: [Character], at index: Int, pattern: [Character]) -> Bool {
        guard index + pattern.count <= chars.count else { return false }
        for offset in 0..<pattern.count where chars[index + offset] != pattern[offset] {
            return false
        }
        return true
    }

    private func isLeftBoundary(chars: [Character], openerStart: Int) -> Bool {
        if openerStart == 0 { return true }
        let prev = chars[openerStart - 1]
        if prev.isWhitespace { return true }
        if prev.isLetter || prev.isNumber { return false }
        return true // punctuation or other
    }

    private func isRightBoundary(chars: [Character], closerEnd: Int) -> Bool {
        if closerEnd >= chars.count { return true }
        let next = chars[closerEnd]
        if next.isWhitespace { return true }
        if next.isLetter || next.isNumber { return false }
        return true
    }

    // MARK: - Bear metadata comments

    /// Bear inserts JSON-shaped HTML comments to carry metadata for some
    /// inline elements (e.g. link previews):
    /// `[text](url)<!-- {"preview":"true"} -->`. They shouldn't reach the
    /// published page. Strip every `<!-- {...} -->` whose body is a JSON
    /// object — non-JSON HTML comments are left untouched.
    private func stripBearMetadataComments(_ text: String) -> String {
        // Lazily build the regex once per call; the cost is negligible
        // compared to the surrounding tokeniser work and avoids static
        // initialisation in the type.
        let pattern = #"<!--\s*\{[^}]*\}\s*-->"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    // MARK: - Inline math

    /// `$expr$` → `<span class="math">expr</span>`. The inner expression must
    /// be non-empty, must not start or end with whitespace, and must not
    /// contain a literal `$`. To avoid eating prose like `$5 then $10`, we
    /// require the opening `$` to be at a left word boundary and the closing
    /// `$` to not be followed by a digit.
    private func rewriteInlineMath(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        result.reserveCapacity(chars.count)
        var i = 0

        while i < chars.count {
            if chars[i] == "$", isLeftBoundary(chars: chars, openerStart: i) {
                // Inner must start with a non-whitespace, non-`$` character.
                let innerStart = i + 1
                if innerStart < chars.count,
                   !chars[innerStart].isWhitespace,
                   chars[innerStart] != "$" {
                    var j = innerStart
                    var closeIndex: Int? = nil
                    while j < chars.count {
                        if chars[j] == "$" {
                            // Closer must not be preceded by whitespace and the
                            // character after the closer must not be a digit
                            // (prevents matches like `$5 then $10`).
                            if chars[j - 1].isWhitespace == false {
                                let next = j + 1
                                let nextChar = next < chars.count ? chars[next] : nil
                                if !(nextChar?.isNumber ?? false) {
                                    closeIndex = j
                                    break
                                }
                            }
                            // Not a valid closer — but `$` inside a math
                            // expression isn't supported; we abort the scan
                            // and treat the opener as plain text.
                            break
                        }
                        j += 1
                    }
                    if let closeIndex {
                        let inner = String(chars[innerStart..<closeIndex])
                        result.append("<span class=\"math\">\(escapeHTML(inner))</span>")
                        i = closeIndex + 1
                        continue
                    }
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    /// Minimal HTML escape used inside generated `<span class="math">`. The
    /// math expression is verbatim user text — we mustn't let it inject
    /// markup.
    private func escapeHTML(_ s: String) -> String {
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

    // MARK: - Footnotes

    /// Recognise a footnote definition line: `[^id]: text`. The id may
    /// contain letters, digits, hyphens, or underscores. Leading whitespace
    /// on the line is permitted (Bear sometimes wraps these in lists).
    ///
    /// Returns `(id, text)` if the line is a definition, otherwise `nil`.
    private func parseFootnoteDefinition(line: String) -> (id: String, text: String)? {
        // Optional leading whitespace, then `[^`, an id of `[A-Za-z0-9_-]+`,
        // then `]:`, then optional whitespace, then arbitrary text.
        let pattern = #"^\s*\[\^([A-Za-z0-9_-]+)\]:\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: line, range: range),
              match.numberOfRanges == 3
        else { return nil }
        let id = ns.substring(with: match.range(at: 1))
        let text = ns.substring(with: match.range(at: 2))
        return (id, text)
    }

    /// `[^id]` (inline) → `<sup class="footnote-ref" id="fnref-id"><a href="#fn-id">id</a></sup>`.
    private func rewriteFootnoteReferences(_ text: String) -> String {
        let pattern = #"\[\^([A-Za-z0-9_-]+)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        let matches = regex.matches(in: text, range: range)
        if matches.isEmpty { return text }

        var result = ""
        var cursor = 0
        for match in matches {
            let id = ns.substring(with: match.range(at: 1))
            let fullRange = match.range
            if fullRange.location > cursor {
                result += ns.substring(with: NSRange(
                    location: cursor,
                    length: fullRange.location - cursor
                ))
            }
            result += "<sup class=\"footnote-ref\" id=\"fnref-\(id)\"><a href=\"#fn-\(id)\">\(escapeHTML(id))</a></sup>"
            cursor = fullRange.location + fullRange.length
        }
        if cursor < ns.length {
            result += ns.substring(from: cursor)
        }
        return result
    }

    /// Render the collected footnote definitions as a single block of raw
    /// HTML the CommonMark parser will pass through. The order matches the
    /// first-seen order in the source.
    private func renderFootnoteSection(
        order: [String],
        definitions: [String: String]
    ) -> String {
        var items: [String] = []
        for id in order {
            guard let text = definitions[id] else { continue }
            items.append(
                "<li id=\"fn-\(id)\">\(escapeHTML(text)) <a href=\"#fnref-\(id)\" class=\"footnote-backref\">↩</a></li>"
            )
        }
        return """
        <section class="footnotes">
        <ol>
        \(items.joined(separator: "\n"))
        </ol>
        </section>
        """
    }

    // MARK: - Tags

    /// Walk the text scanning for `#tag` tokens. A token matching `sourceTag`
    /// is removed (along with one adjacent whitespace character); every other
    /// token is wrapped in `<span class="tag">#name</span>`.
    ///
    /// Tag pattern: `#` followed by a first segment whose first character is a
    /// letter or underscore, then zero or more `/segment` continuations whose
    /// first character may also be a digit (so `#work/log/2026/05/06` matches
    /// as one tag rather than `#work/log` + `/2026/05/06`).
    ///
    /// Boundaries: the `#` must be at start-of-string or preceded by
    /// whitespace/punctuation, and the character following the tag must be
    /// end-of-string or whitespace/punctuation. `foo#bar` is therefore not a
    /// tag, while `tag.` and `tag, ` are.
    private func rewriteTags(_ text: String) -> String {
        let chars = Array(text)
        var result = ""
        result.reserveCapacity(chars.count)
        var i = 0

        while i < chars.count {
            if chars[i] == "#", Self.isTagLeftBoundary(chars: chars, hashIndex: i),
               let tagEnd = Self.scanTag(chars: chars, hashIndex: i),
               Self.isTagRightBoundary(chars: chars, endIndex: tagEnd) {
                let name = String(chars[(i + 1)..<tagEnd])
                if name == sourceTag {
                    // Strip the source tag entirely. Consume one trailing
                    // whitespace if there is one; otherwise consume the
                    // leading whitespace we already emitted before the tag.
                    var next = tagEnd
                    if next < chars.count, chars[next].isWhitespace {
                        next += 1
                    } else if let last = result.last, last.isWhitespace {
                        result.removeLast()
                    }
                    i = next
                    continue
                } else {
                    // Wrap the tag as a link to its tag-index page. The
                    // original surrounding whitespace is preserved (no
                    // consumption) so the prose reads naturally where the
                    // author placed the tag.
                    let slug = PostIndexBuilder.deriveSlug(from: name)
                    // Wrap the `#` in its own span so themes can style the
                    // marker independently of the tag's name. The Bear theme
                    // uses this to mute the `#` while keeping the name in
                    // body colour; the minimal theme ignores it (both render
                    // identically there).
                    result.append(
                        "<a class=\"tag\" href=\"\(tagsPathPrefix)/\(slug)/\"><span class=\"tag-marker\">#</span>\(name)</a>"
                    )
                    i = tagEnd
                    continue
                }
            }
            result.append(chars[i])
            i += 1
        }

        return result
    }

    /// Scans a bare-tag pattern starting at `hashIndex` (which points to `#`).
    /// Returns the index one past the last character of the tag if a valid
    /// tag is found, otherwise `nil`.
    static func scanTag(chars: [Character], hashIndex: Int) -> Int? {
        var i = hashIndex + 1
        guard i < chars.count else { return nil }

        // First character after `#` must be a letter or underscore — this is
        // what disqualifies `#1234` from being a tag.
        guard Self.isTagStartChar(chars[i]) else { return nil }
        i += 1
        while i < chars.count, Self.isTagContinuationChar(chars[i]) {
            i += 1
        }

        // Optional `/segment` repeated. Continuation segments may start with a
        // digit, letter, or underscore — Bear allows e.g. `#log/2026/05/06`.
        while i < chars.count, chars[i] == "/" {
            let segmentStart = i + 1
            guard segmentStart < chars.count,
                  Self.isContinuationSegmentStartChar(chars[segmentStart])
            else { break }
            i = segmentStart + 1
            while i < chars.count, Self.isTagContinuationChar(chars[i]) {
                i += 1
            }
        }

        return i
    }

    private static func isTagStartChar(_ c: Character) -> Bool {
        return c.isLetter || c == "_"
    }

    private static func isContinuationSegmentStartChar(_ c: Character) -> Bool {
        return c.isLetter || c.isNumber || c == "_"
    }

    private static func isTagContinuationChar(_ c: Character) -> Bool {
        return c.isLetter || c.isNumber || c == "_"
    }

    private static func isTagLeftBoundary(chars: [Character], hashIndex: Int) -> Bool {
        if hashIndex == 0 { return true }
        let prev = chars[hashIndex - 1]
        if prev.isWhitespace { return true }
        if prev.isLetter || prev.isNumber { return false }
        return true // punctuation or symbol
    }

    private static func isTagRightBoundary(chars: [Character], endIndex: Int) -> Bool {
        if endIndex >= chars.count { return true }
        let next = chars[endIndex]
        if next.isWhitespace { return true }
        if next.isLetter || next.isNumber { return false }
        return true
    }
}
