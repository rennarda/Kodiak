import AppKit
import Foundation
import Observation

/// Persistent app state. Backed by `UserDefaults`.
///
/// - `outputBookmarkData` — security-scoped bookmark for the chosen output
///   folder.
/// - `isPaused` — sticky pause toggle from the menu.
/// - `lastSuccessfulOutputPath` — display-only, human-readable output path.
/// - `cloudflarePagesProject` — Cloudflare Pages project name.
/// - `autoPublishOnBuild` — opt-in publish after successful builds.
@MainActor
@Observable
final class AppSettings {
    var outputBookmarkData: Data? {
        didSet { defaults.set(outputBookmarkData, forKey: Keys.outputBookmarkData) }
    }
    var isPaused: Bool {
        didSet { defaults.set(isPaused, forKey: Keys.isPaused) }
    }
    var lastSuccessfulOutputPath: String? {
        didSet { defaults.set(lastSuccessfulOutputPath, forKey: Keys.lastSuccessfulOutputPath) }
    }

    /// Cloudflare Pages project name used by the "Publish" menu item. When
    /// empty, Publish is disabled — the user hasn't set up the deploy target
    /// yet. The project itself must be created out-of-band via
    /// `wrangler pages project create <name>`; this is just the handle the
    /// app passes to `wrangler pages deploy --project-name=<name>`.
    var cloudflarePagesProject: String {
        didSet { defaults.set(cloudflarePagesProject, forKey: Keys.cloudflarePagesProject) }
    }

    /// When true, AppController fires a wrangler deploy automatically after
    /// every successful build that produced artifacts. Default off — auto-
    /// publish is convenient for someone with a private blog but spooky for
    /// a fresh user who didn't expect every save in Bear to go live.
    var autoPublishOnBuild: Bool {
        didSet { defaults.set(autoPublishOnBuild, forKey: Keys.autoPublishOnBuild) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.outputBookmarkData = defaults.data(forKey: Keys.outputBookmarkData)
        self.isPaused = defaults.bool(forKey: Keys.isPaused)
        self.lastSuccessfulOutputPath = defaults.string(forKey: Keys.lastSuccessfulOutputPath)
        self.cloudflarePagesProject = defaults.string(forKey: Keys.cloudflarePagesProject) ?? ""
        self.autoPublishOnBuild = defaults.bool(forKey: Keys.autoPublishOnBuild)
    }

    /// Resolve the stored bookmark to a URL we can read/write. The caller is
    /// expected to balance the `startAccessingSecurityScopedResource()` here
    /// with a matching `stopAccessingSecurityScopedResource()` at the end of
    /// the URL's useful life (typically when the app stops or the user
    /// re-chooses a folder).
    ///
    /// If the bookmark is stale (folder moved or renamed), we attempt to
    /// regenerate it from the resolved URL so the next launch finds the new
    /// location.
    func resolveOutputDirectory() -> URL? {
        guard let data = outputBookmarkData else { return nil }
        var isStale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            // Bookmark unusable (e.g. folder deleted). Drop it so the user is
            // prompted to choose again.
            outputBookmarkData = nil
            lastSuccessfulOutputPath = nil
            return nil
        }
        guard url.startAccessingSecurityScopedResource() else {
            outputBookmarkData = nil
            lastSuccessfulOutputPath = nil
            return nil
        }
        if isStale {
            // Refresh the bookmark from the (still-usable) URL so we don't
            // hit this branch every launch.
            if let refreshed = try? url.bookmarkData(options: [.withSecurityScope]) {
                outputBookmarkData = refreshed
            }
        }
        lastSuccessfulOutputPath = url.path(percentEncoded: false)
        return url
    }

    /// Present an `NSOpenPanel` for the user to pick a folder. On success,
    /// store a new security-scoped bookmark and return the URL with its
    /// security-scoped access already started. Returns nil if the user
    /// cancelled.
    func presentFolderPicker() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the output folder where Kodiak will write the generated site."

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let data = try? url.bookmarkData(options: [.withSecurityScope]) else {
            return nil
        }
        outputBookmarkData = data
        // The URL returned from NSOpenPanel is already security-scoped for
        // the lifetime of the panel session — start a fresh scope so the
        // caller's stop/start contract works the same as in
        // `resolveOutputDirectory`.
        guard url.startAccessingSecurityScopedResource() else { return nil }
        lastSuccessfulOutputPath = url.path(percentEncoded: false)
        return url
    }

    private enum Keys {
        static let outputBookmarkData = "outputBookmarkData"
        static let isPaused = "isPaused"
        static let lastSuccessfulOutputPath = "lastSuccessfulOutputPath"
        static let cloudflarePagesProject = "cloudflarePagesProject"
        static let autoPublishOnBuild = "autoPublishOnBuild"
    }
}
