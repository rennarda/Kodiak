import Foundation

/// What a single `WatchSession.tick()` produced.
public struct WatchTick: Sendable, Equatable {
    /// Posts that were re-parsed and re-rendered this tick. Empty when the
    /// poll found nothing newer than the watermark.
    public let updatedPosts: [Post]
    /// Artifacts written to the publisher this tick. Empty when there were no
    /// updated posts.
    public let artifacts: [SiteArtifact]
    /// The watermark after this tick. Stable across no-op ticks.
    public let watermark: Date?
    /// Total number of posts the session is currently tracking after this
    /// tick (i.e. the number of `<entry>`-shaped items the site index would
    /// contain). Useful for status displays that want a running count.
    public let totalPostCount: Int

    public init(
        updatedPosts: [Post],
        artifacts: [SiteArtifact],
        watermark: Date?,
        totalPostCount: Int
    ) {
        self.updatedPosts = updatedPosts
        self.artifacts = artifacts
        self.watermark = watermark
        self.totalPostCount = totalPostCount
    }
}

/// Long-running session that polls a `BearStoreProtocol` for changed notes
/// and incrementally republishes them.
///
/// Designed to be created once after the initial full build and driven by the
/// CLI on a fixed interval. The session keeps every published post in memory
/// keyed by id, so each tick can:
///
///   1. Pull a lightweight summary list (`listSummaries`) and filter to
///      summaries newer than the watermark.
///   2. Fetch the full content of each changed note (`note(id:)`).
///   3. Re-derive the `Post`, update the in-memory map.
///   4. Re-build the site artifacts and emit only the changed post HTMLs,
///      the changed posts' attachments, and the regenerated index page.
///
/// The stylesheet and optional site image are emitted on the first tick after
/// construction (in case the seeded directory is missing them) but are
/// otherwise skipped.
///
/// **Out of scope (documented):** a note that loses the source tag won't
/// appear in `listSummaries` and won't trigger a tick — its file lingers on
/// disk until the next full `kodiak build`. Same for orphan files left
/// when a note's slug changes (the old file isn't removed).
public actor WatchSession {
    public let config: Config
    public let store: BearStoreProtocol
    public let publisher: any Publisher
    public let includeDrafts: Bool

    private var postsByID: [String: Post]
    /// Pages captured at seed time. The watch loop doesn't refresh pages on a
    /// tick — that would require re-running the page-rendering pipeline — but
    /// it must still carry them through so the live slug map keeps page
    /// entries. Otherwise every re-rendered index/tag page would lose its
    /// wiki-links into the pages collection (rendered as
    /// `<span class="wiki-unresolved">…</span>` instead of real `<a>` tags).
    private var seededPages: [Page]
    private var watermark: Date?
    private var stylesheetEmitted: Bool
    private var siteImageEmitted: Bool

    public init(
        config: Config,
        store: BearStoreProtocol,
        publisher: any Publisher,
        includeDrafts: Bool = false
    ) {
        self.config = config
        self.store = store
        self.publisher = publisher
        self.includeDrafts = includeDrafts
        self.postsByID = [:]
        self.seededPages = []
        self.watermark = nil
        self.stylesheetEmitted = false
        self.siteImageEmitted = false
    }

    /// Seed the session with the state produced by an initial full build. The
    /// caller is expected to invoke this immediately after the first
    /// `kodiak build` pass so the watermark is consistent with what's been
    /// written to disk.
    ///
    /// `summaries` should be the full result of `store.listSummaries(tag:)`
    /// — the highest `modificationDate` becomes the initial watermark, which
    /// gives the first `tick()` a precise "newer than what we've already
    /// published" comparison.
    public func seed(with index: PostIndex, summaries: [BearNoteSummary]) {
        postsByID = Dictionary(uniqueKeysWithValues: index.posts.map { ($0.id, $0) })
        seededPages = index.pages
        watermark = summaries.map(\.modificationDate).max()
        // The full build already wrote the stylesheet, so we shouldn't emit
        // it again on the first tick. Same for the optional site image.
        stylesheetEmitted = true
        siteImageEmitted = true
    }

    /// Run one poll cycle. Returns a `WatchTick` describing what (if
    /// anything) changed.
    @discardableResult
    public func tick() async throws -> WatchTick {
        // Exclude the configuration carrier from the watch set — its
        // modifications don't produce site artifacts. (A config edit during
        // a watch session won't be picked up; restart `kodiak build
        // --watch` to apply changes.)
        let summaries = try await store.listSummaries(tag: config.sourceTag).filter {
            !$0.tags.contains(config.configTag)
        }

        let changedSummaries: [BearNoteSummary]
        if let watermark {
            changedSummaries = summaries.filter { $0.modificationDate > watermark }
        } else {
            // First tick before seeding — treat every summary as changed.
            changedSummaries = summaries
        }

        // Removal detection. Any id present in the previous snapshot that's
        // missing from the current `#blog` summary set has either lost the
        // source tag, been deleted in Bear, or moved to the trash.
        let previousIDs = Set(postsByID.keys)
        let currentIDs = Set(summaries.map(\.id))
        let removedIDs = previousIDs.subtracting(currentIDs)

        if changedSummaries.isEmpty && removedIDs.isEmpty {
            // Still advance the watermark to the max we observed so future
            // polls start from the same baseline (cheap, idempotent).
            let newWatermark = max(watermark, summaries.map(\.modificationDate).max())
            self.watermark = newWatermark
            return WatchTick(
                updatedPosts: [],
                artifacts: [],
                watermark: newWatermark,
                totalPostCount: postsByID.count
            )
        }

        var removedSlugs: [String] = []
        for id in removedIDs {
            if let dropped = postsByID.removeValue(forKey: id) {
                removedSlugs.append(dropped.slug)
            }
        }

        // Fetch each changed note and re-derive its Post. Drafts are removed
        // from the in-memory map (so the index drops them) unless
        // `includeDrafts` says otherwise. Slug changes trigger a removal of
        // the previous slug's directory so the renamed post doesn't leave
        // an orphan.
        var updatedPosts: [Post] = []
        var renamedFromSlugs: [String] = []
        updatedPosts.reserveCapacity(changedSummaries.count)
        for summary in changedSummaries {
            let note = try await store.note(id: summary.id)
            let post = try await PostIndexBuilder.buildPost(
                from: note,
                config: config,
                store: store
            )
            if post.isDraft && !includeDrafts {
                if let dropped = postsByID.removeValue(forKey: post.id) {
                    removedSlugs.append(dropped.slug)
                }
                continue
            }
            if let previous = postsByID[post.id], previous.slug != post.slug {
                renamedFromSlugs.append(previous.slug)
            }
            postsByID[post.id] = post
            updatedPosts.append(post)
        }

        let allPosts = Array(postsByID.values).sorted { $0.date > $1.date }
        // Live updates for pages aren't tracked by the watch loop — edits to a
        // page require a full `kodiak build` (or the menu-bar app's
        // "Rebuild now") to re-render the page's HTML. But the seeded pages
        // MUST still feed both the slug map and the live `PostIndex` so the
        // index/tag pages re-rendered on each tick keep resolving wiki-links
        // into the pages collection. Otherwise pinned-section links to pages
        // get clobbered to `<span class="wiki-unresolved">` on the first tick.
        var slugByTitle: [String: SlugTarget] = [:]
        for post in allPosts {
            slugByTitle[post.title.lowercased()] = SlugTarget(slug: post.slug, kind: .post)
        }
        for page in seededPages {
            // Pages override colliding posts — same rule as `PostIndexBuilder`.
            slugByTitle[page.title.lowercased()] = SlugTarget(slug: page.slug, kind: .page)
        }
        let liveIndex = PostIndex(
            posts: allPosts,
            drafts: [],
            pages: seededPages,
            draftPages: [],
            slugByTitle: slugByTitle
        )

        let renderer = Renderer(
            slugByTitle: liveIndex.slugByTitle,
            sourceTag: config.sourceTag
        )
        let builder = SiteBuilder(config: config, renderer: renderer, store: store)
        let allArtifacts = try await builder.build(index: liveIndex)

        // Filter the full artifact set down to: changed post HTMLs, their
        // attachments, the index, all tag pages, the feed, and root assets
        // only if we haven't emitted them yet this session.
        let changedIDs = Set(updatedPosts.map(\.id))
        var toPublish = allArtifacts.filter { artifact in
            switch artifact.kind {
            case .postHTML(let id), .attachment(let id):
                return changedIDs.contains(id)
            case .pageHTML:
                // Pages aren't tracked by the watch loop today; the
                // SiteBuilder still emits page artifacts because the index
                // it built sees them, but they'll always represent the
                // initial-build state. Restart `kodiak build --watch` to
                // pick up page edits. Skip on every tick.
                return false
            case .indexHTML, .tagIndexHTML, .feedXML:
                return true
            case .stylesheet:
                return !stylesheetEmitted
            case .siteImage:
                return !siteImageEmitted
            case .deletion:
                return false // builder doesn't emit these; watch session does, below
            }
        }

        // Add removal artifacts for posts that lost the source tag, became
        // drafts, or had their slug change. The publisher resolves each to a
        // recursive `rm` of the path.
        for slug in removedSlugs + renamedFromSlugs {
            toPublish.append(SiteArtifact(
                path: "posts/\(slug)/",
                contents: .removal,
                kind: .deletion
            ))
        }

        try await publisher.publish(toPublish)
        stylesheetEmitted = true
        siteImageEmitted = true

        let newWatermark = changedSummaries.map(\.modificationDate).max() ?? watermark
        self.watermark = max(watermark, newWatermark)

        return WatchTick(
            updatedPosts: updatedPosts,
            artifacts: toPublish,
            watermark: self.watermark,
            totalPostCount: postsByID.count
        )
    }
}

private func max(_ lhs: Date?, _ rhs: Date?) -> Date? {
    switch (lhs, rhs) {
    case (nil, nil): return nil
    case (let l?, nil): return l
    case (nil, let r?): return r
    case (let l?, let r?): return Swift.max(l, r)
    }
}
