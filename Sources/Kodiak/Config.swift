import Foundation
import TOMLKit

/// Site-wide configuration. v1 stores this inside a Bear note tagged
/// `#blog/configuration`; a TOML file on disk is still supported as an
/// optional override for development / CI use.
///
/// `site_title` is the only required field. All other fields fall back to
/// values in `Config.defaults` when absent from the TOML document.
public struct Config: Equatable, Sendable {
    public var siteTitle: String
    public var author: String
    public var baseURL: URL
    public var outputDirectory: URL
    public var sourceTag: String
    public var draftTag: String
    /// Sub-tag whose presence on a note marks it as the configuration carrier.
    /// Notes with this tag are excluded from the rendered site.
    public var configTag: String
    /// Maximum number of entries to emit in the Atom feed. The N most-recent
    /// posts are included; the rest are excluded so readers don't pull the
    /// whole site on every poll.
    public var feedMaxEntries: Int
    /// Number of paragraphs of each post's rendered HTML to include in the
    /// feed entry's `<content>`. A trailing "Continue reading →" link to the
    /// post page is appended when truncation happened.
    public var feedExcerptParagraphs: Int
    /// Name of the bundled theme to apply. See `Themes.swift` for the list
    /// of valid identifiers. Ignored when `themePath` is set.
    public var theme: String
    /// Optional path to a CSS file on disk. When set, overrides `theme` and
    /// the file's contents become the rendered site's stylesheet.
    public var themePath: URL?
    /// Sub-tag identifying a note as a standalone page (not a chronological
    /// post). Notes carrying this tag are routed to `pages/<slug>/index.html`
    /// and excluded from the post list, tag-index pages, and the Atom feed.
    public var pageTag: String
    /// Markdown rendered at the top of every post and page (but not the
    /// index — the index uses `pinnedMarkdown` instead). Populated by
    /// `Config.loadFromBear` when the configuration note contains a `#
    /// header` section.
    public var headerMarkdown: String?
    /// Markdown rendered at the top of the index page, before the post
    /// listing. Populated by `Config.loadFromBear` when the configuration
    /// note contains a `# pinned` section.
    public var pinnedMarkdown: String?
    /// Markdown rendered at the bottom of every page. Populated by
    /// `Config.loadFromBear` when the configuration note contains a `#
    /// footer` section.
    public var footerMarkdown: String?
    /// Optional image attached to the configuration note under `# Site image`.
    /// When present, SiteBuilder emits it as `icon.png` and templates refer
    /// to it from HTML and Atom metadata.
    public var siteImage: BearAttachmentRef?

    /// Default values applied when the corresponding TOML key is absent.
    public static let defaults: (
        author: String,
        baseURL: URL,
        outputDirectory: URL,
        sourceTag: String,
        draftTag: String,
        configTag: String,
        feedMaxEntries: Int,
        feedExcerptParagraphs: Int,
        theme: String,
        pageTag: String
    ) = (
        author: "",
        baseURL: URL(string: "http://localhost/")!,
        outputDirectory: URL(fileURLWithPath: "site"),
        sourceTag: "blog",
        draftTag: "blog/draft",
        configTag: "blog/configuration",
        feedMaxEntries: 10,
        feedExcerptParagraphs: 2,
        theme: "bear",
        pageTag: "blog/page"
    )

    public init(
        siteTitle: String,
        author: String = Config.defaults.author,
        baseURL: URL = Config.defaults.baseURL,
        outputDirectory: URL = Config.defaults.outputDirectory,
        sourceTag: String = Config.defaults.sourceTag,
        draftTag: String = Config.defaults.draftTag,
        configTag: String = Config.defaults.configTag,
        feedMaxEntries: Int = Config.defaults.feedMaxEntries,
        feedExcerptParagraphs: Int = Config.defaults.feedExcerptParagraphs,
        theme: String = Config.defaults.theme,
        themePath: URL? = nil,
        pageTag: String = Config.defaults.pageTag,
        headerMarkdown: String? = nil,
        pinnedMarkdown: String? = nil,
        footerMarkdown: String? = nil,
        siteImage: BearAttachmentRef? = nil
    ) {
        self.siteTitle = siteTitle
        self.author = author
        self.baseURL = baseURL
        self.outputDirectory = outputDirectory
        self.sourceTag = sourceTag
        self.draftTag = draftTag
        self.configTag = configTag
        self.feedMaxEntries = feedMaxEntries
        self.feedExcerptParagraphs = feedExcerptParagraphs
        self.theme = theme
        self.themePath = themePath
        self.pageTag = pageTag
        self.headerMarkdown = headerMarkdown
        self.pinnedMarkdown = pinnedMarkdown
        self.footerMarkdown = footerMarkdown
        self.siteImage = siteImage
    }
}

/// Errors raised while loading the configuration.
public enum ConfigError: Error, CustomStringConvertible, Equatable {
    /// The config file does not exist at the supplied URL.
    case fileNotFound(URL)
    /// The TOML document is syntactically invalid; the associated message comes
    /// from the underlying parser.
    case parseError(String)
    /// A required field is absent (e.g. `site_title`).
    case missingRequiredField(String)
    /// No note tagged with the configured config tag could be found in Bear.
    case bearConfigNoteNotFound(tag: String)
    /// Looking up the config note in Bear failed (bearcli error etc.).
    case bearStoreFailed(String)
    /// The `theme` config key referred to a theme that isn't bundled and
    /// no `theme_path` override was supplied.
    case unknownTheme(name: String)
    /// `theme_path` was set but no file exists at the resolved path.
    case themeFileNotFound(path: String)

    public var description: String {
        switch self {
        case .fileNotFound(let url):
            return "Config file not found: \(url.path)"
        case .parseError(let message):
            return "Failed to parse config: \(message)"
        case .missingRequiredField(let field):
            return "Missing required config field: \(field)"
        case .bearConfigNoteNotFound(let tag):
            return "No Bear note tagged #\(tag) was found. Create one containing your TOML configuration."
        case .bearStoreFailed(let message):
            return "Failed to read config from Bear: \(message)"
        case .unknownTheme(let name):
            return "Unknown theme '\(name)'. Bundled options: \(Themes.bundledNames.sorted().joined(separator: ", "))."
        case .themeFileNotFound(let path):
            return "Theme file not found: \(path)"
        }
    }
}

extension Config {
    /// Loads `Config` from a TOML file on disk.
    ///
    /// - Parameter url: The location of the `kodiak.toml` file.
    /// - Throws: `ConfigError.fileNotFound` if the path does not exist,
    ///   `ConfigError.parseError` if the file is not valid TOML, and
    ///   `ConfigError.missingRequiredField` if `site_title` is absent.
    public static func load(from url: URL) throws -> Config {
        // We check existence explicitly so users get a clear "file not found"
        // message rather than a generic NSCocoaErrorDomain read failure.
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ConfigError.fileNotFound(url)
        }

        let rawString: String
        do {
            rawString = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ConfigError.parseError("Unable to read \(url.path): \(error.localizedDescription)")
        }

        return try parse(toml: rawString)
    }

    /// Locate the configuration note in Bear (the first note tagged with
    /// `tag`), extract any TOML it contains, and parse it.
    ///
    /// Behaviour when multiple notes carry the tag is intentionally undefined:
    /// Bear returns them in its own order and we pick the first one. Make the
    /// tag unique.
    ///
    /// - Parameters:
    ///   - store: The Bear data source.
    ///   - tag: The sub-tag identifying the configuration note. Defaults to
    ///     `"blog/configuration"`.
    /// - Throws: `ConfigError.bearConfigNoteNotFound` if no note carries the
    ///   tag; `ConfigError.bearStoreFailed` for any underlying store error;
    ///   `ConfigError.parseError` or `ConfigError.missingRequiredField` for
    ///   TOML problems.
    public static func loadFromBear(
        store: BearStoreProtocol,
        tag: String = Config.defaults.configTag
    ) async throws -> Config {
        let summaries: [BearNoteSummary]
        do {
            summaries = try await store.listSummaries(tag: tag)
        } catch {
            throw ConfigError.bearStoreFailed(String(describing: error))
        }

        guard let firstSummary = summaries.first else {
            throw ConfigError.bearConfigNoteNotFound(tag: tag)
        }

        let note: BearNote
        do {
            note = try await store.note(id: firstSummary.id)
        } catch {
            throw ConfigError.bearStoreFailed(String(describing: error))
        }

        let toml = extractTOML(from: note.content)
        var config = try parse(toml: toml)
        // Preserve the tag we actually used; the TOML may or may not have a
        // `config_tag` key, but we always trust the runtime value over any
        // default if the user explicitly passed one in.
        if config.configTag == Config.defaults.configTag, tag != Config.defaults.configTag {
            config.configTag = tag
        }
        // Scan the rest of the note for `# header`, `# pinned`, `# footer`
        // H1 sections — these become site-wide chrome around every page.
        let sections = extractSections(from: note.content)
        config.headerMarkdown = sections["header"]
        config.pinnedMarkdown = sections["pinned"]
        config.footerMarkdown = sections["footer"]
        if let siteImageMarkdown = sections["site image"] {
            let attachments: [BearAttachmentRef]
            do {
                attachments = try await store.attachments(noteID: note.id)
            } catch {
                throw ConfigError.bearStoreFailed(String(describing: error))
            }
            config.siteImage = attachmentReferenced(in: siteImageMarkdown, attachments: attachments)
        }
        return config
    }

    /// Scan a Bear note body for top-level (`# `) sections whose heading
    /// text is one of `header`, `pinned`, or `footer` (case-insensitive,
    /// whitespace-tolerant). Returns a map from the lowercased heading to
    /// the section body as raw Markdown (everything up to the next H1 or
    /// end-of-note). Lines inside fenced code blocks are passed through
    /// unchanged so the TOML block above doesn't accidentally feed its own
    /// `#` characters into the section parser.
    static func extractSections(from noteContent: String) -> [String: String] {
        let recognised: Set<String> = ["header", "pinned", "footer", "site image"]
        let lines = noteContent.components(separatedBy: "\n")

        var sections: [String: String] = [:]
        var currentName: String? = nil
        var currentBody: [String] = []
        var inFencedBlock = false
        var fenceDelimiter: Character? = nil

        func flush() {
            if let name = currentName {
                // Trim leading/trailing blank lines but keep interior
                // whitespace exactly as written.
                var body = currentBody
                while body.first?.allSatisfy({ $0 == " " || $0 == "\t" }) == true {
                    body.removeFirst()
                }
                while body.last?.allSatisfy({ $0 == " " || $0 == "\t" }) == true {
                    body.removeLast()
                }
                if !body.isEmpty {
                    sections[name] = body.joined(separator: "\n")
                }
            }
            currentName = nil
            currentBody = []
        }

        for line in lines {
            // Toggle the fenced-block flag on ``` or ~~~ openers/closers so
            // section detection doesn't reach into the TOML code block.
            if let first = line.first, first == "`" || first == "~" {
                let runChar = first
                var count = 0
                for ch in line {
                    if ch == runChar { count += 1 } else { break }
                }
                if count >= 3 {
                    if inFencedBlock, runChar == fenceDelimiter {
                        inFencedBlock = false
                        fenceDelimiter = nil
                    } else if !inFencedBlock {
                        inFencedBlock = true
                        fenceDelimiter = runChar
                    }
                    if currentName != nil { currentBody.append(line) }
                    continue
                }
            }

            if !inFencedBlock, line.hasPrefix("# ") {
                let headingText = line.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased()
                flush()
                if recognised.contains(headingText) {
                    currentName = headingText
                }
                continue
            }

            // A line that starts with `#` immediately followed by a Bear
            // tag character (letter or underscore) is a tag line — Bear
            // places tags at the bottom of notes — and shouldn't be
            // captured as section content. `# header` (with a space)
            // already matched as a heading above.
            if !inFencedBlock, isBearTagLine(line) {
                continue
            }

            if currentName != nil {
                currentBody.append(line)
            }
        }
        flush()
        return sections
    }

    /// Returns true if `line` consists entirely of one or more Bear-style
    /// tags (`#tag` or `#nested/tag`) separated by whitespace. Used by the
    /// section parser to drop the trailing `#blog/configuration` (and
    /// friends) that Bear writes at the bottom of every tagged note.
    private static func isBearTagLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard !tokens.isEmpty else { return false }
        for token in tokens {
            guard token.hasPrefix("#"), token.count >= 2 else { return false }
            let rest = token.dropFirst()
            let first = rest.first!
            guard first.isLetter || first == "_" else { return false }
            for ch in rest.dropFirst() where !(ch.isLetter || ch.isNumber || ch == "_" || ch == "/" || ch == "-") {
                return false
            }
        }
        return true
    }

    /// Find the first image reference in the `# Site image` section and map it
    /// to one of the configuration note's attachments.
    private static func attachmentReferenced(
        in markdown: String,
        attachments: [BearAttachmentRef]
    ) -> BearAttachmentRef? {
        guard !attachments.isEmpty else { return nil }
        let pattern = #"!\[[^\]]*\]\(([^)]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsMarkdown = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: nsMarkdown.length))
        for match in matches where match.numberOfRanges >= 2 {
            let rawTarget = nsMarkdown.substring(with: match.range(at: 1))
            let filename = imageFilename(from: rawTarget)
            if let attachment = attachments.first(where: { $0.filename == filename }) {
                return attachment
            }
        }
        return attachments.count == 1 ? attachments[0] : nil
    }

    private static func imageFilename(from markdownTarget: String) -> String {
        var target = markdownTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.hasPrefix("<"), target.hasSuffix(">") {
            target.removeFirst()
            target.removeLast()
        }
        if target.hasPrefix("./") {
            target.removeFirst(2)
        }
        let decoded = target.removingPercentEncoding ?? target
        return URL(fileURLWithPath: decoded).lastPathComponent
    }

    /// Parse a TOML document already in memory. Used by both the file loader
    /// and the Bear loader so the parsing rules stay in one place.
    public static func parse(toml: String) throws -> Config {
        let table: TOMLTable
        do {
            table = try TOMLTable(string: toml)
        } catch let error as TOMLParseError {
            throw ConfigError.parseError("\(error.description) (\(error.source.debugDescription))")
        } catch {
            throw ConfigError.parseError(error.localizedDescription)
        }

        guard let siteTitleValue = table["site_title"], let siteTitle = siteTitleValue.string else {
            throw ConfigError.missingRequiredField("site_title")
        }

        let author = table["author"]?.string ?? Config.defaults.author

        let baseURL: URL
        if let raw = table["base_url"]?.string {
            guard let parsed = URL(string: raw) else {
                throw ConfigError.parseError("base_url is not a valid URL: \(raw)")
            }
            baseURL = parsed
        } else {
            baseURL = Config.defaults.baseURL
        }

        let outputDirectory: URL
        if let raw = table["output_directory"]?.string {
            outputDirectory = URL(fileURLWithPath: raw)
        } else {
            outputDirectory = Config.defaults.outputDirectory
        }

        let sourceTag = table["source_tag"]?.string ?? Config.defaults.sourceTag
        let draftTag = table["draft_tag"]?.string ?? Config.defaults.draftTag
        let configTag = table["config_tag"]?.string ?? Config.defaults.configTag
        let feedMaxEntries = table["feed_max_entries"]?.int ?? Config.defaults.feedMaxEntries
        let feedExcerptParagraphs = table["feed_excerpt_paragraphs"]?.int ?? Config.defaults.feedExcerptParagraphs
        let theme = table["theme"]?.string ?? Config.defaults.theme
        let themePath: URL?
        if let raw = table["theme_path"]?.string {
            themePath = URL(fileURLWithPath: raw)
        } else {
            themePath = nil
        }
        let pageTag = table["page_tag"]?.string ?? Config.defaults.pageTag

        return Config(
            siteTitle: siteTitle,
            author: author,
            baseURL: baseURL,
            outputDirectory: outputDirectory,
            sourceTag: sourceTag,
            draftTag: draftTag,
            configTag: configTag,
            feedMaxEntries: feedMaxEntries,
            feedExcerptParagraphs: feedExcerptParagraphs,
            theme: theme,
            themePath: themePath,
            pageTag: pageTag
        )
    }

    /// Pull the TOML payload out of a Bear note body.
    ///
    /// The convention is:
    ///   1. If a fenced code block exists (``` ``` ``` or `~~~`, with or
    ///      without an info string), return its inner content. The first
    ///      block wins.
    ///   2. Otherwise, return the whole body unchanged. Bear users typically
    ///      put `# Title` as the first line and `#blog/configuration` at the
    ///      end — both happen to start with `#`, which TOML treats as a
    ///      comment, so the document parses cleanly.
    static func extractTOML(from noteContent: String) -> String {
        let lines = noteContent.components(separatedBy: "\n")
        var fenceStart: Int? = nil
        var fenceEnd: Int? = nil
        var fenceLength = 0
        var fenceChar: Character = "`"

        for (index, line) in lines.enumerated() {
            // CommonMark allows up to three leading spaces before a fence.
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            let trimmed: String
            if leadingSpaces > 3 {
                trimmed = line
            } else {
                trimmed = String(line.drop(while: { $0 == " " }))
            }

            if fenceStart == nil {
                if let (char, count) = fenceRun(trimmed), count >= 3 {
                    fenceStart = index
                    fenceLength = count
                    fenceChar = char
                }
            } else {
                if let (char, count) = fenceRun(trimmed),
                   char == fenceChar, count >= fenceLength {
                    // A valid closer is a fence run of the same char and at
                    // least the same length, with only whitespace following.
                    let afterRun = trimmed.dropFirst(count)
                    if afterRun.allSatisfy({ $0 == " " || $0 == "\t" }) {
                        fenceEnd = index
                        break
                    }
                }
            }
        }

        if let s = fenceStart, let e = fenceEnd, s + 1 <= e {
            return lines[(s + 1)..<e].joined(separator: "\n")
        }
        return noteContent
    }

    /// If `line` begins with a run of three or more backticks or tildes,
    /// return the delimiter character and the run length. Otherwise `nil`.
    private static func fenceRun(_ line: String) -> (Character, Int)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in line {
            if ch == first { count += 1 } else { break }
        }
        return count >= 3 ? (first, count) : nil
    }
}
