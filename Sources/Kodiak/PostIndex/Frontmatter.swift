import Foundation
import TOMLKit

/// User-supplied per-note metadata pulled from a TOML `+++` block at the start
/// of the Markdown source. All fields are optional — anything absent falls back
/// to values derived from Bear's note metadata downstream.
public struct Frontmatter: Equatable, Sendable {
    public var title: String?
    public var date: Date?
    public var slug: String?
    public var tags: [String]?
    public var draft: Bool?

    public init(
        title: String? = nil,
        date: Date? = nil,
        slug: String? = nil,
        tags: [String]? = nil,
        draft: Bool? = nil
    ) {
        self.title = title
        self.date = date
        self.slug = slug
        self.tags = tags
        self.draft = draft
    }
}

/// The result of running `FrontmatterParser.split` on a Markdown source string:
/// the parsed frontmatter (if any) plus the Markdown body with the block
/// removed.
public struct FrontmatterSplit: Equatable {
    public let frontmatter: Frontmatter?
    public let body: String

    public init(frontmatter: Frontmatter?, body: String) {
        self.frontmatter = frontmatter
        self.body = body
    }
}

/// Errors raised while parsing a frontmatter block.
public enum FrontmatterError: Error, CustomStringConvertible, Equatable {
    /// The source begins with `+++\n` but no closing `+++` line is present.
    case unterminated
    /// The TOML inside the block is syntactically invalid.
    case parseError(String)

    public var description: String {
        switch self {
        case .unterminated:
            return "Frontmatter block is not terminated by a closing '+++' line."
        case .parseError(let message):
            return "Failed to parse frontmatter: \(message)"
        }
    }
}

/// Splits a Markdown source into an optional TOML frontmatter block and the
/// remaining body. A frontmatter block is recognised only when the source
/// begins with the exact sequence `+++\n`.
public enum FrontmatterParser {
    /// Detects and parses a leading `+++ … +++` TOML frontmatter block.
    ///
    /// - Parameter source: The full Markdown source as Bear returned it.
    /// - Returns: A `FrontmatterSplit` whose `frontmatter` is non-nil iff the
    ///   source started with a well-formed block.
    /// - Throws: `FrontmatterError.unterminated` if `+++` opens the file but
    ///   never closes; `FrontmatterError.parseError` if the inner TOML is
    ///   syntactically invalid.
    public static func split(_ source: String) throws -> FrontmatterSplit {
        // The opener MUST be the very first line. Anything else (leading blank
        // line, BOM, leading whitespace) means "no frontmatter, return as is".
        guard source.hasPrefix("+++\n") else {
            return FrontmatterSplit(frontmatter: nil, body: source)
        }

        // Skip past the opening "+++\n" (4 bytes) and search for the closing
        // delimiter line. The closing line is "+++" preceded by a newline, and
        // followed by either a newline or end-of-string.
        let openerLength = 4
        let afterOpener = source.index(source.startIndex, offsetBy: openerLength)

        // We need to find the closing "\n+++" line. Walk lines until we hit a
        // line whose contents are exactly "+++".
        var bodyLines: [Substring] = []
        var closingFound = false
        var remainder = source[afterOpener...]

        while !remainder.isEmpty {
            // Find the end of the current line.
            if let newlineRange = remainder.range(of: "\n") {
                let line = remainder[remainder.startIndex..<newlineRange.lowerBound]
                if line == "+++" {
                    closingFound = true
                    // Advance past the newline so the body starts cleanly.
                    remainder = remainder[newlineRange.upperBound...]
                    break
                }
                bodyLines.append(line)
                remainder = remainder[newlineRange.upperBound...]
            } else {
                // No trailing newline. If the final line itself is "+++" we
                // accept it (EOF terminates the block).
                if remainder == "+++" {
                    closingFound = true
                    remainder = remainder[remainder.endIndex...]
                    break
                }
                bodyLines.append(remainder)
                remainder = remainder[remainder.endIndex...]
            }
        }

        guard closingFound else {
            throw FrontmatterError.unterminated
        }

        let tomlBody = bodyLines.joined(separator: "\n")
        let frontmatter = try parseTOML(tomlBody)
        let body = String(remainder)

        return FrontmatterSplit(frontmatter: frontmatter, body: body)
    }

    // MARK: - Private

    /// Parses the inner TOML text into a `Frontmatter` value. We hand-roll the
    /// field extraction (rather than using `Decodable`) because TOMLKit does
    /// not bridge TOML date/datetime values to `Foundation.Date` automatically.
    private static func parseTOML(_ source: String) throws -> Frontmatter {
        let table: TOMLTable
        do {
            table = try TOMLTable(string: source)
        } catch let error as TOMLParseError {
            throw FrontmatterError.parseError("\(error.description) (\(error.source.debugDescription))")
        } catch {
            throw FrontmatterError.parseError(error.localizedDescription)
        }

        var frontmatter = Frontmatter()

        frontmatter.title = table["title"]?.string
        frontmatter.slug = table["slug"]?.string
        frontmatter.draft = table["draft"]?.bool

        if let dateValue = table["date"] {
            frontmatter.date = try foundationDate(from: dateValue)
        }

        if let tagsValue = table["tags"], let array = tagsValue.array {
            // Each tag must be a string. Anything else is a config/data bug
            // worth surfacing — but we accept silently-empty arrays.
            var tags: [String] = []
            for element in array {
                guard let s = element.string else {
                    throw FrontmatterError.parseError("tags entries must be strings")
                }
                tags.append(s)
            }
            frontmatter.tags = tags
        }

        return frontmatter
    }

    /// Bridges TOMLKit's date/datetime/string representations to `Date`. We
    /// accept three shapes:
    /// - A TOML offset date-time (most precise) — use `TOMLDateTime.fDate`.
    /// - A TOML local date — convert via `TOMLDate.date`.
    /// - A string — try ISO 8601 with and without fractional seconds, then
    ///   `yyyy-MM-dd`.
    private static func foundationDate(from value: TOMLValueConvertible) throws -> Date {
        if let dateTime = value.dateTime {
            // TOMLKit's `fDate` uses `Calendar.current` and ignores the TOML
            // offset, which silently corrupts UTC literals on machines outside
            // UTC. We rebuild the Date ourselves from the typed components,
            // honouring the offset (or treating the value as UTC if omitted —
            // an offset-less datetime is a "local datetime" in TOML, but in
            // the context of a blog post date there's no useful local-time
            // semantics to preserve).
            var components = DateComponents()
            components.year = dateTime.date.year
            components.month = dateTime.date.month
            components.day = dateTime.date.day
            components.hour = dateTime.time.hour
            components.minute = dateTime.time.minute
            components.second = dateTime.time.second
            components.nanosecond = dateTime.time.nanoSecond
            // Offset is in minutes from UTC.
            let offsetMinutes = dateTime.offset?.offset ?? 0
            components.timeZone = TimeZone(secondsFromGMT: offsetMinutes * 60)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            if let date = calendar.date(from: components) {
                return date
            }
            throw FrontmatterError.parseError("Could not convert TOML date-time to Date")
        }
        if let date = value.date {
            if let foundationDate = date.date {
                return foundationDate
            }
            throw FrontmatterError.parseError("Could not convert TOML date to Date")
        }
        if let raw = value.string {
            if let date = parseISO8601(raw) {
                return date
            }
            throw FrontmatterError.parseError("Date string is not ISO 8601: \(raw)")
        }
        throw FrontmatterError.parseError("Unsupported date value type")
    }

    /// Try a few common ISO 8601 shapes. We deliberately keep this small —
    /// authors who need more exotic formats can switch to a TOML date literal.
    private static func parseISO8601(_ raw: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) { return date }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: raw) { return date }

        let dateOnly = DateFormatter()
        dateOnly.locale = Locale(identifier: "en_US_POSIX")
        dateOnly.timeZone = TimeZone(secondsFromGMT: 0)
        dateOnly.dateFormat = "yyyy-MM-dd"
        return dateOnly.date(from: raw)
    }
}
