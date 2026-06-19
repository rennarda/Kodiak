import ArgumentParser
import Kodiak
import Foundation

/// `kodiak list` — print a table of the posts (and drafts) the next build
/// would consider, without writing any artifacts. Useful for sanity-checking
/// the `#blog` tag set, slug derivation, and draft detection.
///
/// Output columns (fixed width except the last):
/// - `SLUG`  — 25 characters, left-aligned.
/// - `DATE`  — 10 characters (`yyyy-MM-dd`).
/// - `DRAFT` — 5 characters (`yes` / `no`).
/// - `TITLE` — fills the remaining width.
///
/// Posts and drafts are merged and sorted by date descending, so the most
/// recent activity sits at the top regardless of draft status.
struct ListCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List posts that would be built."
    )

    @Option(name: .customLong("config"), help: "Path to a TOML file. When omitted, configuration is loaded from the Bear note tagged with --config-tag.")
    var configPath: String?

    @Option(name: .customLong("config-tag"), help: "Bear sub-tag identifying the configuration note (default: \(Config.defaults.configTag)).")
    var configTagOverride: String?

    @Option(name: .customLong("source-tag"), help: "Source tag (overrides config).")
    var sourceTagOverride: String?

    @Flag(name: .customLong("include-drafts"), help: "Reserved; this command always lists drafts.")
    var includeDrafts: Bool = false

    func run() async throws {
        do {
            try await runListing()
        } catch {
            writeStandardError(formattedError(error))
            throw kodiakExitCode(for: error)
        }
    }

    private func runListing() async throws {
        let store = BearCLIStore()
        var config: Config
        if let configPath, !configPath.isEmpty {
            config = try Config.load(from: URL(fileURLWithPath: configPath))
        } else {
            let tag = configTagOverride ?? Config.defaults.configTag
            config = try await Config.loadFromBear(store: store, tag: tag)
        }
        if let sourceTagOverride {
            config.sourceTag = sourceTagOverride
        }

        // `list` always exposes drafts so the user can see what would be
        // skipped on a plain `build`. `--include-drafts` is accepted for
        // consistency with `build` but has no additional effect here.
        let index = try await PostIndexBuilder.build(
            from: store,
            config: config,
            includeDrafts: true
        )

        let header = padRow(slug: "SLUG", date: "DATE", draft: "DRAFT", title: "TITLE")
        print(header)

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(identifier: "UTC")

        // Merge posts and drafts and re-sort. `index.posts` already contains
        // drafts when `includeDrafts: true`, but we also have `index.drafts`
        // separately. Use a Set keyed by id to avoid double-listing.
        var seen = Set<String>()
        var merged: [Post] = []
        for post in index.posts + index.drafts where !seen.contains(post.id) {
            seen.insert(post.id)
            merged.append(post)
        }
        merged.sort { $0.date > $1.date }

        for post in merged {
            let row = padRow(
                slug: post.slug,
                date: dateFormatter.string(from: post.date),
                draft: post.isDraft ? "yes" : "no",
                title: post.title
            )
            print(row)
        }
    }

    /// Pad each column to its fixed width. We pad on the Swift `String`
    /// because `String(format: "%-25s", ...)` truncates on character count
    /// not display width, but more importantly Swift's printf integration
    /// stops at the first NUL byte and can misbehave with non-ASCII inputs;
    /// hand-rolling the padding keeps Unicode titles intact.
    private func padRow(slug: String, date: String, draft: String, title: String) -> String {
        "\(pad(slug, width: 25))  \(pad(date, width: 10))  \(pad(draft, width: 5))  \(title)"
    }

    private func pad(_ value: String, width: Int) -> String {
        if value.count >= width { return value }
        return value + String(repeating: " ", count: width - value.count)
    }
}
