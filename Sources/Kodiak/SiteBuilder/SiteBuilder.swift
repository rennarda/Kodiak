import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errors raised while assembling the site artifacts.
public enum SiteBuilderError: Error, CustomStringConvertible {
    /// An attachment file on disk could not be read.
    case attachmentReadFailed(path: String, underlying: String)

    public var description: String {
        switch self {
        case .attachmentReadFailed(let path, let underlying):
            return "Failed to read attachment '\(path)': \(underlying)"
        }
    }
}

/// Turns a `PostIndex` into the full list of `SiteArtifact`s a `Publisher`
/// will write. Pure orchestration: this type does no IO of its own beyond
/// reading attachment bytes from the `fileURL` exposed by `BearStore`
/// (`BearCLIStore` has already copied those to a scratch directory).
///
/// Emit order (deterministic for tests and snapshotting):
///   1. For each post in `index.posts` (date desc): the post HTML artifact,
///      then any attachment artifacts for that post.
///   2. The site `index.html` artifact.
///   3. The shared `style.css` artifact.
///
/// Interleaving each post's attachments next to its HTML keeps a publisher
/// that streams artifacts to disk from doing extra seeks back into a post's
/// directory, and makes diffs easier to read when artifact lists are dumped
/// in tests.
public struct SiteBuilder {
    private static let defaultImageDisplayWidth = 720

    public let config: Config
    public let renderer: Renderer
    public let store: BearStoreProtocol

    public init(config: Config, renderer: Renderer, store: BearStoreProtocol) {
        self.config = config
        self.renderer = renderer
        self.store = store
    }

    /// Build every artifact for the supplied index.
    ///
    /// - Throws: `SiteBuilderError.attachmentReadFailed` if any attachment's
    ///   bytes can't be loaded from its on-disk `fileURL`.
    public func build(index: PostIndex) async throws -> [SiteArtifact] {
        var artifacts: [SiteArtifact] = []
        artifacts.reserveCapacity(index.posts.count * 2 + index.pages.count * 2 + 4)

        // Resolve the active stylesheet up front. Throws a ConfigError if the
        // user pointed `theme_path` at a missing file or picked a theme name
        // that isn't bundled — failing here keeps the rest of the build pure.
        let stylesheet = try Themes.resolve(theme: config.theme, themePath: config.themePath)

        // Pre-render each section once per surface. The render context drives
        // relative URLs (a wiki-link in the footer needs different `../`
        // segments depending on which page the footer is rendered into).
        let sectionsForPost   = renderSections(in: .post)
        let sectionsForPage   = renderSections(in: .page)
        let sectionsForIndex  = renderSections(in: .index)
        let sectionsForTag    = renderSections(in: .tagPage)

        // Render bodies once; we reuse them for the feed so feed entries
        // carry the same content as the on-site pages.
        var bodyByPostID: [String: String] = [:]
        bodyByPostID.reserveCapacity(index.posts.count)
        var pageTileBackgroundByID: [String: String] = [:]
        pageTileBackgroundByID.reserveCapacity(index.pages.count)

        for post in index.posts {
            // 1. Rewrite image references in the markdown source so that an
            //    image like `![](filename.png)` points at `assets/filename.png`
            //    inside the post directory.
            let imageRewrite = rewriteImageReferences(
                in: post.rawMarkdown,
                attachments: post.attachments
            )
            let rewritten = imageRewrite.markdown

            // 2. Render the body fragment and wrap it in the page template.
            let body = renderer.renderBody(markdown: rewritten, context: .post)
            bodyByPostID[post.id] = body
            let html = Templates.postPage(
                post: post,
                body: body,
                config: config,
                headerHTML: sectionsForPost.header,
                footerHTML: sectionsForPost.footer
            )
            artifacts.append(
                SiteArtifact(
                    path: "posts/\(post.slug)/index.html",
                    contents: .text(html),
                    kind: .postHTML(postID: post.id)
                )
            )

            // 3. Emit one artifact per attachment, copied into the post's
            //    `assets/` directory.
            for ref in post.attachments {
                guard !imageRewrite.replacedOriginalFilenames.contains(ref.filename) else {
                    continue
                }
                let data: Data
                do {
                    data = try Data(contentsOf: ref.fileURL)
                } catch {
                    throw SiteBuilderError.attachmentReadFailed(
                        path: ref.fileURL.path,
                        underlying: error.localizedDescription
                    )
                }
                artifacts.append(
                    SiteArtifact(
                        path: "posts/\(post.slug)/assets/\(ref.filename)",
                        contents: .data(data),
                        kind: .attachment(postID: post.id)
                    )
                )
            }
            for resized in imageRewrite.resizedArtifacts {
                artifacts.append(
                    SiteArtifact(
                        path: "posts/\(post.slug)/assets/\(resized.filename)",
                        contents: .data(resized.data),
                        kind: .attachment(postID: post.id)
                    )
                )
            }
        }

        // 4. Pages — standalone, no date, not in any listing. Same shape as
        //    posts: render body, wrap in pagePage template, emit attachments.
        for page in index.pages {
            let imageRewrite = rewriteImageReferences(
                in: page.rawMarkdown,
                attachments: page.attachments
            )
            if let firstImageSource = imageRewrite.firstImageSource {
                pageTileBackgroundByID[page.id] = "pages/\(page.slug)/assets/\(firstImageSource)"
            }
            let rewritten = imageRewrite.markdown
            let body = renderer.renderBody(markdown: rewritten, context: .page)
            let html = Templates.pagePage(
                page: page,
                body: body,
                config: config,
                headerHTML: sectionsForPage.header,
                footerHTML: sectionsForPage.footer
            )
            artifacts.append(
                SiteArtifact(
                    path: "pages/\(page.slug)/index.html",
                    contents: .text(html),
                    kind: .pageHTML(pageID: page.id)
                )
            )
            for ref in page.attachments {
                guard !imageRewrite.replacedOriginalFilenames.contains(ref.filename) else {
                    continue
                }
                let data: Data
                do {
                    data = try Data(contentsOf: ref.fileURL)
                } catch {
                    throw SiteBuilderError.attachmentReadFailed(
                        path: ref.fileURL.path,
                        underlying: error.localizedDescription
                    )
                }
                artifacts.append(
                    SiteArtifact(
                        path: "pages/\(page.slug)/assets/\(ref.filename)",
                        contents: .data(data),
                        kind: .attachment(postID: page.id)
                    )
                )
            }
            for resized in imageRewrite.resizedArtifacts {
                artifacts.append(
                    SiteArtifact(
                        path: "pages/\(page.slug)/assets/\(resized.filename)",
                        contents: .data(resized.data),
                        kind: .attachment(postID: page.id)
                    )
                )
            }
        }

        // 5. Site index — lists every visible post in the order
        //    `PostIndex` produced (already date desc).
        let pinnedPageTiles = pinnedPageTiles(
            from: config.pinnedMarkdown,
            pages: index.pages,
            backgroundByPageID: pageTileBackgroundByID
        )
        let indexPinnedHTML = sectionsForIndex.pinned.map {
            Templates.decoratePinnedPageLinks(in: $0, tiles: pinnedPageTiles)
        }
        let indexHTML = Templates.indexPage(
            posts: index.posts,
            postExcerptByID: homepageExcerptByPostID(
                from: bodyByPostID,
                paragraphCount: config.feedExcerptParagraphs
            ),
            config: config,
            pinnedHTML: indexPinnedHTML,
            footerHTML: sectionsForIndex.footer
        )
        artifacts.append(
            SiteArtifact(
                path: "index.html",
                contents: .text(indexHTML),
                kind: .indexHTML
            )
        )

        // 6. Tag index pages — one per distinct tag across the visible post
        //    set. Tag slugification uses the same rule as post slugs so a
        //    nested tag like `work/log/2026/05/06` becomes `work-log-…`.
        var postsByTag: [String: [Post]] = [:]
        for post in index.posts {
            for tag in post.tags {
                postsByTag[tag, default: []].append(post)
            }
        }
        for (tag, taggedPosts) in postsByTag.sorted(by: { $0.key < $1.key }) {
            let slug = PostIndexBuilder.deriveSlug(from: tag)
            guard !slug.isEmpty else { continue }
            let html = Templates.tagPage(
                tag: tag,
                posts: taggedPosts,
                config: config,
                headerHTML: sectionsForTag.header,
                footerHTML: sectionsForTag.footer
            )
            artifacts.append(
                SiteArtifact(
                    path: "posts/tags/\(slug)/index.html",
                    contents: .text(html),
                    kind: .tagIndexHTML(tag: tag)
                )
            )
        }

        // 6. Atom feed — built from the same rendered bodies so feed readers
        //    see the same content as the on-site pages.
        let feedXML = Templates.atomFeed(
            posts: index.posts,
            bodyByPostID: bodyByPostID,
            config: config
        )
        artifacts.append(
            SiteArtifact(
                path: "feed.xml",
                contents: .text(feedXML),
                kind: .feedXML
            )
        )

        // 7. Optional site image, copied from the configuration note and
        // referenced by browser and Atom metadata as a stable root asset.
        if let siteImage = config.siteImage {
            let data: Data
            do {
                data = try Data(contentsOf: siteImage.fileURL)
            } catch {
                throw SiteBuilderError.attachmentReadFailed(
                    path: siteImage.fileURL.path,
                    underlying: error.localizedDescription
                )
            }
            artifacts.append(
                SiteArtifact(
                    path: "icon.png",
                    contents: .data(data),
                    kind: .siteImage
                )
            )
        }

        // 8. Shared stylesheet, last so the publisher's "did everything
        //    succeed" point lands on a small, deterministic artifact.
        artifacts.append(
            SiteArtifact(
                path: "style.css",
                contents: .text(stylesheet),
                kind: .stylesheet
            )
        )

        return artifacts
    }

    // MARK: - Section rendering

    /// Bundle of pre-rendered section HTML for one render-context surface.
    /// Each field is nil when its source markdown is nil (no `# header`,
    /// `# pinned`, or `# footer` section in the configuration note).
    private struct RenderedSections {
        let header: String?
        let pinned: String?
        let footer: String?
    }

    /// Render the configured header / pinned / footer markdown for the
    /// given page surface. Wiki-links and tag-links inside section content
    /// resolve relative to that surface.
    private func renderSections(in context: RenderContext) -> RenderedSections {
        let sectionContext: RenderContext = .section(in: context)
        let header = config.headerMarkdown.map { renderer.renderBody(markdown: $0, context: sectionContext) }
        let pinned = config.pinnedMarkdown.map { renderer.renderBody(markdown: $0, context: sectionContext) }
        let footer = config.footerMarkdown.map { renderer.renderBody(markdown: $0, context: sectionContext) }
        return RenderedSections(header: header, pinned: pinned, footer: footer)
    }

    // MARK: - Homepage metadata

    private func pinnedPageTiles(
        from pinnedMarkdown: String?,
        pages: [Page],
        backgroundByPageID: [String: String]
    ) -> [PinnedPageTile] {
        guard let pinnedMarkdown else { return [] }

        let pageByTitle = Dictionary(
            uniqueKeysWithValues: pages.map { ($0.title.lowercased(), $0) }
        )
        var seen: Set<String> = []
        var tiles: [PinnedPageTile] = []
        for title in wikiLinkTitles(in: pinnedMarkdown) {
            let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !seen.contains(key), let page = pageByTitle[key] else {
                continue
            }
            seen.insert(key)
            tiles.append(
                PinnedPageTile(
                    title: page.title,
                    slug: page.slug,
                    backgroundPath: backgroundByPageID[page.id]
                )
            )
        }
        return tiles
    }

    private func wikiLinkTitles(in markdown: String) -> [String] {
        var titles: [String] = []
        let chars = Array(markdown)
        var index = 0
        while index < chars.count {
            if index + 1 < chars.count, chars[index] == "[", chars[index + 1] == "[" {
                var closing = index + 2
                var found = false
                while closing + 1 < chars.count {
                    if chars[closing] == "]", chars[closing + 1] == "]" {
                        found = true
                        break
                    }
                    if chars[closing] == "[", closing + 1 < chars.count, chars[closing + 1] == "[" {
                        break
                    }
                    closing += 1
                }
                if found {
                    titles.append(String(chars[(index + 2)..<closing]))
                    index = closing + 2
                    continue
                }
            }
            index += 1
        }
        return titles
    }

    private func homepageExcerptByPostID(
        from bodyByPostID: [String: String],
        paragraphCount: Int
    ) -> [String: String] {
        bodyByPostID.mapValues {
            Templates.homepageExcerpt(body: $0, paragraphCount: paragraphCount)
        }
    }

    // MARK: - Image rewriting

    /// Rewrite the path portion of every Markdown image whose target matches
    /// one of `post.attachments`, so it points at `assets/<filename>`.
    ///
    /// Bear's Markdown for an attached image is `![](filename.png)` where the
    /// filename is percent-encoded if it contains characters such as spaces.
    /// We accept both the encoded and the raw forms, optionally prefixed with
    /// `./`. Anything that doesn't match an attachment is left untouched — we
    /// do not rewrite external `https://…` image URLs.
    ///
    /// The transformation is conservative: it operates only on text that
    /// matches `![<alt>](<path>)` (or its title variant `![<alt>](<path> "t")`),
    /// so plain Markdown links `[…](…)` and other parenthesised contexts are
    /// not affected.
    struct ImageRewriteResult {
        let markdown: String
        let resizedArtifacts: [ResizedImageArtifact]
        let replacedOriginalFilenames: Set<String>
        let firstImageSource: String?
    }

    struct ResizedImageArtifact {
        let filename: String
        let data: Data
    }

    private struct ResizedImageVariant {
        let filename: String
        let data: Data
        let scale: Int
    }

    func rewriteImageReferences(
        in markdown: String,
        attachments: [BearAttachmentRef]
    ) -> ImageRewriteResult {
        guard !attachments.isEmpty else {
            return ImageRewriteResult(
                markdown: markdown,
                resizedArtifacts: [],
                replacedOriginalFilenames: [],
                firstImageSource: nil
            )
        }

        // Match an inline image: `![alt](path optional-title)`, optionally
        // followed by Bear's resize-metadata comment `<!-- {"width":N} -->`.
        // The path is captured up to whitespace or the closing paren.
        // Multiline scanning is fine — `.` doesn't match newlines by default
        // in NSRegularExpression.
        //
        // Capture groups:
        //   1 — alt text
        //   2 — path
        //   3 — optional `" title"` portion (including the leading space)
        //   4 — the JSON body of the trailing metadata comment (or absent)
        let pattern = #"!\[([^\]]*)\]\(([^)\s]+)((?:\s+"[^"]*")?)\)(?:\s*<!--\s*(\{[^}]*\})\s*-->)?"#
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern)
        } catch {
            // The pattern is a hard-coded literal; a failure here is a bug,
            // not a runtime condition. Fall back to the unmodified source so
            // we don't crash the build over it.
            return ImageRewriteResult(
                markdown: markdown,
                resizedArtifacts: [],
                replacedOriginalFilenames: [],
                firstImageSource: nil
            )
        }

        // Build a lookup of acceptable path forms → canonical filename. We
        // accept the raw filename, the percent-encoded variant Bear emits,
        // and either with a `./` prefix.
        var pathToAttachment: [String: BearAttachmentRef] = [:]
        for ref in attachments {
            let filename = ref.filename
            let encoded = filename.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed
            ) ?? filename
            for candidate in [filename, encoded, "./\(filename)", "./\(encoded)"] {
                pathToAttachment[candidate] = ref
            }
        }

        let nsSource = markdown as NSString
        let matches = regex.matches(
            in: markdown,
            range: NSRange(location: 0, length: nsSource.length)
        )

        // Apply replacements from the back of the string forwards so prior
        // ranges remain valid as we mutate the result.
        var result = markdown
        var resizedArtifacts: [ResizedImageArtifact] = []
        var emittedResizedFilenames: Set<String> = []
        var replacedOriginalFilenames: Set<String> = []
        var firstImage: (offset: Int, source: String)? = nil
        for match in matches.reversed() {
            guard match.numberOfRanges >= 5 else { continue }
            let altRange = match.range(at: 1)
            let pathRange = match.range(at: 2)
            let titleRange = match.range(at: 3)
            let metaRange = match.range(at: 4)
            let fullRange = match.range

            let path = nsSource.substring(with: pathRange)
            guard let attachment = pathToAttachment[path] else {
                // Image whose target isn't one of this post's attachments —
                // leave it alone (could be an external URL). The
                // preprocessor's JSON-comment stripper will handle any
                // trailing metadata comment.
                continue
            }
            let filename = attachment.filename

            let alt = nsSource.substring(with: altRange)
            let title = titleRange.location == NSNotFound
                ? ""
                : nsSource.substring(with: titleRange)
            // Percent-encode the URL portion so spaces and other URL-unsafe
            // characters survive Markdown parsing. The FileSystemPublisher
            // writes the file at the decoded filename on disk, and browsers
            // decode the URL before requesting it, so the two sides match.
            let encodedFilename = filename.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed
            ) ?? filename

            // When Bear has resized the image in the UI, the export carries
            // `<!-- {"width":N} -->` immediately after the image markdown.
            // Emit raw HTML in that case: an `<img>` constrained to the
            // requested width. When resizing succeeds, the original full-size
            // file is not emitted for this reference.
            let width: Int?
            if metaRange.location != NSNotFound {
                let jsonString = nsSource.substring(with: metaRange)
                width = Self.parseWidth(jsonString: jsonString)
            } else {
                width = nil
            }

            let replacement: String
            let imageSource: String
            if let width {
                let variants = Self.resizedImageVariants(for: attachment, displayWidth: width)
                let escapedAlt = Self.escapeHTMLAttribute(alt)
                if let variant = variants.first {
                    if !emittedResizedFilenames.contains(variant.filename) {
                        emittedResizedFilenames.insert(variant.filename)
                        resizedArtifacts.append(
                            ResizedImageArtifact(filename: variant.filename, data: variant.data)
                        )
                    }
                    replacedOriginalFilenames.insert(filename)
                    let source = variant.filename.addingPercentEncoding(
                        withAllowedCharacters: .urlPathAllowed
                    ) ?? variant.filename
                    imageSource = source
                    replacement = """
                    <img src="assets/\(source)" width="\(width)" alt="\(escapedAlt)">
                    """
                } else {
                    imageSource = encodedFilename
                    replacement = """
                    <img src="assets/\(encodedFilename)" width="\(width)" alt="\(escapedAlt)">
                    """
                }
            } else {
                let variants = Self.resizedImageVariants(
                    for: attachment,
                    displayWidth: Self.defaultImageDisplayWidth
                )
                let escapedAlt = Self.escapeHTMLAttribute(alt)
                if let variant = variants.first {
                    if !emittedResizedFilenames.contains(variant.filename) {
                        emittedResizedFilenames.insert(variant.filename)
                        resizedArtifacts.append(
                            ResizedImageArtifact(filename: variant.filename, data: variant.data)
                        )
                    }
                    replacedOriginalFilenames.insert(filename)
                    let source = variant.filename.addingPercentEncoding(
                        withAllowedCharacters: .urlPathAllowed
                    ) ?? variant.filename
                    imageSource = source
                    replacement = """
                    <img src="assets/\(source)" width="\(Self.defaultImageDisplayWidth)" alt="\(escapedAlt)"\(Self.htmlTitleAttribute(from: title))>
                    """
                } else {
                    imageSource = encodedFilename
                    replacement = "![\(alt)](assets/\(encodedFilename)\(title))"
                }
            }

            if firstImage == nil || fullRange.location < firstImage!.offset {
                firstImage = (fullRange.location, imageSource)
            }

            // Replace using the Swift string's range derived from the NSRange
            // so we stay correct on multibyte characters.
            if let swiftRange = Range(fullRange, in: result) {
                result.replaceSubrange(swiftRange, with: replacement)
            }
        }

        return ImageRewriteResult(
            markdown: result,
            resizedArtifacts: resizedArtifacts,
            replacedOriginalFilenames: replacedOriginalFilenames,
            firstImageSource: firstImage?.source
        )
    }

    private static func resizedImageVariants(
        for attachment: BearAttachmentRef,
        displayWidth: Int
    ) -> [ResizedImageVariant] {
        guard displayWidth > 0,
              let source = CGImageSourceCreateWithURL(attachment.fileURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let outputType = outputTypeIdentifier(for: attachment.filename) else {
            return []
        }

        return [1].compactMap { scale in
            let targetWidth = displayWidth * scale
            guard image.width >= targetWidth,
                  let data = resizedImageData(
                    image,
                    targetWidth: targetWidth,
                    outputType: outputType
                  ) else {
                return nil
            }
            return ResizedImageVariant(
                filename: resizedFilename(for: attachment.filename, pixelWidth: targetWidth),
                data: data,
                scale: scale
            )
        }
    }

    private static func resizedImageData(
        _ image: CGImage,
        targetWidth: Int,
        outputType: CFString
    ) -> Data? {
        guard targetWidth > 0, image.width > 0, image.height > 0 else { return nil }
        let targetHeight = max(
            1,
            Int((Double(image.height) * Double(targetWidth) / Double(image.width)).rounded())
        )
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let resized = context.makeImage() else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, outputType, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, resized, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private static func outputTypeIdentifier(for filename: String) -> CFString? {
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "jpg", "jpeg":
            return UTType.jpeg.identifier as CFString
        case "png":
            return UTType.png.identifier as CFString
        case "heic":
            return UTType.heic.identifier as CFString
        default:
            return nil
        }
    }

    private static func resizedFilename(for filename: String, pixelWidth: Int) -> String {
        let url = URL(fileURLWithPath: filename)
        let ext = url.pathExtension
        let stem = ext.isEmpty
            ? filename
            : String(filename.dropLast(ext.count + 1))
        return ext.isEmpty
            ? "\(stem)-\(pixelWidth)w"
            : "\(stem)-\(pixelWidth)w.\(ext)"
    }

    /// Parse Bear's image-metadata JSON comment for a `width` value.
    /// Returns `nil` if the JSON doesn't carry a positive integer width
    /// (which is the case for non-image metadata like `{"preview":"true"}`).
    static func parseWidth(jsonString: String) -> Int? {
        struct ImageMeta: Decodable { let width: Int? }
        guard let data = jsonString.data(using: .utf8) else { return nil }
        let decoded = try? JSONDecoder().decode(ImageMeta.self, from: data)
        guard let width = decoded?.width, width > 0 else { return nil }
        return width
    }

    /// HTML-escape characters that would break out of an attribute value.
    /// Used only on the `alt` text we copy into the emitted `<img>` tag.
    static func escapeHTMLAttribute(_ string: String) -> String {
        var out = ""
        out.reserveCapacity(string.count)
        for ch in string {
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

    private static func htmlTitleAttribute(from markdownTitle: String) -> String {
        let trimmed = markdownTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), trimmed.count >= 2 else {
            return ""
        }
        let title = String(trimmed.dropFirst().dropLast())
        return #" title="\#(escapeHTMLAttribute(title))""#
    }
}
