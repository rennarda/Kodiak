import ArgumentParser
import Kodiak
import Foundation

/// `kodiak build` — read configuration, query Bear, render every post, and
/// write the resulting static site to disk.
///
/// Exit codes are governed by the spec:
/// - `0`  — build succeeded.
/// - `1`  — any non-config build error (Bear unavailable, slug collision,
///          render failure, publish failure).
/// - `2`  — configuration error (missing file, parse failure, missing
///          required field).
/// - `64` — usage error (handled by `ArgumentParser` itself when argv is
///          malformed).
struct BuildCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build",
        abstract: "Build the static site."
    )

    @Option(name: .customLong("config"), help: "Path to a TOML file. When omitted, configuration is loaded from the Bear note tagged with --config-tag.")
    var configPath: String?

    @Option(name: .customLong("config-tag"), help: "Bear sub-tag identifying the configuration note (default: \(Config.defaults.configTag)).")
    var configTagOverride: String?

    @Option(name: .customLong("output"), help: "Output directory (overrides config).")
    var outputOverride: String?

    @Option(name: .customLong("source-tag"), help: "Source tag (overrides config).")
    var sourceTagOverride: String?

    @Flag(name: .customLong("include-drafts"), help: "Include drafts in the rendered site.")
    var includeDrafts: Bool = false

    @Flag(name: .customLong("verbose"), help: "Verbose progress logging.")
    var verbose: Bool = false

    @Flag(name: .customLong("watch"), help: "After the initial build, poll Bear for changes and incrementally update the site. Ctrl-C to stop.")
    var watch: Bool = false

    @Option(name: .customLong("poll-interval"), help: "Seconds between watch polls (default 60).")
    var pollInterval: Double = 60

    func run() async throws {
        do {
            try await runPipeline()
        } catch {
            writeStandardError(formattedError(error))
            throw kodiakExitCode(for: error)
        }
    }

    /// The whole pipeline, untouched by error formatting concerns. The
    /// wrapper in `run()` translates any thrown error into the right exit
    /// code; we keep the pipeline itself plain `throws` so each step's error
    /// type propagates with full fidelity for the mapper to inspect.
    private func runPipeline() async throws {
        let store = BearCLIStore()
        var config = try await loadConfig(store: store)
        if let outputOverride {
            config.outputDirectory = URL(fileURLWithPath: outputOverride)
        }
        if let sourceTagOverride {
            config.sourceTag = sourceTagOverride
        }

        let index = try await PostIndexBuilder.build(
            from: store,
            config: config,
            includeDrafts: includeDrafts
        )
        if verbose {
            print("Found \(index.posts.count) posts, \(index.drafts.count) drafts.")
        }

        let renderer = Renderer(slugByTitle: index.slugByTitle, sourceTag: config.sourceTag)
        let builder = SiteBuilder(config: config, renderer: renderer, store: store)
        let artifacts = try await builder.build(index: index)
        if verbose {
            print("Built \(artifacts.count) artifacts.")
        }

        let publisher = FileSystemPublisher(rootDirectory: config.outputDirectory)
        try await publisher.publish(artifacts)
        if verbose {
            print("Wrote site to \(config.outputDirectory.path).")
        }

        if watch {
            try await runWatchLoop(
                config: config,
                store: store,
                publisher: publisher,
                initialIndex: index
            )
        }
    }

    /// Drives `WatchSession.tick()` on a fixed interval until the process is
    /// killed. Errors are caught per-tick and logged so a transient Bear/CLI
    /// failure doesn't take down the watcher.
    private func runWatchLoop(
        config: Config,
        store: BearStoreProtocol,
        publisher: any Publisher,
        initialIndex: PostIndex
    ) async throws {
        // Force line-buffered stdout for the watch loop. Swift's default
        // stdio is block-buffered when stdout isn't a TTY, which makes
        // `kodiak build --watch | tee log.txt` look frozen.
        setlinebuf(stdout)

        let session = WatchSession(
            config: config,
            store: store,
            publisher: publisher,
            includeDrafts: includeDrafts
        )
        // Seed with the state we just published so the first tick's
        // watermark matches what's on disk.
        let initialSummaries = try await store.listSummaries(tag: config.sourceTag)
        await session.seed(with: initialIndex, summaries: initialSummaries)

        let intervalNanos = UInt64(max(1, pollInterval) * 1_000_000_000)
        print("Watching for changes every \(Int(pollInterval))s (Ctrl-C to stop).")

        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: intervalNanos)
            } catch {
                // Cancellation throws CancellationError — exit cleanly.
                return
            }

            do {
                let tick = try await session.tick()
                if tick.updatedPosts.isEmpty {
                    if verbose {
                        print("[\(timestamp())] No changes.")
                    }
                } else {
                    let slugs = tick.updatedPosts.map(\.slug).joined(separator: ", ")
                    print("[\(timestamp())] Updated \(tick.updatedPosts.count) post(s): \(slugs)")
                }
            } catch {
                writeStandardError("[\(timestamp())] Poll failed: \(formattedError(error))")
                // Swallow and try again on the next tick.
            }
        }
    }

    /// Decide where to load the configuration from.
    ///
    /// - If `--config <path>` is supplied, read the TOML from that file.
    /// - Otherwise, ask Bear for the note tagged with `--config-tag`
    ///   (default `blog/configuration`) and parse its body.
    private func loadConfig(store: BearStoreProtocol) async throws -> Config {
        if let configPath, !configPath.isEmpty {
            return try Config.load(from: URL(fileURLWithPath: configPath))
        }
        let tag = configTagOverride ?? Config.defaults.configTag
        return try await Config.loadFromBear(store: store, tag: tag)
    }

    private func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
