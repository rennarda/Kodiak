import AppKit
import Kodiak
import Foundation
import Observation
import OSLog
import UserNotifications

/// The brain of the menu-bar app.
///
/// Single responsibility: drive the Kodiak watch loop and expose state to
/// the SwiftUI views. Owns the `WatchSession` actor, schedules a `tick()`
/// every `pollInterval` seconds, ring-buffers error history, and posts
/// macOS notifications when a failure streak begins or ends.
///
/// Lifecycle on app launch is handled by `bootstrap()`: resolve the output
/// bookmark, kick off the initial full build, seed the session, and start
/// the tick loop. Pause, resume, manual rebuild, and folder change all go
/// through the same entry points the UI uses (`pause`, `start`,
/// `chooseOutputFolder`).
@MainActor
@Observable
final class AppController {
    enum Status: Equatable {
        case unconfigured
        case starting
        case watching(postCount: Int, lastTickAt: Date)
        case error(message: String)
        case paused
    }

    // MARK: - Observable state

    private(set) var status: Status = .unconfigured
    private(set) var errorHistory: [ErrorRecord] = []
    private(set) var lastRenderedOutputPath: String?
    private(set) var setupStatus: SetupStatus = .checking

    /// True while a `wrangler pages deploy` is in flight. The UI uses this
    /// to disable the "Publish" menu item so the user can't queue up
    /// multiple deploys against the same project.
    private(set) var isPublishing = false

    /// Set when a publish was requested while another was already running.
    /// On completion the controller checks this flag and fires exactly one
    /// follow-up deploy so a burst of save events collapses into a single
    /// catch-up publish rather than a deploy per save.
    private var publishPending = false

    /// Public URL the last successful publish landed at. Surfaces in the
    /// menu so the user can confirm the deploy went through and click to
    /// open the live site. `nil` until the first successful publish per
    /// session — we deliberately don't persist this, as Cloudflare prints
    /// the URL on every deploy and we want it to feel fresh.
    private(set) var lastPublishedURL: URL?

    // MARK: - Collaborators

    private let settings: AppSettings
    private let pollInterval: TimeInterval
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Kodiak", category: "AppController")
    private let notificationCenter = UNUserNotificationCenter.current()

    // MARK: - Private state

    private var pollTask: Task<Void, Never>?
    private var session: WatchSession?
    private var accessedURL: URL?
    private var lastTickFailed = false

    /// Capacity of the error ring buffer. New entries push the oldest out.
    static let errorHistoryCapacity = 20

    init(settings: AppSettings, pollInterval: TimeInterval = 60) {
        self.settings = settings
        self.pollInterval = pollInterval
    }

    // MARK: - Lifecycle

    /// Called once when the app launches. Decides whether to auto-start the
    /// watch loop based on whether the output folder is configured.
    func bootstrap() async {
        await requestNotificationAuthorizationIfNeeded()
        await refreshSetupStatus()

        guard let url = settings.resolveOutputDirectory() else {
            status = .unconfigured
            return
        }
        accessedURL = url
        lastRenderedOutputPath = url.path(percentEncoded: false)
        await refreshSetupStatus()

        if settings.isPaused {
            status = .paused
            return
        }
        await start(outputURL: url)
    }

    /// Tear-down at app shutdown. Stops the tick loop and releases the
    /// security-scoped bookmark.
    func shutdown() {
        pollTask?.cancel()
        pollTask = nil
        if let accessed = accessedURL {
            accessed.stopAccessingSecurityScopedResource()
            accessedURL = nil
        }
    }

    // MARK: - User actions

    /// Toggle pause. Pausing cancels the tick loop; un-pausing restarts it
    /// against the currently-resolved output folder (no re-prompt).
    func pause(_ on: Bool) {
        settings.isPaused = on
        if on {
            pollTask?.cancel()
            pollTask = nil
            status = .paused
            return
        }
        guard let url = accessedURL else {
            // Pause-off without an accessible folder shouldn't normally
            // happen, but if it does, surface the unconfigured state so the
            // UI prompts the user.
            markOutputFolderUnavailable()
            Task { await refreshSetupStatus() }
            return
        }
        Task { await start(outputURL: url) }
    }

    /// Present the folder picker, persist a new bookmark, and (re)start the
    /// watch loop pointed at the chosen folder.
    func chooseOutputFolder() async {
        // Stop the current loop and release the old bookmark before
        // swapping.
        pollTask?.cancel()
        pollTask = nil
        if let accessed = accessedURL {
            accessed.stopAccessingSecurityScopedResource()
            accessedURL = nil
        }

        guard let url = settings.presentFolderPicker() else {
            // User cancelled — re-resolve the previous bookmark so we keep
            // running. If they had nothing configured, status stays
            // unconfigured.
            if let recovered = settings.resolveOutputDirectory() {
                accessedURL = recovered
                if !settings.isPaused {
                    await start(outputURL: recovered)
                }
            } else {
                markOutputFolderUnavailable()
                await refreshSetupStatus()
            }
            return
        }

        accessedURL = url
        lastRenderedOutputPath = url.path(percentEncoded: false)
        await refreshSetupStatus()

        if settings.isPaused {
            status = .paused
            return
        }
        await start(outputURL: url)
    }

    /// Publish the current output folder to Cloudflare Pages via the
    /// `wrangler` CLI. No-op when the project name isn't set or the output
    /// folder hasn't been configured. Concurrent invocations are ignored.
    ///
    /// We invoke wrangler through `/bin/zsh -lc` so the user's shell PATH
    /// and any wrangler auth (which lives under the standard config
    /// directory) are picked up the same way they would be from Terminal.
    /// The app target isn't sandboxed, so this works without entitlements.
    func publish() async {
        // If a deploy is already running, just remember we want another
        // one once it lands. The follow-up runs from inside this same
        // method below; this branch returns immediately so the caller
        // doesn't await an indefinite chain of deploys.
        guard !isPublishing else {
            publishPending = true
            return
        }
        guard let projectName = SetupCommands.validatedPagesProjectName(
            settings.cloudflarePagesProject
        ) else {
            recordError(
                summary: "Can't publish — invalid Cloudflare project name",
                detail: """
                Open Setup... and enter a valid Cloudflare Pages project name.
                \(SetupCommands.pagesProjectValidationMessage)
                """,
                affectsStatus: false
            )
            return
        }
        guard let outputURL = accessedURL else {
            recordError(
                summary: "Can't publish — no output folder configured",
                detail: "Open Setup... and choose an output folder.",
                affectsStatus: false
            )
            return
        }

        isPublishing = true
        let outcome = await runWrangler(
            outputPath: outputURL.path(percentEncoded: false),
            projectName: projectName
        )
        isPublishing = false
        switch outcome {
        case .success(let url):
            lastPublishedURL = url
            postNotification(
                title: "Kodiak published",
                body: url?.absoluteString ?? "Deploy succeeded."
            )
            logger.info("Publish OK — \(url?.absoluteString ?? "<no url>", privacy: .public)")
        case .failure(let detail):
            recordError(
                summary: "Publish failed",
                detail: detail,
                affectsStatus: false
            )
        }

        // Coalesced re-run: at most one deploy carries the changes that
        // arrived while we were busy. If THAT deploy is still running
        // when more changes land, the flag flips back on and we loop.
        if publishPending {
            publishPending = false
            await publish()
        }
    }

    /// Trigger a publish in the background when the auto-publish setting is
    /// on, a project name is configured, and the build actually produced
    /// content. Called from the watch-loop tick and after the initial full
    /// build. Safe to call when any of those conditions are false — it
    /// simply returns.
    private func autoPublishIfNeeded(producedArtifacts: Bool) {
        guard producedArtifacts else { return }
        guard settings.autoPublishOnBuild else { return }
        guard SetupCommands.validatedPagesProjectName(settings.cloudflarePagesProject) != nil else {
            return
        }
        Task { await publish() }
    }

    /// Force a single immediate tick. Used by a future "Build now" menu item;
    /// currently exposed for completeness and used by tests.
    func runOnce() async {
        guard let session else { return }
        await runTick(session: session)
    }

    /// Force a full rebuild of the site against the currently-configured
    /// output folder. Re-reads the configuration note (so a config edit is
    /// picked up without restarting the app), tears down the current watch
    /// loop, and starts fresh — same code path as the initial build.
    ///
    /// No-op when no output folder is configured. Safe to call repeatedly:
    /// `start(outputURL:)` cancels the previous tick task before creating
    /// a new one.
    func rebuildNow() async {
        guard let url = accessedURL else {
            markOutputFolderUnavailable()
            await refreshSetupStatus()
            return
        }
        await start(outputURL: url)
    }

    private func markOutputFolderUnavailable() {
        accessedURL = nil
        lastRenderedOutputPath = nil
        status = .unconfigured
    }

    func refreshSetupStatus() async {
        let checker = SetupChecker(configurationCheck: { [weak self] in
            guard let self else {
                return .unknown("Kodiak is still starting")
            }
            return await self.checkConfigurationAvailable()
        })
        setupStatus = await checker.check(
            SetupInputs(
                outputFolderPath: accessedURL?.path(percentEncoded: false),
                cloudflarePagesProject: settings.cloudflarePagesProject
            )
        )
    }

    private func checkConfigurationAvailable() async -> SetupItemState {
        let store = BearCLIStore()
        do {
            _ = try await Config.loadFromBear(store: store)
            return .complete("Configuration loaded")
        } catch {
            return .missing("Create a #blog/configuration note")
        }
    }

    var setupIsComplete: Bool {
        setupStatus.isComplete
    }

    // MARK: - Internal: start + tick loop

    private func start(outputURL: URL) async {
        // Tear down any in-flight tick loop before starting a fresh one;
        // otherwise a rebuild would leak the previous polling task and
        // we'd end up with two concurrent watchers on the same session.
        pollTask?.cancel()
        pollTask = nil

        status = .starting

        let store = BearCLIStore()
        let config: Config
        do {
            var loaded = try await Config.loadFromBear(store: store)
            loaded.outputDirectory = outputURL
            config = loaded
        } catch {
            recordError(
                summary: "Couldn't load configuration",
                detail: String(describing: error)
            )
            return
        }

        // Run the initial full build. Any failure surfaces as a regular
        // error record; the watch loop doesn't start in that case.
        let index: PostIndex
        let summaries: [BearNoteSummary]
        let initialArtifacts: [SiteArtifact]
        do {
            index = try await PostIndexBuilder.build(from: store, config: config)
            let renderer = Renderer(
                slugByTitle: index.slugByTitle,
                sourceTag: config.sourceTag
            )
            let builder = SiteBuilder(config: config, renderer: renderer, store: store)
            initialArtifacts = try await builder.build(index: index)
            let publisher = FileSystemPublisher(rootDirectory: outputURL)
            try await publisher.publish(initialArtifacts)
            summaries = try await store.listSummaries(tag: config.sourceTag)
        } catch {
            recordError(
                summary: "Initial build failed",
                detail: String(describing: error)
            )
            return
        }

        // Seed the session with what we just published, then enter the
        // periodic-tick loop.
        let publisher = FileSystemPublisher(rootDirectory: outputURL)
        let newSession = WatchSession(
            config: config,
            store: store,
            publisher: publisher
        )
        await newSession.seed(with: index, summaries: summaries)
        session = newSession
        lastTickFailed = false
        status = .watching(postCount: index.posts.count, lastTickAt: Date())
        logger.info("Initial build wrote \(initialArtifacts.count, privacy: .public) artifacts; entering watch loop.")
        autoPublishIfNeeded(producedArtifacts: !initialArtifacts.isEmpty)

        pollTask = Task { [pollInterval, weak self] in
            let nanos = UInt64(max(1, pollInterval) * 1_000_000_000)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: nanos)
                } catch {
                    return
                }
                guard let self else { return }
                await self.tickIfRunning()
            }
        }
    }

    private func tickIfRunning() async {
        guard let session else { return }
        await runTick(session: session)
    }

    private func runTick(session: WatchSession) async {
        do {
            let tick = try await session.tick()
            status = .watching(postCount: tick.totalPostCount, lastTickAt: Date())

            if lastTickFailed {
                lastTickFailed = false
                postNotification(
                    title: "Kodiak recovered",
                    body: tick.updatedPosts.isEmpty
                        ? "Polling resumed normally."
                        : "Updated \(tick.updatedPosts.count) post(s)."
                )
            }
            logger.info("Tick OK — \(tick.updatedPosts.count, privacy: .public) updated, \(tick.totalPostCount, privacy: .public) total.")
            autoPublishIfNeeded(producedArtifacts: !tick.artifacts.isEmpty)
        } catch {
            recordError(
                summary: "Poll failed",
                detail: String(describing: error),
                postNotificationIfFirstOfStreak: true
            )
        }
    }

    // MARK: - Cloudflare publish

    private enum PublishOutcome {
        case success(URL?)
        case failure(detail: String)
    }

    /// Spawn `wrangler pages deploy` and translate its exit + stdout into a
    /// PublishOutcome. The deploy URL Cloudflare prints (e.g.
    /// `https://<hash>.<project>.pages.dev`) is extracted from stdout so we
    /// can surface it in the UI.
    ///
    /// Wrangler insists on a writable current-working-directory because it
    /// stores deploy metadata under `.wrangler/cache`. An app spawned by
    /// launchd starts with `cwd=/`, which it can't write to — hence the
    /// dedicated cache dir under `~/Library/Caches`.
    private func runWrangler(outputPath: String, projectName: String) async -> PublishOutcome {
        let workingDirectory: URL
        do {
            workingDirectory = try Self.ensureWranglerWorkingDirectory()
        } catch {
            return .failure(detail: "Couldn't create wrangler working directory: \(error.localizedDescription)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.currentDirectoryURL = workingDirectory
        // `-l` makes zsh a login shell so it reads `.zprofile` (where
        // Homebrew's PATH export lives), `-c` runs the deploy. The path and
        // project name are quoted with single quotes inside the command, and
        // any embedded single quote is escaped — Cloudflare project names
        // can't contain quotes, but the output path is user-supplied so we
        // play safe.
        let safeOutputPath = outputPath.replacingOccurrences(of: "'", with: "'\\''")
        let safeProjectName = projectName.replacingOccurrences(of: "'", with: "'\\''")
        process.arguments = [
            "-lc",
            "wrangler pages deploy '\(safeOutputPath)' --project-name='\(safeProjectName)'",
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        return await withCheckedContinuation { continuation in
            // `Process.terminationHandler` fires on a background queue.
            // Capture every relevant value first, then resume so we don't
            // touch `self` from off-main without isolation hops.
            process.terminationHandler = { proc in
                let stdoutData = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
                let stderrData = (try? stderr.fileHandleForReading.readToEnd()) ?? Data()
                let stdoutText = String(decoding: stdoutData, as: UTF8.self)
                let stderrText = String(decoding: stderrData, as: UTF8.self)
                if proc.terminationStatus == 0 {
                    continuation.resume(returning: .success(Self.extractDeployURL(from: stdoutText)))
                } else {
                    // wrangler tends to write actual errors to stdout; merge
                    // both streams so the user sees whatever it printed.
                    let joined = [stderrText, stdoutText]
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                        .joined(separator: "\n")
                    let detail = joined.isEmpty
                        ? "wrangler exited with status \(proc.terminationStatus)."
                        : "wrangler exited with status \(proc.terminationStatus):\n\(joined)"
                    continuation.resume(returning: .failure(detail: detail))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(returning: .failure(detail: "Couldn't launch wrangler: \(error.localizedDescription). Open Setup... and copy the Wrangler install/login commands."))
            }
        }
    }

    /// Create (if needed) and return a per-app cache directory that
    /// wrangler can write its `.wrangler/cache` into. We use the standard
    /// Library/Caches/<bundle-id> path so the contents are eligible for
    /// cleanup by macOS if the system reclaims caches.
    private nonisolated static func ensureWranglerWorkingDirectory() throws -> URL {
        let fileManager = FileManager.default
        let caches = try fileManager.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = caches
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Kodiak", isDirectory: true)
            .appendingPathComponent("wrangler", isDirectory: true)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    /// Pull the first `https://*.pages.dev` URL out of wrangler's output.
    /// Wrangler prints a few of these (deploy preview, alias) — the very
    /// first one is the canonical deploy URL. `nonisolated` because the
    /// caller is the Process termination handler running off the main
    /// actor; this is pure string parsing so isolation buys us nothing.
    private nonisolated static func extractDeployURL(from text: String) -> URL? {
        for line in text.split(separator: "\n") {
            for token in line.split(separator: " ") {
                let candidate = token.trimmingCharacters(in: CharacterSet(charactersIn: "\u{1b}[]m\"',.:;"))
                if candidate.hasPrefix("https://"), candidate.contains(".pages.dev"),
                   let url = URL(string: candidate) {
                    return url
                }
            }
        }
        return nil
    }

    // MARK: - Error handling

    /// Record an error in the history ring buffer, log it, and post a
    /// notification if appropriate.
    ///
    /// - Parameter affectsStatus: when true, the controller's `status`
    ///   flips to `.error(...)` and the failure streak machinery
    ///   (`lastTickFailed`) is tripped. Use this for build/tick failures
    ///   that genuinely mean the watch loop is broken.
    ///   For side-channel failures (publish or config), pass
    ///   false — the watch status line shouldn't lie that the build
    ///   broke when the only thing that failed was an out-of-band deploy.
    private func recordError(
        summary: String,
        detail: String,
        postNotificationIfFirstOfStreak: Bool = true,
        affectsStatus: Bool = true
    ) {
        let record = ErrorRecord(summary: summary, detail: detail)
        errorHistory.insert(record, at: 0)
        if errorHistory.count > Self.errorHistoryCapacity {
            errorHistory.removeLast(errorHistory.count - Self.errorHistoryCapacity)
        }
        if affectsStatus {
            status = .error(message: summary)
        }
        logger.error("\(summary, privacy: .public): \(detail, privacy: .public)")

        if postNotificationIfFirstOfStreak && !lastTickFailed {
            postNotification(title: "Kodiak: \(summary)", body: detail)
        }
        if affectsStatus {
            lastTickFailed = true
        }
    }

    // MARK: - Notifications

    private func requestNotificationAuthorizationIfNeeded() async {
        do {
            _ = try await notificationCenter.requestAuthorization(options: [.alert, .sound])
        } catch {
            // Authorization can be denied silently; in that case we just
            // never post notifications. The Errors submenu is still
            // available.
            logger.notice("Notification authorization unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    private func postNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        notificationCenter.add(request) { [logger] error in
            if let error {
                logger.notice("Failed to post notification: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
